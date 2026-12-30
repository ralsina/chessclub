require "http/client"
require "http/server"
require "json"
require "socket"

module Chessclub
  module Proxy
    DEFAULT_UPSTREAM = "https://api.z.ai/api/coding/paas/v4"
    DEFAULT_MODEL    = "glm-4.7-flash"
    # Two caps on the answer: a tight one for the small talk (chat
    # messages, the game summary) and room for the app's one long
    # answer, every move's comments at once. A prompt longer than
    # LONG_PROMPT_CHARS — about #{LONG_PROMPT_CHARS // 4} tokens, the
    # whole game with the engine's verdicts — gets the long cap.
    DEFAULT_MAX_TOKENS        =  600
    DEFAULT_MAX_TOKENS_LONG   = 8000
    DEFAULT_LONG_PROMPT_CHARS = 6000
    DEFAULT_RATE_PER_MIN      =   30
    # The model's temperature, forced: this model is prone to rambling
    # and to excitement, and neither helps a coach that has facts to
    # repeat.
    DEFAULT_TEMPERATURE = 0.2
    # The rules the coach answers under, whatever the client asked for.
    # A small model loses its way in a long answer and starts inventing:
    # two sentences, about the move that was played, from the facts the
    # engine gave. Applied to ordinary review/trends chat; per-move
    # comments get their own list rules and practice opponents keep
    # their own persona (they have no grades or tags to quote).
    HOUSE_RULES = <<-RULES
      Answer in at most one or two short sentences. No greetings, no enthusiasm, no exclamation marks. Ground every statement in the engine's facts: the evaluation, the grade, the pieces and the lines the engine gave. The advice must come from the moments and grades listed, and must be one concrete habit, not a platitude. When moves are marked (you)/(opponent), a (you) move is the player's own (call it "your move") and an (opponent) move is the opponent's; when moves are marked (W)/(B) for a spectator, speak about White and Black and never call a move "yours".
      RULES
    # Markers matched against the client's prompts so each kind of call
    # gets rules that agree with it instead of fighting its format.
    # Cross-checked against Coach::COMMENTS_QUESTION and
    # PracticeScreen::OPPONENT_SYSTEM in proxy specs.
    COMMENTS_MARKER      = "Write one short coaching comment for every move"
    PRACTICE_MARKER      = "You are the opponent in a friendly game"
    NOTE_MARKER          = "You are a chess coach watching a player practise"
    SCENARIO_QA_MARKER   = "You are a chess coach helping a player through a practice position"
    COMMENTS_HOUSE_RULES = <<-RULES
      Output a plain-text list only: no markdown, bullets, intro or closing lines. One short sentence per move line. Copy each input line's exact "ply|" prefix and keep the input's order. A line tagged (you) is the player's own move (write "you" or "your"); a line tagged (opponent) is the opponent's move (write "your opponent" or "their", never "you"); if tagged (W) or (B) use White or Black and never "you".
      RULES
    WINDOW = 60.seconds
    # How long the relay keeps asking z.ai again after an "overloaded"
    # answer, and where its backoff starts and stops: seven quick tries
    # in half a minute was not nearly enough.
    RETRY_FOR       = 120.seconds
    RETRY_PAUSE     = 2.seconds
    RETRY_PAUSE_MAX = 10.seconds
    # How long a 429ing primary model keeps being tried before falling
    # back to fallback_models (only when fallbacks are configured).
    FALLBACK_GRACE  = 8.seconds
    MAX_TRACKED_IPS = 4096
    # The relay is for the coach, not a free chatbot: a prompt bigger
    # than this, or one that does not look like chess, is refused before
    # the key is spent.
    MAX_PROMPT_CHARS = 80_000
    FEN              = %r{[rnbqkpRNBQKP1-8]+/[rnbqkpRNBQKP1-8]+/[rnbqkpRNBQKP1-8]+ [wb] [KQkqA-Ha-h-]+ [a-h1-8-]+}
    MOVE             = %r{\b(?:[KQBNR][a-h1-8]?x?[a-h][1-8]|[a-h]x?[a-h][1-8](?:=[QRBN])?|[a-h][1-8]|O-O(?:-O)?)[+#]?\b}
    CHESS_WORD       = %r{\b(chess|checkmate|stalemate|blunder|endgame|opening|bishop|knight|rook|queen|pawn|centipawns?|stockfish|passant|castl\w*|evaluat\w*)\b}i

    record Config, api_key : String, upstream : String = DEFAULT_UPSTREAM,
      model : String = DEFAULT_MODEL, max_tokens : Int32 = DEFAULT_MAX_TOKENS,
      max_tokens_long : Int32 = DEFAULT_MAX_TOKENS_LONG,
      long_prompt_chars : Int32 = DEFAULT_LONG_PROMPT_CHARS,
      trust_proxy : Bool = false,
      rate_per_min : Int32 = DEFAULT_RATE_PER_MIN,
      temperature : Float64 = DEFAULT_TEMPERATURE,
      retry_for : Time::Span = RETRY_FOR,
      retry_pause : Time::Span = RETRY_PAUSE,
      fallback_models : Array(String) = [] of String,
      fallback_grace : Time::Span = FALLBACK_GRACE,
      attempt_timeout_min : Time::Span = 3.seconds

    class Limiter
      def initialize(@limit : Int32, @window : Time::Span = WINDOW)
        @lock = Mutex.new
        @hits = Hash(String, Array(Time::Instant)).new
      end

      def allow?(ip : String) : Bool
        now = Time.instant
        @lock.synchronize do
          prune(now)
          times = @hits[ip] = (@hits[ip]? || [] of Time::Instant).reject { |moment| now - moment >= @window }
          return false if times.size >= @limit

          times << now
          true
        end
      end

      private def prune(now : Time::Instant) : Nil
        @hits.reject! do |_, times|
          last = times.last?
          last.nil? || now - last >= @window
        end
        return unless @hits.size > MAX_TRACKED_IPS

        oldest = @hits.keys.sort_by! { |ip| @hits[ip].last? || now }
          .first(@hits.size - MAX_TRACKED_IPS)
        oldest.each { |ip| @hits.delete(ip) }
      end
    end

    class Handler
      include HTTP::Handler

      def initialize(@config : Config, @limiter : Limiter = Limiter.new(config.rate_per_min))
      end

      def call(context : HTTP::Server::Context) : Nil
        request = context.request
        return if health?(context, request) || turned_away?(context, request)

        payload = read_payload(context, request)
        return unless payload

        return unless chess?(payload, context)

        payload["model"] = JSON::Any.new(@config.model)
        payload["max_tokens"] = JSON::Any.new(cap_for(payload).to_i64)
        payload.delete("max_completion_tokens")
        payload.delete("max_output_tokens")
        # The model thinks before it answers, and the thinking counts
        # against the cap: left on, a short answer comes back empty. Off
        # goes the reasoning, by both of z.ai's switches — only the
        # second one takes on this model. Forced: a client that asked
        # for thinking would spend the whole cap on it.
        payload["reasoning"] = JSON.parse(%({"effort": "none"}))
        payload["thinking"] = JSON.parse(%({"type": "disabled"}))
        # And the model is kept cool and told to keep short: forced, so
        # a client cannot ask for a chatty coach.
        payload["temperature"] = JSON::Any.new(@config.temperature)
        apply_house_rules(payload)

        started = Time.instant
        response, retries, used_model = relay(payload)
        switch_note = used_model == @config.model ? "" : " (fallback for #{@config.model})"
        retry_note = retries.zero? ? "" : " (#{retries} retr#{retries == 1 ? "y" : "ies"})"
        STDERR.puts "chessclub-proxy: #{client_ip(request)} -> #{used_model}#{switch_note}: HTTP #{response.status_code} in #{(Time.instant - started).total_milliseconds.round} ms#{retry_note}"
        context.response.status_code = response.status_code
        context.response.content_type = response.headers["Content-Type"]? || "application/json"
        if retry_after = response.headers["Retry-After"]?
          context.response.headers["Retry-After"] = retry_after
        end
        context.response.headers["X-Served-Model"] = used_model
        context.response.print(response.body)
      rescue ex : Exception
        send_json(context, 502, {"error" => {"message" => "upstream request failed: #{ex.message}"}})
      end

      # The rules for this kind of call, in the system prompt: appended
      # to the one the client sent, or put there when it sent none. The
      # practice opponent keeps its own persona untouched.
      private def apply_house_rules(payload : Hash(String, JSON::Any)) : Nil
        rules = house_rules_for(payload) || return
        messages = payload["messages"]?
        return unless messages

        list = messages.as_a
        shaped = [] of JSON::Any
        added = false
        list.each do |message|
          if !added && message["role"]?.try(&.as_s) == "system"
            content = message["content"]?.try(&.as_s) || ""
            content = "#{content}\n\n#{rules}" unless content.includes?(rules)
            shaped << JSON.parse(%({"role": "system", "content": #{content.to_json}}))
            added = true
          else
            shaped << message
          end
        end
        unless added
          shaped.unshift(JSON.parse(%({"role": "system", "content": #{rules.to_json}})))
        end
        payload["messages"] = JSON::Any.new(shaped)
      end

      private def house_rules_for(payload : Hash) : String?
        text = payload["messages"]?.try(&.to_s) || ""
        return if text.includes?(PRACTICE_MARKER) || practice_coach_prompt?(text)
        return COMMENTS_HOUSE_RULES if text.includes?(COMMENTS_MARKER)

        HOUSE_RULES
      end

      # Note and play-through Q&A prompts carry their own length and
      # grounding rules, which must not be overwritten by review rules
      # about "moments and grades listed".
      private def practice_coach_prompt?(text : String) : Bool
        text.includes?(NOTE_MARKER) || text.includes?(SCENARIO_QA_MARKER)
      end

      # The request's JSON object; nil once its complaint is answered.
      private def read_payload(context : HTTP::Server::Context, request : HTTP::Request) : Hash(String, JSON::Any)?
        parsed = JSON.parse(request.body.try(&.gets_to_end) || "")
        raise "expected a JSON object" unless parsed.as_h?

        parsed.as_h
      rescue ex : Exception
        send_json(context, 400, {"error" => {"message" => "invalid JSON body: #{ex.message}"}})
        nil
      end

      # Whether a request is about chess at all — a position, moves on
      # the board, or the game's own words — and small enough to be
      # ours. Anything else is refused here, unanswered and unpaid.
      private def chess?(payload : Hash, context : HTTP::Server::Context) : Bool
        text = payload["messages"]?.try(&.to_s) || ""
        if text.size > MAX_PROMPT_CHARS
          send_json(context, 413, {"error" => {"message" => "prompt too large for the coach"}})
          return false
        end

        return true if about_chess?(text)

        send_json(context, 403, {"error" => {"message" => "the coach only talks chess"}})
        false
      end

      # Chess structure (a position, two moves on the board) or two of
      # the game's own words.
      private def about_chess?(text : String) : Bool
        return true if text.matches?(FEN)
        return true if text.scan(MOVE).size >= 2

        text.scan(CHESS_WORD).size >= 2
      end

      # The answer's cap: the long one for per-move comments (however
      # short the game) and for a long prompt, the tight one otherwise.
      private def cap_for(payload : Hash) : Int32
        text = payload["messages"]?.try(&.to_s) || ""
        return @config.max_tokens_long if text.includes?(COMMENTS_MARKER)

        size = payload["messages"]?.try(&.to_json.size) || 0
        size > @config.long_prompt_chars ? @config.max_tokens_long : @config.max_tokens
      end

      # The health check: answered here, true when it was.
      private def health?(context : HTTP::Server::Context, request : HTTP::Request) : Bool
        return false unless request.method == "GET" && request.path == "/health"

        send_json(context, 200, {"ok" => true, "model" => @config.model, "max_tokens" => @config.max_tokens, "max_tokens_long" => @config.max_tokens_long})
        true
      end

      # Whether the relay answered the request itself instead of
      # forwarding it: only POST chat/completions goes through, and only
      # while the client address keeps under the rate.
      private def turned_away?(context : HTTP::Server::Context, request : HTTP::Request) : Bool
        chat = request.method == "POST" && {"/chat/completions", "/v1/chat/completions"}.includes?(request.path)
        unless chat
          send_json(context, 404, {"error" => {"message" => "only POST /chat/completions is supported"}})
          return true
        end

        return false if @limiter.allow?(client_ip(request))

        context.response.headers["Retry-After"] = WINDOW.total_seconds.to_i.to_s
        send_json(context, 429, {"error" => {"message" => "rate limit reached, try again shortly"}})
        true
      end

      # Asks z.ai, retrying 429s and transient 5xx/timeouts up to the
      # retry budget. With fallback_models set, the primary model gets
      # fallback_grace on failures before moving on to fallbacks (which
      # share the rest of retry_for). Every individual HTTP read timeout
      # is bounded by the phase's remaining time so a hung primary call
      # cannot stall fallback for minutes. Returns response, total
      # retries, and the model that produced this response.
      private def relay(payload : Hash) : {HTTP::Client::Response, Int32, String}
        uri = URI.parse("#{@config.upstream.rstrip('/')}/chat/completions")
        headers = HTTP::Headers{
          "Content-Type"  => "application/json",
          "Authorization" => "Bearer #{@config.api_key}",
        }
        models = [@config.model] + @config.fallback_models
        models = models.reject(&.empty?).uniq!
        deadline = Time.instant + @config.retry_for
        total_retries = 0
        last_response = nil.as(HTTP::Client::Response?)

        models.each_with_index do |model, index|
          phase_end = phase_deadline(index, models.size, deadline)
          response, used = ask_with_retries(uri, headers, payload, model, phase_end)
          total_retries += used
          last_response = response
          return {response, total_retries, model} unless retryable?(response)
        end

        {(last_response || raise "no model configured"), total_retries, @config.model}
      end

      private def retryable?(response : HTTP::Client::Response) : Bool
        response.status_code == 429 || response.status_code >= 500
      end

      private def phase_deadline(index : Int32, count : Int32, overall : Time::Instant) : Time::Instant
        return overall if count == 1

        if index.zero?
          {Time.instant + @config.fallback_grace, overall}.min
        else
          remaining = overall - Time.instant
          remaining = Time::Span.zero if remaining < Time::Span.zero
          left = count - index
          slice = remaining / left
          {Time.instant + slice, overall}.min
        end
      end

      private def ask_with_retries(uri : URI, headers : HTTP::Headers, payload : Hash,
                                   model : String, phase_end : Time::Instant) : {HTTP::Client::Response, Int32}
        body_payload = payload.dup
        body_payload["model"] = JSON::Any.new(model)
        pause = @config.retry_pause
        retries = 0
        response = ask_once(uri, headers, body_payload, phase_end)
        while retryable?(response) && Time.instant + pause < phase_end
          retries += 1
          sleep pause
          pause = {pause * 1.5, RETRY_PAUSE_MAX}.min
          response = ask_once(uri, headers, body_payload, phase_end)
        end
        {response, retries}
      end

      private def ask_once(uri : URI, headers : HTTP::Headers, payload : Hash,
                           phase_end : Time::Instant) : HTTP::Client::Response
        seconds_left = (phase_end - Time.instant).total_seconds.clamp(@config.attempt_timeout_min.total_seconds, 45.0)
        ask_upstream(uri, headers, payload, seconds_left.seconds)
      rescue IO::TimeoutError
        # Hung or slow upstream: retryable inside the phase's budget.
        # Connection errors (e.g. refused) are not rescued here — they
        # fail straight to the caller's 502 as before.
        response = HTTP::Client::Response.new(503, {"error" => {"message" => "upstream timed out"}}.to_json)
        response.headers["Content-Type"] = "application/json"
        response
      end

      # One round trip to z.ai; the body is read in full before the
      # connection closes.
      private def ask_upstream(uri : URI, headers : HTTP::Headers, payload : Hash,
                               read_timeout : Time::Span = 300.seconds) : HTTP::Client::Response
        client = HTTP::Client.new(uri)
        client.connect_timeout = 10.seconds
        client.read_timeout = read_timeout
        begin
          client.post(uri.request_target, headers: headers, body: payload.to_json)
        ensure
          client.close
        end
      end

      # Who is asking: the peer's address, or — only when the relay
      # runs behind a reverse proxy it was told to trust — the client
      # that proxy name in its headers. Never both: an untrusted peer
      # could otherwise pick its own rate limit.
      private def client_ip(request : HTTP::Request) : String
        if @config.trust_proxy
          forwarded = request.headers["X-Forwarded-For"]?.try(&.split(',').first).try(&.strip)
          return forwarded if forwarded && !forwarded.empty?
          return request.headers["CF-Connecting-IP"] if request.headers["CF-Connecting-IP"]?
        end

        case address = request.remote_address
        when Socket::IPAddress then address.address
        when Nil               then "unknown"
        else                        address.to_s
        end
      end

      private def send_json(context : HTTP::Server::Context, status : Int32, data : Hash) : Nil
        context.response.status_code = status
        context.response.content_type = "application/json"
        context.response.print(data.to_json)
      end
    end

    def self.server(config : Config, limiter : Limiter = Limiter.new(config.rate_per_min)) : HTTP::Server
      HTTP::Server.new([Handler.new(config, limiter)])
    end
  end
end

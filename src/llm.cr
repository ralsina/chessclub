require "json"
require "http/client"

require "./engine"
require "./lang"

module Chessclub
  # The coach: an assistant behind an OpenAI-compatible chat endpoint,
  # which sees the board, the engine's verdicts and the user's questions.
  #
  # Asking never waits: #ask spawns a fiber for the request and the answer
  # (or the failure) arrives through #poll on a later frame, so the window
  # keeps drawing while the coach thinks.
  class Coach
    class Error < Exception
    end

    # provider is "openai" (any OpenAI-compatible chat API) or "jimmy"
    # (chatjimmy.ai's free unofficial browser chat — see #ask_jimmy).
    record Config, base_url : String, model : String, api_key : String?,
      provider : String = "openai"
    # role is "user", "assistant", or "error" for a request that failed.
    record ChatMessage, role : String, content : String

    SYSTEM = <<-TEXT
      You are a chess coach helping a club player review a game. With every
      question you receive what the viewer is looking at on the board: the
      moves, the position's evaluation, how the move played was classified,
      and the moves the engine rated best. Explain concretely, in terms of
      tactics, material and plans, and keep answers short — a few paragraphs
      at most. Name moves in standard algebraic notation. Trust the numbers
      you are given; they come from the analysis engine.
      When you suggest a move, suggest ONLY moves listed in the engine's
      top moves for the position (plus obvious recaptures of those lines);
      never invent a move that is not in the lists, and if the move you want
      is not there, say so plainly.
      Ownership rules — follow what the context actually says and marks:
      - When the context names a coached player and marks moves (you) and
        (opponent), you are that player's coach. A move marked (you) is the
        coached player's own move: call it "your move" and speak to that
        player as "you". A move marked (opponent) belongs to the opponent:
        call it "your opponent's move", never attribute it to the player.
        You are their coach, never a player on the board: do not speak of a
        side's moves as "me", "us" or "we".
      - When the context calls the viewer a spectator or marks moves (W) and
        (B), the viewer is not identified with either side on the board:
        talk about White and Black (or the players by name) in third person
        and never attribute a move on the board to "you". You may still
        address the viewer directly as "you" when speaking to them.
      TEXT

    # Everything the coach has said, as one pasteable text: its replies
    # in order, then the per-move comments by ply, in the same "12| Nf3
    # — ..." shape its own listing uses. Nil when it has said nothing.
    def self.copy_text(messages : Array(ChatMessage), comments : Hash(Int32, String),
                       moves : Array(String)) : String?
      parts = messages.select { |message| message.role == "assistant" }.map(&.content)
      unless comments.empty?
        lines = comments.to_a.sort_by { |(ply, _)| ply }.map do |ply, text|
          "#{ply}| #{moves[ply - 1]? || ""} — #{text}"
        end
        parts << lines.join("\n")
      end
      parts.empty? ? nil : parts.join("\n\n")
    end

    # What is shown in the panel.
    getter messages : Array(ChatMessage)

    # Is a question on its way to the endpoint?
    getter? thinking : Bool

    # Persona for the separate per-move comments batch: unlike chat it is
    # not talking about one position, it is annotating every half-move in
    # order for one player, with strict ownership voice on each line.
    COMMENTS_SYSTEM = <<-TEXT
      You write one short coaching note per half-move of a chess game, for
      the player described in the context. Obey the ownership tag on every
      input line without exception:
      - A line marked (you) is the coached player's own move: write about
        it in second person ("you", "your").
      - A line marked (opponent) is the opponent's move: refer to it as the
        opponent's ("your opponent", "their move", or the opponent's name
        or colour) and NEVER call it "you" or "your".
      - If lines are marked (W) or (B) instead (a spectator review), refer
        to White or Black by colour and never call a move "you".
      Output plain text only: exactly one line per input line, no markdown,
      no bullets, no introduction or closing remarks. Ground each note in
      the evaluation, grade and preferred line given on that input line;
      do not invent evaluations or moves. Use the requested
      "ply| SAN — comment" shape on every line. Facts on each input line
      describe ONLY the move actually played: a line marked no capture
      captures no piece, and anything marked (not played) is the engine's
      suggestion, never a move that happened — never describe an
      alternative's capture or effect as what the played move did.
      TEXT

    # The opening question for the pre-cooked comments: answered outside
    # the conversation, one line per half-move. Asking the model to copy
    # each input line's leading "ply|" number (rather than count plies
    # itself) keeps numbering from drifting into full-move counts.
    COMMENTS_QUESTION = "Write one short coaching comment for every move of this game — every input line gets exactly one answer line. Copy the exact \"ply|\" prefix from the start of its input line (an input line beginning \"12|\" gets an answer line beginning \"12|\"); do NOT renumber by full moves and do not skip or merge lines. After the pipe write that line's move in SAN, then \" — \", then at most one short plain-text sentence following the ownership and voice rules in the system prompt. Format example only (the numbers are illustrative): \n12| Nf6 — your knight guards d5.\n13| O-O — your opponent brings their king to safety."

    # Plies per comments request once a game is long: asking for 60+ lines
    # in one shot drifts into formulaic, cross-contaminated notes.
    COMMENT_CHUNK_PLIES = 16

    @context : -> String
    # Every turn, including the coach's own opening ones, as the endpoint
    # should see it.
    @turns : Array(ChatMessage)
    # Replies that finished and are not taken in yet. The request runs in
    # its own execution context, so they cross through here under a lock.
    @arrived : Array(ChatMessage)
    @lock : Mutex
    # Separate channel for stateless move notes: never touches @turns,
    # @messages or @thinking, so user chat is never starved by notes and
    # note prompts never grow with conversation history.
    @note_lock : Mutex
    @note_busy : Bool
    @notes_arrived : Array({String, String?})
    # The pre-cooked comments, while they are being asked for and once
    # they have arrived.
    @comments_requested : Bool = false
    @comments_progress : Hash(Int32, String) = {} of Int32 => String
    @comments_dirty : Bool = false
    @comments_finished : Bool = false
    @comments_partial_ok : Bool = false
    # The coach's own execution context. Its fiber keeps running while the
    # window waits in CUI's event loop, which is where the endpoint is
    # asked. One worker: the coach never asks twice at once.

    # The endpoint this coach asks, for cache keys and the like.
    getter config : Config

    # True once a reply came from a model other than config.model (for
    # example a relay's fallback model). Answers from another model are
    # not written to AnalysisCache under this model's key.
    def answered_by_fallback? : Bool
      @fallback_served.get
    end

    # How the trends coach reads a batch of games: from the digest only.
    TRENDS_SYSTEM = <<-TEXT
      You are a chess coach looking at a club player's recent games together.
      You receive exact, computed statistics for those games: results,
      accuracy by phase, errors in time trouble and out of it, castling,
      openings, and the player's worst moments. Write in three short
      sections, each with a "### " heading of its own followed by a blank
      line — "### What's working", "### Recurring leaks", "### One habit to
      drill" — a few sentences each, and nothing before the first heading.
      Every statement has to rest on a line of the statistics: quote their
      numbers exactly as written, digit for digit, and name the opponents
      and moves of the worst moments rather than giving general advice.
      Never invent a number, a game or an opening; if the statistics do
      not say it, do not say it. In follow-up questions, answer from the
      same statistics the same way.
      TEXT

    # The coach's opening move on a batch of games.
    TRENDS_QUESTION = "What do these games say about how I am playing?"

    # Persona for short, stateless move notes that land in the coach
    # balloon. Kept brief on purpose: short prompts and short replies are
    # what make a note arrive while the move is still on the player's mind.
    NOTE_SYSTEM = <<-TEXT
      You are a chess coach watching a player practise. Give concrete feedback on
      the player's move just played in at most two short sentences (at most 40
      words). Ground every claim in the supplied evaluations and engine top
      moves and lines: only name moves that appear in the supplied lines, and
      say plainly if you are unsure rather than inventing a variation. Speak to
      the player as "you". Plain text, no markdown, no headings, no greetings.
      Explain the chess idea simply instead of reciting centipawn numbers.
      TEXT

    # A slow note endpoint must free the note channel quickly, never hold
    # it for the five minutes a whole-game comments batch may take.
    NOTE_READ_TIMEOUT = 25.seconds

    # The puzzle hint: the player already knows what they played and
    # what was preferred — they want the why.
    HINT_QUESTION = "I am looking at a position where I had a choice. Explain what the pawn structure, piece activity and king safety say about the position, and what the plan should be — but do not name a specific move."

    # `system` is who the coach is for this conversation; a game review
    # and the trends view ask different things of it.
    def initialize(@config : Config, @system : String = SYSTEM, &context : -> String)
      @messages = [] of ChatMessage
      @turns = [] of ChatMessage
      @arrived = [] of ChatMessage
      @lock = Mutex.new
      @note_lock = Mutex.new
      @note_busy = false
      @notes_arrived = [] of {String, String?}
      @thinking = false
      @fallback_served = Atomic(Bool).new(false)
      @context = context
    end

    def self.config_dir : String
      File.join(ENV["XDG_CONFIG_HOME"]? || File.join(ENV["HOME"], ".config"), "chessclub")
    end

    # Sends a question; the user's message is kept at once and the reply is
    # polled in later. Ignored while one is already on its way.
    def ask(question : String) : Nil
      seed_private(question.strip, @context.call, show_question: true)
    end

    # A question the coach asks itself, as the conversation's opening move:
    # the question is not shown as if the player had typed it, but the
    # answer is kept like any other.
    def seed(question : String, context : String) : Nil
      seed_private(question, context, show_question: false)
    end

    private def seed_private(question : String, context : String, show_question : Bool) : Nil
      return if @thinking || question.empty?

      @thinking = true
      history = @turns.dup
      @turns << ChatMessage.new("user", question)
      @messages << ChatMessage.new("user", question) if show_question
      # Each task runs on an Isolated context's pooled thread, returned to
      # the pool when the task finishes — a dropped Coach leaks no threads.
      Fiber::ExecutionContext::Isolated.new("coach") do
        reply = complete(history, question, context)
        if question == SUMMARY_QUESTION && reply.role == "assistant"
          reply = ChatMessage.new(reply.role, CoachContext.clean_summary(reply.content))
        end
        keep(reply)
      rescue ex : Coach::Error
        keep(ChatMessage.new("error", ex.message || "the coach could not answer"))
      rescue ex : Exception
        keep(ChatMessage.new("error", "the coach could not answer: #{ex.message}"))
      end
    end

    private def keep(message : ChatMessage) : Nil
      @lock.synchronize { @arrived << message }
    end

    # Asks the endpoint for one comment per move, from the whole-game
    # context. `moves` is the game's SAN list and is used only to parse
    # and validate coverage — never appended again to the prompt, since
    # `CoachContext.comments` already carries the tagged per-ply lines.
    # Asked for in chunks of COMMENT_CHUNK_PLIES plies for longer games,
    # merging valid lines as they arrive; a comment that invents a capture
    # (or names the wrong captured piece) for the played move is treated as
    # missing and retried rather than shown or cached.
    def request_comments(context : String, moves : Array(String)? = nil,
                         retry_wait : Time::Span = 3.seconds, game : Game? = nil) : Nil
      return if @comments_requested

      @comments_requested = true
      Fiber::ExecutionContext::Isolated.new("coach") do
        if moves && moves.size > COMMENT_CHUNK_PLIES
          @lock.synchronize { @comments_partial_ok = true }
          (1..moves.size).to_a.each_slice(COMMENT_CHUNK_PLIES).to_a.each do |chunk|
            request_comment_batch(context, moves, chunk, game, retry_wait, partial: true)
          end
          @lock.synchronize do
            @comments_finished = true
            @comments_dirty = true
          end
        else
          request_comment_batch(context, moves, nil, game, retry_wait, partial: false)
          @lock.synchronize { @comments_finished = true; @comments_dirty = true }
        end
      end
    end

    private def request_comment_batch(context : String, moves : Array(String)?,
                                      chunk : Array(Int32)?, game : Game?,
                                      retry_wait : Time::Span, partial : Bool) : Nil
      best = partial ? {} of Int32 => String : @comments_progress
      3.times do |attempt|
        break if comment_batch_step(context, moves, chunk, game, best, partial)

        warn_comments(attempt, "the answer was incomplete or had no usable comment lines")
        sleep retry_wait * (attempt + 1) unless attempt == 2
      end
      unless partial
        @lock.synchronize do
          @comments_progress = best
          @comments_dirty = true
        end
      end
    end

    # One request for whatever plies of the batch are still missing;
    # returns true when the batch needs no more attempts.
    private def comment_batch_step(context : String, moves : Array(String)?,
                                   chunk : Array(Int32)?, game : Game?,
                                   best : Hash(Int32, String), partial : Bool) : Bool
      target_plies = missing_batch_plies(chunk, best, partial)
      return true if target_plies.try(&.empty?)

      batch_context = target_plies ? CoachContext.select_comment_lines(context, target_plies.to_set) : context
      reply = complete(Array(ChatMessage).new, COMMENTS_QUESTION, batch_context,
        remember: false, system: COMMENTS_SYSTEM, max_tokens: 4096, strict_finish: true)
      candidate = Coach.parse_comments(reply.content, moves)
      store_comment_candidate(candidate, target_plies, game, partial ? @comments_progress : best)
      if target_plies
        target_plies.all? { |ply| partial ? stored_comment?(ply) : best.has_key?(ply) }
      else
        Coach.full_coverage?(best, moves)
      end
    rescue
      false
    end

    private def missing_batch_plies(chunk : Array(Int32)?, best : Hash(Int32, String),
                                    partial : Bool) : Array(Int32)?
      return unless chunk

      chunk.reject { |ply| partial ? stored_comment?(ply) : best.has_key?(ply) }
    end

    private def stored_comment?(ply : Int32) : Bool
      @lock.synchronize { @comments_progress.has_key?(ply) }
    end

    private def store_comment_candidate(candidate : Hash(Int32, String), target_plies : Array(Int32)?,
                                        game : Game?, dest : Hash(Int32, String)) : Nil
      added = 0
      @lock.synchronize do
        candidate.each do |ply, text|
          next if text.empty? || dest.has_key?(ply)
          next if target_plies && !target_plies.includes?(ply)
          next if game && !CoachContext.comment_capture_consistent?(text, game.move_at(ply))

          dest[ply] = text
          added += 1
        end
        @comments_dirty = true if added > 0 && dest.same?(@comments_progress)
      end
    end

    # Whether `comments` covers every move in `moves` with a non-empty
    # note (or is non-empty when no move list was given). Only complete
    # sets belong in the persistent cache.
    def self.full_coverage?(comments : Hash(Int32, String), moves : Array(String)?) : Bool
      return !comments.empty? if moves.nil? || moves.empty?

      moves.each_index.all? do |index|
        comments[index + 1]?.try(&.empty?) == false
      end
    end

    private def warn_comments(attempt : Int32, reason : String) : Nil
      STDERR.puts "chessclub: the coach's comments came to nothing (attempt #{attempt + 1} of 3): #{reason}"
    end

    # The comments that arrived, if any. An empty hash means the endpoint
    # was asked and answered with nothing usable.
    def poll_comments : Hash(Int32, String)?
      @lock.synchronize do
        return unless @comments_dirty && (@comments_partial_ok || @comments_finished)

        @comments_dirty = false
        @comments_progress.dup
      end
    end

    # Reads "12| the comment" lines out of an answer. Anything else —
    # introductions, code fences — is ignored. Lines without a pipe are
    # ignored. When `moves` is given, an in-range line number that is not
    # going backwards in the list is trusted (a comment may legitimately
    # start by naming another move's SAN); SAN search is only a fallback
    # for out-of-range or repeated/backwards line numbers. Echoed
    # ownership tags like (you)/(opponent)/(W)/(B) are stripped, never
    # left in balloon text.
    def self.parse_comments(text : String, moves : Array(String)? = nil) : Hash(Int32, String)
      comments = {} of Int32 => String
      last_ply = 0
      text.each_line do |line|
        stripped = line.strip
        next if stripped.empty? || stripped.starts_with?("```")
        next unless match = stripped.match(/\A(\d+)\s*\|\s*(.+)\z/)
        next unless number = match[1].to_i?

        next unless resolved = resolve_comment(number, match[2], moves, last_ply)
        ply, comment = resolved
        comments[ply] = comment
        last_ply = ply
      end
      comments
    end

    private def self.resolve_comment(number : Int32, raw_rest : String,
                                     moves : Array(String)?, last_ply : Int32) : {Int32, String}?
      rest = strip_tag_prefix(raw_rest)
      if moves && !moves.empty?
        head = rest.match(/\A([A-Za-z0-9][A-Za-z0-9\-+=#]*)/)
        word = head ? normalized_san(head[1]) : ""
        ply = comment_ply_for(number, word, moves, last_ply) || return
        body = rest
        if head && !word.empty? && normalized_san(moves[ply - 1]) == word
          # Strip the move token only when it really is the SAN at `ply`;
          # a comment naming another move first keeps every word.
          body = rest[head[0].size..]
        end
        cleaned = clean_comment(body)
        return cleaned.empty? ? nil : {ply, cleaned}
      end

      return if number < 1
      cleaned = clean_comment(rest)
      cleaned.empty? ? nil : {number, cleaned}
    end

    private def self.comment_ply_for(number : Int32, word : String,
                                     moves : Array(String), last_ply : Int32) : Int32?
      size = moves.size
      in_line_number_order = number >= 1 && number <= size && number > last_ply
      return number if in_line_number_order

      unless word.empty?
        candidates = [] of Int32
        moves.each_with_index do |san, index|
          candidates << index + 1 if normalized_san(san) == word
        end
        unless candidates.empty?
          ahead = candidates.select { |ply| ply > last_ply }
          pool = ahead.empty? ? candidates : ahead
          target = number.clamp(1, size)
          return pool.min_by { |ply| (ply - target).abs }
        end
      end

      number if number >= 1 && number <= size
    end

    private def self.normalized_san(san : String) : String
      cleaned = san.rstrip("!?+#")
      return "O-O-O" if cleaned == "0-0-0"
      return "O-O" if cleaned == "0-0"

      cleaned
    end

    private def self.strip_tag_prefix(body : String) : String
      body.sub(/\A\s*\((?:you|opponent|W|B)\)\s*/i, "")
    end

    private def self.clean_comment(body : String) : String
      untagged = strip_tag_prefix(body)
      untagged.sub(/\A[!?+#]*\s*[:—–\-]?\s*/, "").strip
    end

    # Restores a cached opening exchange without asking the endpoint:
    # the summary reads as the answer to the same seeded question, so
    # follow-ups carry it in their history like any other reply.
    def replay(answer : String, question : String = SUMMARY_QUESTION) : Nil
      text = question == SUMMARY_QUESTION ? CoachContext.clean_summary(answer) : answer
      @turns << ChatMessage.new("user", question)
      @turns << ChatMessage.new("assistant", text)
      @messages << ChatMessage.new("assistant", text)
    end

    # Takes in an answer that has arrived, if any, keeping it in the
    # history.
    def poll : ChatMessage?
      message = @lock.synchronize { @arrived.shift? }
      return unless message

      @thinking = false
      @messages << message
      message
    end

    # -- Stateless move notes (independent of chat) --------------------------

    def note_busy? : Bool
      @note_lock.synchronize { @note_busy }
    end

    # Starts one stateless note request, tagged with `key` so the caller
    # can store the answer under the position it was asked for. Returns
    # false when a note request is already running. Never touches chat
    # history, visible messages or the chat's thinking flag — so it can
    # run alongside user Q&A on the same Coach safely.
    def request_note(key : String, question : String, context : String,
                     max_tokens : Int32 = 120, system : String = NOTE_SYSTEM) : Bool
      started = @note_lock.synchronize do
        if @note_busy
          false
        else
          @note_busy = true
          true
        end
      end
      return false unless started

      Fiber::ExecutionContext::Isolated.new("coach-note") do
        text : String? = nil
        begin
          reply = complete([] of ChatMessage, question, context, remember: false,
            system: system, max_tokens: max_tokens, read_timeout: NOTE_READ_TIMEOUT)
          text = reply.content.strip
        rescue
          text = nil
        ensure
          @note_lock.synchronize do
            @notes_arrived << {key, text}
            @note_busy = false
          end
        end
      end
      true
    end

    # All notes that finished since the last call: {key, text}, where a nil
    # text means that request failed.
    def poll_notes : Array({String, String?})
      @note_lock.synchronize do
        arrived = @notes_arrived
        @notes_arrived = [] of {String, String?}
        arrived
      end
    end

    # The conversation as the endpoint should see it: the coach's
    # instructions with the position of this moment, then the turns so
    # far, then the new question. Requests that are not part of the
    # conversation (the pre-cooked comments) set `remember` to false.
    private def complete(history : Array(ChatMessage), question : String, context : String,
                         remember : Bool = true, system : String = @system,
                         max_tokens : Int32? = nil, strict_finish : Bool = false,
                         read_timeout : Time::Span = 300.seconds) : ChatMessage
      if @config.provider == "jimmy"
        reply = ask_jimmy(history, question, context, system)
        @turns << reply if remember
        return reply
      end

      turns = [{"role" => "system", "content" => system_prompt(context, system)}]
      history.each do |message|
        turns << {"role" => message.role, "content" => message.content}
      end
      turns << {"role" => "user", "content" => question}

      headers = HTTP::Headers{"Content-Type" => "application/json"}
      headers["Authorization"] = "Bearer #{@config.api_key}" if @config.api_key
      uri = URI.parse("#{@config.base_url.rstrip('/')}/chat/completions")
      # A hung endpoint must not hold the review hostage: give up and let
      # the error through.
      client = HTTP::Client.new(uri)
      client.connect_timeout = 15.seconds
      # The comments batch asks for a line per move of the whole game and
      # uses the default longer budget; short move notes pass a tighter one.
      client.read_timeout = read_timeout
      body = if tokens = max_tokens
               mutable = JSON.parse({model: @config.model, messages: turns}.to_json).as_h
               mutable["max_tokens"] = JSON::Any.new(tokens.to_i64)
               mutable.to_json
             else
               {model: @config.model, messages: turns}.to_json
             end
      response = client.post(uri.request_target, headers: headers, body: body)
      unless response.success?
        raise Error.new("HTTP #{response.status_code} from #{@config.base_url}: #{error_of(response.body)}")
      end

      parsed = JSON.parse(response.body)
      record_served_model(response, parsed)
      content = parsed.dig?("choices", 0, "message", "content")
      raise Error.new("the endpoint answered without content") unless content
      if strict_finish && parsed.dig?("choices", 0, "finish_reason").try(&.as_s?) == "length"
        raise Error.new("the answer was cut off at the token limit")
      end

      reply = ChatMessage.new("assistant", content.as_s)
      @turns << reply if remember
      reply
    rescue ex : Coach::Error
      raise ex
    rescue ex : JSON::ParseException
      raise Error.new("the endpoint did not answer in JSON: #{ex.message}")
    ensure
      client.try(&.close)
    end

    # Remembers when an answer came from a fallback model rather than
    # config.model: the X-Served-Model header from the relay wins, else
    # the body's own "model" field.
    private def record_served_model(response : HTTP::Client::Response, body : JSON::Any) : Nil
      served = response.headers["X-Served-Model"]? || body["model"]?.try(&.as_s?)
      @fallback_served.set(true) if served && served != @config.model
    end

    # Chatjimmy.ai's free, unofficial browser chat: the same port the
    # grafito project made of jimmy-proxy. There is no authentication —
    # the request must look like the web page's own fetches — the system
    # prompt travels inside chatOptions instead of a system message, and
    # the plain-text reply carries a <|stats|> block to strip. Being
    # unofficial, it can turn slow, fussy, or gone at any moment; the
    # comments retry covers a bad day.
    JIMMY_TOP_K      =     8
    JIMMY_PROMPT_CAP = 28000
    JIMMY_STATS      = /<\|stats\|>(.*?)<\|\/stats\|>/m
    JIMMY_UA         = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/145.0.0.0 Safari/537.36"

    # Jimmy's server limits how often an address may ask, and says nowhere
    # how often: nothing on the site or in its scripts names a number,
    # and an ordinary reply carries no rate headers. Rather than find the
    # ceiling by hitting it, every coach in the app takes a turn no
    # closer together than this — fifteen a minute at most — and a
    # refusal is waited out, not shown at once.
    JIMMY_SPACING = 4.seconds
    # What a 429 costs the first time, and how long the waits may grow;
    # the server's own Retry-After outranks them when it sends one.
    JIMMY_BACKOFF     = 30.seconds
    JIMMY_BACKOFF_MAX = 5.minutes
    JIMMY_TRIES       = 3
    # The spacing and the first wait as the app runs them; the specs
    # shrink them so a refused request is not a minute of suite.
    class_property jimmy_spacing : Time::Span = JIMMY_SPACING
    class_property jimmy_backoff : Time::Span = JIMMY_BACKOFF
    @@jimmy_lock : Mutex = Mutex.new
    # When the queue is next free; the specs reset it between examples.
    class_property jimmy_next : Time::Instant? = nil

    # Reserves the next free moment for a jimmy request and returns how
    # long until it: every coach in the process shares the one queue.
    def self.jimmy_turn(now : Time::Instant = Time.instant) : Time::Span
      slot = @@jimmy_lock.synchronize do
        taken = {@@jimmy_next || now, now}.max
        @@jimmy_next = taken + jimmy_spacing
        taken
      end
      slot - now
    end

    # How long to wait before the `attempt`-th retry (counted from one)
    # of a request jimmy refused, `retry_after` being its own word on it.
    def self.jimmy_pause(attempt : Int32, retry_after : Time::Span? = nil) : Time::Span
      grown = attempt <= 1 ? jimmy_backoff : jimmy_backoff * (1 << (attempt - 1))
      {retry_after || Time::Span.zero, grown}.max.clamp(jimmy_backoff, JIMMY_BACKOFF_MAX)
    end

    # The persona, the player's language, and what they are looking at.
    private def system_prompt(context : String, system : String = @system) : String
      base = "#{system}\n\nWhat the player is looking at now:\n#{context}"
      instruction = Lang.coach_instruction
      instruction.empty? ? base : "#{base}\n\n#{instruction}"
    end

    private def ask_jimmy(history : Array(ChatMessage), question : String, context : String,
                          system : String = @system) : ChatMessage
      full_system = system_prompt(context, system)
      messages = history.map { |message| {"role" => message.role, "content" => message.content} }
      messages << {"role" => "user", "content" => question}
      body = {
        "messages":    messages,
        "chatOptions": {
          "selectedModel": @config.model,
          "systemPrompt":  full_system.size > JIMMY_PROMPT_CAP ? full_system[0, JIMMY_PROMPT_CAP] : full_system,
          "topK":          JIMMY_TOP_K,
        },
        "attachment": nil,
      }.to_json

      headers = HTTP::Headers{
        "Content-Type" => "application/json",
        "Accept"       => "*/*",
        "Origin"       => "https://chatjimmy.ai",
        "Referer"      => "https://chatjimmy.ai/",
        "User-Agent"   => JIMMY_UA,
      }
      uri = URI.parse(@config.base_url)
      # The comments batch asks for a line per move of the whole game:
      # under pool load that generation can outlast a couple of minutes.
      response = nil
      JIMMY_TRIES.times do |attempt|
        wait = Coach.jimmy_turn
        sleep wait if wait > Time::Span.zero
        client = HTTP::Client.new(uri)
        client.connect_timeout = 15.seconds
        client.read_timeout = 300.seconds
        response = begin
          client.post(uri.request_target, headers: headers, body: body)
        ensure
          client.close
        end
        break unless response.status_code == 429
        if attempt < JIMMY_TRIES - 1
          pause = Coach.jimmy_pause(attempt + 1, retry_after(response))
          STDERR.puts "chessclub: chatjimmy.ai is limiting requests, waiting #{pause.total_seconds.to_i}s (try #{attempt + 2} of #{JIMMY_TRIES})"
          sleep pause
        end
      end
      response = response || raise Error.new("chatjimmy.ai was not asked")
      unless response.success?
        raise Error.new("HTTP #{response.status_code} from chatjimmy.ai after #{JIMMY_TRIES} tries#{jimmy_detail(response)}")
      end

      content = response.body.gsub(JIMMY_STATS, "").strip
      raise Error.new("chatjimmy.ai answered nothing") if content.empty?

      ChatMessage.new("assistant", content)
    rescue ex : Coach::Error
      raise ex
    rescue ex : Exception
      raise Error.new("chatjimmy.ai did not answer: #{ex.message}")
    end

    # How long jimmy's refusal says to wait, if it says.
    private def retry_after(response : HTTP::Client::Response) : Time::Span?
      response.headers["Retry-After"]?.try(&.to_i?).try(&.seconds)
    end

    # What a refused request carried: the server's own words and the
    # headers that might name its limit — the limit is published nowhere,
    # so its refusals are the only place to read it.
    private def jimmy_detail(response : HTTP::Client::Response) : String
      parts = [] of String
      body = response.body.strip
      parts << "body: #{body[0, 200]}" unless body.empty?
      response.headers.each do |name, value|
        parts << "#{name}: #{value}" if name.downcase.matches?(/rate|limit|retry|remaining/)
      end
      parts.empty? ? "" : " (#{parts.join("; ")})"
    end

    # The message an endpoint puts in its error answer, when it does.
    private def error_of(body : String) : String
      JSON.parse(body).dig?("error", "message").try(&.as_s) || body[0, 200]
    end
  end

  # What the coach is told about the position on the board: the moves so
  # far, the move played there, what the engine thought of it, and the
  # lines it preferred.
  module CoachContext
    # Which side the coached player played, when they played it at all
    # (nil for a spectator or when the username does not match a header).
    def self.player_side(game : Game, user : String?) : Side?
      return if user.nil? || user.empty?

      case user.downcase
      when game.white.downcase then Side::White
      when game.black.downcase then Side::Black
      else
        # A spectator: the moves keep their colours.
      end
    end

    # A side in prose from the coached player's perspective: "you",
    # "your opponent", or "White" / "Black" when there is no coached side.
    def self.player_label(side : Side, player : Side?) : String
      return side.white? ? "White" : "Black" if player.nil?

      side == player ? "you" : "your opponent"
    end

    private def self.player_line(game : Game, user : String) : String
      # Weak models hang "you" on both sides' moves: spell out which
      # side of the move list is theirs, colour by colour.
      case user.downcase
      when game.white.downcase
        "The player being coached is #{user}, playing White. Their opponent #{game.black} plays Black. In the game's moves, every White move is the player's and every Black move is the opponent's.\n"
      when game.black.downcase
        "The player being coached is #{user}, playing Black. Their opponent #{game.white} plays White. In the game's moves, every Black move is the player's and every White move is the opponent's.\n"
      else
        "The player being coached is #{user}, who is reviewing this game as a spectator.\n"
      end
    end

    def self.of(game : Game, verdicts : Hash(Int32, Verdict), judgements : Hash(Int32, Judgement),
                ply : Int32, comments : Hash(Int32, String) = {} of Int32 => String,
                user : String? = nil, what_if : String? = nil) : String
      player = player_side(game, user)
      String.build do |io|
        io << "#{game.white_with_elo} vs #{game.black_with_elo}, result #{game.result.empty? ? "unfinished" : game.result}.\n"
        io << "How it ended: #{game.outcome}.\n" if game.outcome
        io << player_line(game, user) if user && !user.empty?
        # "The game started with the opening": the label belongs to the
        # game, and the model was quick to hand it to the player.
        io << "The game started with the opening: #{game.opening_label}.\n" if game.opening_label
        io << "Evaluations are from white's point of view.\n"
        unless game.moves.empty?
          # Do not call later moves "so far" when the board is stepped
          # back: say plainly which moves are not on the board now.
          if ply >= game.size
            io << "The game so far: #{numbered_moves(game, player)}\n"
          elsif ply.zero?
            io << "The game's full move list (the board is at the starting position, 0 moves played; none of these moves are on the board now): #{numbered_moves(game, player)}\n"
          else
            io << "The game's full move list (the board is at move #{ply} of #{game.size}; moves after move #{ply} are played later and are not on the board now): #{numbered_moves(game, player)}\n"
          end
        end
        io << what_if if what_if
        io << key_moments_block(game, judgements, player)
        io << position_block(game, verdicts, judgements, ply, comments, player)
        # And the ownership said once more, last: the model reads the
        # end of a long prompt best.
        io << ownership_note(game, user)
      end
    end

    # What the player is looking at on the board: the move played there,
    # what the engine thought of it, and the lines it preferred.
    # What the viewer sees on screen now, plus the verdict on the move
    # just played. Suggestions and "top moves" always belong to the
    # position ON the board now (`verdicts[ply]`), never the position
    # before it, so the coach is never told to play an illegal move.
    private def self.position_block(game : Game, verdicts : Hash(Int32, Verdict),
                                    judgements : Hash(Int32, Judgement), ply : Int32,
                                    comments : Hash(Int32, String), player : Side?) : String
      String.build do |io|
        position = Position.new(game.start_fen)
        (ply - 1).times do |index|
          if played = game.move_at(index + 1)
            position.play(played)
          end
        end

        if (san = ply > 0 ? game.moves[ply - 1]? : nil) && (move = game.move_at(ply))
          mover = Review.mover_of(ply, game.white_moves_first?)
          io << "\nThe player is looking at move #{ply}, #{san} (played by #{player_label(mover, player)}).\n"
          io << judgement_line(game, judgements, comments, ply, player)
          position.play(move)
          io << move_facts(move, position)
          io << "Position on the board now — FEN after the move: #{position.fen}\n"
        else
          io << "\nThe player is looking at the starting position.\n"
          io << "Position on the board now — FEN: #{position.fen}\n"
        end

        io << "Side to move in this position: #{position.side_to_move.white? ? "White" : "Black"}.\n"
        if (now_verdict = verdicts[ply]?) && !now_verdict.alternatives.empty?
          io << moves_line(position, now_verdict.alternatives)
        end
      end
    end

    # The facts a move brought about, which need no chess reasoning to
    # know: what was taken, and whether it ended the game or attacked
    # the king. `position` is the position after the move.
    private def self.move_facts(move : Move, after : Position) : String
      String.build do |io|
        io << "It takes a #{move.captured.to_s.downcase}.\n" if move.captured
        if after.checkmate?
          io << "It is checkmate.\n"
        elsif after.in_check?
          io << "It gives check.\n"
        end
      end
    end

    # True unless the note asserts a capture on the played move that
    # contradicts what was actually taken (or a different piece taken).
    # Sentences that plainly discuss alternatives, threats or negations
    # are left alone to avoid rejecting valid engine-line remarks.
    def self.comment_capture_consistent?(comment : String, move : Move?) : Bool
      return true unless move

      expected = move.captured
      claim_re = /(?:take|takes|taking|capture|captures|capturing)\s+(?:back\s+)?(?:a|an|the|their|your)?\s*(?:own\s+)?(pawns?|knights?|bishops?|rooks?|queens?)\b/i
      hedge_re = /\b(better|prefer\w*|engine|instead|should|would|could|might|threat\w*|not|never|miss(?:ed)?|rather|alternative|allow\w*|if)\b/i

      comment.split(/[.;\n]/).each do |sentence|
        next if sentence.strip.empty? || hedge_re.matches?(sentence)

        sentence.scan(claim_re) do |match|
          word = match[1].sub(/s\z/, "").capitalize
          claimed = Kind.parse?(word)
          next unless claimed

          return false unless claimed == expected
        end
      end
      true
    end

    # Keeps only the numbered input lines whose ply is in `plies`, leaving
    # header and ownership lines intact for a chunked request.
    def self.select_comment_lines(context : String, plies : Set(Int32)) : String
      kept = context.lines.select do |line|
        match = line.match(/^\s*(\d+)\s*\|/)
        match ? plies.includes?(match[1].to_i) : true
      end
      kept.join("\n")
    end

    # What the coach is told when it is asked to comment on every move:
    # one line per ply with the facts that need no chess reasoning — who
    # moved, what was taken, checks, the evaluation after, the engine's
    # grade, and for the moves worth regretting the line the engine
    # wanted instead. The more of the "why" the model is handed, the
    # less it has to invent.
    def self.comments(game : Game, judgements : Hash(Int32, Judgement),
                      verdicts : Hash(Int32, Verdict), user : String? = nil) : String
      player = player_side(game, user)
      String.build do |io|
        io << "#{game.white_with_elo} vs #{game.black_with_elo}, result #{game.result.empty? ? "unfinished" : game.result}.\n"
        io << player_line(game, user) if user && !user.empty?
        io << "Evaluations are from white's point of view.\n"
        io << "The moves, one line per ply, with what the engine saw:\n"
        position = Position.new(game.start_fen)
        game.moves.each_with_index do |san, index|
          ply = index + 1
          move = game.move_at(ply)
          next unless move

          io << comments_line(game, judgements, verdicts, position, ply, san, move, player)
          io << "\n"
        end
        io << "How it ended: #{game.outcome}\n" if game.outcome
        io << ownership_note(game, user)
      end
    end

    # One ply's line for #comments: the move and what the engine saw
    # around it. Walks `position` past the move, so the caller's walk
    # stays in step with the game.
    private def self.comments_line(game : Game, judgements : Hash(Int32, Judgement),
                                   verdicts : Hash(Int32, Verdict), position : Position,
                                   ply : Int32, san : String, move : Move,
                                   player : Side?) : String
      mover = Review.mover_of(ply, game.white_moves_first?)
      String.build do |io|
        io << "#{ply}| #{san} (#{mark_for(mover, player)}"
        io << ", takes a #{move.captured.to_s.downcase}" if move.captured
        io << ")"
        io << ", no capture" unless move.captured

        before_fen = position.fen
        position.play(move)
        if position.checkmate?
          io << ", checkmate"
        elsif position.in_check?
          io << ", check"
        end

        if judgement = judgements[ply]?
          io << ": #{judgement.after}, #{judgement.label.label_name}"
          io << verdict_preferred(judgement, verdicts, ply, before_fen)
        end
      end
    end

    # For a move the engine regretted: the move it preferred, what it
    # thought of it, and how it expected the line to run on.
    private def self.verdict_preferred(judgement : Judgement, verdicts : Hash(Int32, Verdict),
                                       ply : Int32, before_fen : String) : String
      return "" unless judgement.better?

      before = verdicts[ply - 1]?
      return "" unless before

      String.build do |io|
        io << ", the engine preferred (not played) #{judgement.best_san}"
        if line = before.alternatives.first?
          io << " (#{line.score})"
          continuation = continuation_of(Position.new(before_fen), line)
          io << ", then #{continuation}" unless continuation.empty?
        end
      end
    end

    # What the coach is told when it is asked to sum a whole game up: who
    # the player is, which side is theirs, and each move with its owner
    # tag, the engine's mark and its evaluation (White's point of view).
    def self.summary(game : Game, judgements : Hash(Int32, Judgement), user : String? = nil) : String
      player = player_side(game, user)
      String.build do |io|
        io << "#{game.white_with_elo} vs #{game.black_with_elo}, result #{game.result.empty? ? "unfinished" : game.result}.\n"
        io << player_line(game, user) if user && !user.empty?
        io << "Evaluations are from white's point of view.\n"
        if judgements.empty?
          io << "The engine did not judge this game.\n"
        else
          io << "The moves by who played them, with the engine's mark and its evaluation after each:\n"
        end

        move_rows(game).each do |label, plys|
          cells = plys.compact_map do |ply|
            marked = move_mark(game, ply, game.white_moves_first?, player) || next
            if judgement = judgements[ply]?
              mark = judgement.label.mark
              marked += " #{mark}" unless mark.empty?
              marked += " (#{judgement.after})"
            end
            marked
          end
          io << "#{label} #{cells.join(" ")}\n" unless cells.empty?
        end
        io << "How it ended: #{game.outcome}\n" if game.outcome
        io << summary_grades_block(game, judgements, player)
        io << key_moments_block(game, judgements, player)
        io << ownership_note(game, user)
      end
    end

    # Explicit grade lists for the summary: the compact symbol rows above
    # are easy for a model to misread (Bb5 with ✓ called a blunder), so the
    # blunders, mistakes and non-blunder inaccuracies are named in words.
    private def self.summary_grades_block(game : Game, judgements : Hash(Int32, Judgement),
                                          player : Side?) : String
      return "" if judgements.empty?

      String.build do |io|
        io << "\nEngine grades by category (authoritative — the marks in the move list are shorthand):\n"
        io << label_group_line(game, judgements, Label::Blunder, "Blunders", player) << "\n"
        io << label_group_line(game, judgements, Label::Mistake, "Mistakes", player) << "\n"
        io << label_group_line(game, judgements, Label::Inaccuracy, "Inaccuracies (not blunders)", player) << "\n"
        io << label_group_line(game, judgements, Label::Miss, "Misses (not blunders)", player) << "\n"
        io << "A move is a blunder ONLY if it appears on the Blunders line above. "
        io << "Inaccuracies, good (✓), and best (★) moves are never blunders.\n"
      end
    end

    private def self.label_group_line(game : Game, judgements : Hash(Int32, Judgement),
                                      label : Label, title : String, player : Side?) : String
      plys = judgements.values.select { |judgement| judgement.label == label }.map(&.ply).sort!
      return "#{title}: none" if plys.empty?

      white_first = game.white_moves_first?
      entries = plys.compact_map do |ply|
        san = game.moves[ply - 1]? || next
        side = Review.mover_of(ply, white_first)
        number = fullmove_number(game, ply)
        prefix = side.white? ? "#{number}." : "#{number}..."
        "#{prefix} #{san} (#{mark_for(side, player)})"
      end
      "#{title}: #{entries.join(", ")}"
    end

    # Drops a leading conversational preface ("I'd be happy to help…") when
    # a real summary follows after a blank line; never eats a one-paragraph
    # answer or a normal opening paragraph.
    def self.clean_summary(text : String) : String
      parts = text.split("\n\n", 2)
      return text unless parts.size == 2

      head = parts[0].strip
      tail = parts[1].strip
      return text if tail.empty?

      preface_re = /\A(?:I'd be happy|I would be happy|Here is|Here's|Sure|Certainly|Okay,|Of course)/i
      preface_re.matches?(head) ? tail : text
    end

    # How the engine graded the move on the board, for the context.
    private def self.judgement_line(game : Game, judgements : Hash(Int32, Judgement),
                                    comments : Hash(Int32, String), ply : Int32, player : Side?) : String
      String.build do |io|
        judgement = judgements[ply]?
        san = game.moves[ply - 1]?
        if judgement && san
          mover = Review.mover_of(ply, game.white_moves_first?)
          io << "The engine's verdict on #{san} (played by #{player_label(mover, player)}): #{judgement.label.label_name}"
          io << ", giving up #{("%.1f" % judgement.loss)} pawns" if judgement.loss > 0.05
          io << ".\n"
          io << "Evaluation before the move: #{judgement.before}, after: #{judgement.after} (White's point of view).\n"
          if note = comments[ply]?
            io << "Your earlier one-line comment on this move: \"#{note}\"\n"
          end
          if best_san = judgement.best_san
            io << "The engine would have played instead: #{best_san}.\n"
          end
        else
          io << "The engine did not judge this game (no engine, or depth 0).\n"
        end
      end
    end

    # The engine's rated moves for any position, in SAN, each with how
    # the engine expects the line to run on — so the coach can explain
    # the tactical consequences, and can only suggest moves that exist.
    # Scores stay in white's view, as everywhere in the context.
    def self.moves_line(position : Position, lines : Array(Line)) : String
      named = lines.compact_map do |line|
        candidate = position.from_uci(line.move)
        next unless candidate

        detail = line.score.to_s
        continuation = continuation_of(position, line)
        detail += ", then #{continuation}" unless continuation.empty?
        "#{San.of(position, candidate)} (#{detail})"
      end
      return "" if named.empty?

      "The engine's top moves here (scores from White's point of view) — suggest only these: #{named.join(", ")}.\n"
    end

    # How the engine expects a line to run on after its first move, in
    # SAN: the continuation it gave with the candidate. The line's first
    # move is the candidate itself — played here, not reported, since
    # the caller names it already.
    def self.continuation_of(position : Position, line : Line, limit : Int32 = 3) : String
      walk = Position.new(position.fen)
      parts = [] of String
      line.pv.first(limit + 1).each_with_index do |uci, index|
        move = walk.from_uci(uci)
        break unless move

        parts << San.of(walk, move) if index > 0
        walk.play(move)
      end
      parts.join(", ")
    end

    # The moves as "1. e4 e5 2. f4 exf4".
    # The moves as numbered pairs, each marked with the colour that
    # played it: "(W)" for White, "(B)" for Black. A list of bare SAN
    # moves reads as White's whenever the number is whole, so a model
    # can hand the coached player's own moves to their opponent — which
    # it did, on a game played with Black, while the sentence naming
    # their colour was in the very same context.
    # The moves that decided the game, with the engine's grades and
    # what each cost. Without these the coach is asked to summarise a
    # game it has only the move list for, and it guesses which moves
    # were the bad ones — which is where the useless advice came from.
    private def self.key_moments_block(game : Game, judgements : Hash(Int32, Judgement),
                                       player : Side?) : String
      # The mistakes worth naming, and the moves worth keeping: the rest
      # of the game is not the point.
      worth = judgements.values
        .select { |judgement| judgement.label.in?(Label::Blunder, Label::Mistake, Label::Inaccuracy, Label::Miss, Label::Great, Label::Brilliant) }
        .sort_by! { |judgement| -judgement.loss }
        .first(8)
      return "" if worth.empty?

      white_first = game.white_moves_first?
      String.build do |io|
        io << "\nThe moments that decided the game, with the engine's grades:\n"
        worth.sort_by!(&.ply).each do |judgement|
          san = game.moves[judgement.ply - 1]? || next
          side = Review.mover_of(judgement.ply, white_first)
          owner = mark_for(side, player)
          # The move's number as the scoresheet has it — 11. Qc5 or
          # 11... Qc5 — derived from the game's starting side and fullmove.
          number = fullmove_number(game, judgement.ply)
          prefix = side.white? ? "#{number}." : "#{number}..."
          written = "#{prefix} #{san}"
          cost = judgement.loss >= 0 ? "#{judgement.loss.round(2)} pawns of value lost" : "#{(-judgement.loss).round(2)} pawns gained"
          io << "#{written} (#{owner}) — #{judgement.label.label_name}, #{cost}\n"
        end
      end
    end

    # Whose moves are whose, said at the end of the context where the
    # model reads it best. Never leaves a bare contradiction when the
    # viewer is a spectator: say so explicitly for (W)/(B) contexts too.
    private def self.ownership_note(game : Game, user : String?) : String
      unless player_side(game, user)
        return "The moves marked (W) were played by White and (B) by Black. " \
               "This viewer is not one of the players named here: never call a (W) or (B) move 'your' move.\n"
      end

      "The moves marked (you) are the player's own moves; the moves marked (opponent) belong to the other player. " \
      "Only ever call a (you) move the player's, and an (opponent) move the opponent's.\n"
    end

    # The moves as numbered rows honouring the starting side and FEN
    # fullmove number, each tagged (you)/(opponent) or (W)/(B).
    private def self.numbered_moves(game : Game, player : Side?) : String
      white_first = game.white_moves_first?
      rows = move_rows(game).map do |label, plys|
        cells = plys.compact_map { |ply| move_mark(game, ply, white_first, player) }
        "#{label} #{cells.join(" ")}"
      end
      rows.join(" ")
    end

    # Row labels and the plies each row holds (one row per full move; a
    # leading Black move gets its own "n..." row).
    private def self.move_rows(game : Game) : Array(Tuple(String, Array(Int32)))
      white_first = game.white_moves_first?
      rows = [] of Tuple(String, Array(Int32))
      ply = 1
      while ply <= game.size
        side = Review.mover_of(ply, white_first)
        number = fullmove_number(game, ply)
        label = side.white? ? "#{number}." : "#{number}..."
        plys = [ply]
        if side.white? && ply + 1 <= game.size
          plys << ply + 1
        end
        rows << {label, plys}
        ply += plys.size
      end
      rows
    end

    private def self.fullmove_number(game : Game, ply : Int32) : Int32
      start = starting_move_number(game)
      game.white_moves_first? ? start + (ply - 1) // 2 : start + ply // 2
    end

    private def self.starting_move_number(game : Game) : Int32
      (game.start_fen.split(' ')[5]?.try(&.to_i?) || 1).clamp(1, Int32::MAX)
    end

    # One ply of the list: the move and who played it. Nil when the
    # game has no move there.
    private def self.move_mark(game : Game, ply : Int32, white_first : Bool, player : Side?) : String?
      san = game.moves[ply - 1]? || return
      side = Review.mover_of(ply, white_first)
      "#{san}(#{mark_for(side, player)})"
    end

    # The mark for a side: whose move it is, from the player's side of
    # the board.
    private def self.mark_for(side : Side, player : Side?) : String
      return side.white? ? "W" : "B" if player.nil?

      side == player ? "you" : "opponent"
    end
  end
end

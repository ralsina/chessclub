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
      You are a chess coach helping a club player review a game they played.
      With every question you receive what the player is looking at: the
      moves so far, the position's evaluation, how the move played was
      classified, and the moves the engine rated best. Explain concretely,
      in terms of tactics, material and plans, and keep answers short —
      a few paragraphs at most. Name moves in standard algebraic
      notation. Trust the numbers you are given; they come from Stockfish.
      When you suggest a move, suggest ONLY moves listed in the engine's
      top moves for the position (plus obvious recaptures of those
      lines); never invent a move that is not in the lists, and if the
      move you want is not there, say so plainly.
      The context names the player being coached and their colour. You
      are their coach, never a player: address that player as "you",
      refer to their opponent by name or colour, and never speak of the
      coached player's side as "me", "us" or "we". "You" may only
      describe the coached player's own moves: when a move was the
      opponent's, say so — "your opponent's 6.b4" — never attribute an
      opponent's move to the player, whichever side it was on.
      The moves in the context are marked "you" and "opponent". A move
      marked "you" is the player's: call it "your move". A move marked
      "opponent" is theirs: call it "your opponent's move". Never call
      the player's own move "White's" or "Black's".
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

    # The opening question for the pre-cooked comments: answered outside
    # the conversation, one line per half-move. The ply and the move are
    # spelled out in every line, because a bare number is read as a move
    # count by the model about as often as a ply, and then every comment
    # lands on the wrong move.
    COMMENTS_QUESTION = "Write one short coaching comment for every move of this game — every half-move, White and Black each get their own line. At most one sentence each, plain text, no markdown. Say what the move was trying to do, or why it was good or bad, using the engine's verdict where it matters; do not just repeat the numbers. Number the lines by ply — a ply is one move by one player: ply 1 is White's first move, ply 2 is Black's reply, ply 3 is White's second move, and so on, up to the last move played. Begin every line with the ply, then the move itself as written in the game, then your comment, in exactly this format:\n1| e4 — the comment\n2| e5 — the comment\nWork through the moves listed below in order; every one gets a line."

    @context : -> String
    # Every turn, including the coach's own opening ones, as the endpoint
    # should see it.
    @turns : Array(ChatMessage)
    # Replies that finished and are not taken in yet. The request runs in
    # its own execution context, so they cross through here under a lock.
    @arrived : Array(ChatMessage)
    @lock : Mutex
    # The pre-cooked comments, while they are being asked for and once
    # they have arrived.
    @comments_requested : Bool = false
    @comments_done : Hash(Int32, String)? = nil
    # The coach's own execution context. Its fiber keeps running while the
    # window waits in CUI's event loop, which is where the endpoint is
    # asked. One worker: the coach never asks twice at once.

    # The endpoint this coach asks, for cache keys and the like.
    getter config : Config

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
      @thinking = false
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
        keep(complete(history, question, context))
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
    # context. `moves` is the game's SAN list: it is appended to the
    # context as a ply-by-ply listing, and used to file each answer line
    # under the move it actually names. Nothing waits; they arrive
    # through #poll_comments. Asked once; runs on its own thread with
    # `remember: false` so it never touches the conversation's turns.
    #
    # One failed round trip must not cost the whole game its comments:
    # the request is retried, a little longer apart each time, before it
    # is given up for empty.
    def request_comments(context : String, moves : Array(String)? = nil,
                         retry_wait : Time::Span = 3.seconds) : Nil
      return if @comments_requested

      @comments_requested = true
      Fiber::ExecutionContext::Isolated.new("coach") do
        full = context
        if moves && !moves.empty?
          listing = moves.map_with_index { |san, index| "#{index + 1}| #{san}" }.join(" ")
          full = "#{context}\nThe moves by ply: #{listing}"
        end

        comments = {} of Int32 => String
        3.times do |attempt|
          begin
            reply = complete(Array(ChatMessage).new, COMMENTS_QUESTION, full, remember: false)
            comments = Coach.parse_comments(reply.content, moves)
            break unless comments.empty?

            warn_comments(attempt, "the answer had no usable comment lines")
          rescue ex : Exception
            warn_comments(attempt, ex.message || "the request failed")
          end
          sleep retry_wait * (attempt + 1) unless attempt == 2
        end
        @lock.synchronize { @comments_done = comments }
      end
    end

    private def warn_comments(attempt : Int32, reason : String) : Nil
      STDERR.puts "chessclub: the coach's comments came to nothing (attempt #{attempt + 1} of 3): #{reason}"
    end

    # The comments that arrived, if any. An empty hash means the endpoint
    # was asked and answered with nothing usable.
    def poll_comments : Hash(Int32, String)?
      @lock.synchronize do
        done = @comments_done
        @comments_done = nil
        done
      end
    end

    # Reads "12| the comment" lines out of an answer. Anything else —
    # introductions, code fences — is ignored. When `moves` is given,
    # lines that name their move ("12| Nf3 — develops") are filed under
    # the ply where that move really is: the number on the line is
    # whatever the model counted, and models count moves as often as
    # plies, which once put every comment on the wrong move.
    def self.parse_comments(text : String, moves : Array(String)? = nil) : Hash(Int32, String)
      comments = {} of Int32 => String
      text.each_line do |line|
        stripped = line.strip
        next if stripped.empty? || stripped.starts_with?("```")

        if (match = stripped.match(/\A(\d+)\s*\|\s*(.+)\z/)) && (number = match[1].to_i?)
          rest = match[2]
          ply = number
          if moves && (head = rest.match(/\A([A-Za-z0-9][A-Za-z0-9\-+=#]*)/))
            word = head[1].rstrip("!?+#")
            if found = moves.index(word)
              ply = found + 1
              rest = rest[head[0].size..]
            end
          end
          comment = rest.sub(/\A\s*[!?+#]*\s*[:—–\-]?\s*/, "").strip
          comments[ply] = comment unless comment.empty?
        end
      end
      comments
    end

    # Restores a cached opening exchange without asking the endpoint:
    # the summary reads as the answer to the same seeded question, so
    # follow-ups carry it in their history like any other reply.
    def replay(answer : String, question : String = SUMMARY_QUESTION) : Nil
      @turns << ChatMessage.new("user", question)
      @turns << ChatMessage.new("assistant", answer)
      @messages << ChatMessage.new("assistant", answer)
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

    # The conversation as the endpoint should see it: the coach's
    # instructions with the position of this moment, then the turns so
    # far, then the new question. Requests that are not part of the
    # conversation (the pre-cooked comments) set `remember` to false.
    private def complete(history : Array(ChatMessage), question : String, context : String,
                         remember : Bool = true) : ChatMessage
      if @config.provider == "jimmy"
        reply = ask_jimmy(history, question, context)
        @turns << reply if remember
        return reply
      end

      turns = [{"role" => "system", "content" => system_prompt(context)}]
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
      # The comments batch asks for a line per move of the whole game:
      # under pool load that generation can outlast a couple of minutes.
      client.read_timeout = 300.seconds
      response = client.post(uri.request_target, headers: headers,
        body: {model: @config.model, messages: turns}.to_json)
      unless response.success?
        raise Error.new("HTTP #{response.status_code} from #{@config.base_url}: #{error_of(response.body)}")
      end

      content = JSON.parse(response.body).dig?("choices", 0, "message", "content")
      raise Error.new("the endpoint answered without content") unless content

      reply = ChatMessage.new("assistant", content.as_s)
      @turns << reply if remember
      reply
    rescue ex : Coach::Error
      raise ex
    rescue ex : JSON::ParseException
      raise Error.new("the endpoint did not answer in JSON: #{ex.message}")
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
    private def system_prompt(context : String) : String
      base = "#{@system}\n\nWhat the player is looking at now:\n#{context}"
      instruction = Lang.coach_instruction
      instruction.empty? ? base : "#{base}\n\n#{instruction}"
    end

    private def ask_jimmy(history : Array(ChatMessage), question : String, context : String) : ChatMessage
      system = system_prompt(context)
      messages = history.map { |message| {"role" => message.role, "content" => message.content} }
      messages << {"role" => "user", "content" => question}
      body = {
        "messages":    messages,
        "chatOptions": {
          "selectedModel": @config.model,
          "systemPrompt":  system.size > JIMMY_PROMPT_CAP ? system[0, JIMMY_PROMPT_CAP] : system,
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
        response = client.post(uri.request_target, headers: headers, body: body)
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
    # Who the review is for, as the context says it: one of the players,
    # or a spectator.
    # Which side the coached player played, when they played it at all.
    private def self.player_side(game : Game, user : String?) : Side?
      return if user.nil? || user.empty?

      case user.downcase
      when game.white.downcase then Side::White
      when game.black.downcase then Side::Black
      else
        # A spectator: the moves keep their colours.
      end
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
      String.build do |io|
        io << "#{game.white} vs #{game.black}, result #{game.result.empty? ? "unfinished" : game.result}.\n"
        io << "How it ended: #{game.outcome}.\n" if game.outcome
        io << player_line(game, user) if user && !user.empty?
        # "The game started with the opening": the label belongs to the
        # game, and the model was quick to hand it to the player.
        io << "The game started with the opening: #{game.opening_label}.\n" if game.opening_label
        io << "Evaluations are from white's point of view.\n"
        unless game.moves.empty?
          io << "The game so far: #{numbered_moves(game, player_side(game, user))}\n"
        end
        io << what_if if what_if
        io << key_moments_block(game, judgements, player_side(game, user))
        io << position_block(game, verdicts, judgements, ply, comments)
        # And the ownership said once more, last: the model reads the
        # end of a long prompt best.
        io << ownership_note(game, user)
      end
    end

    # What the player is looking at on the board: the moves so far, the
    # move played there, what the engine thought of it, and the lines it
    # preferred.
    private def self.position_block(game : Game, verdicts : Hash(Int32, Verdict),
                                    judgements : Hash(Int32, Judgement), ply : Int32,
                                    comments : Hash(Int32, String)) : String
      String.build do |io|
        position = Position.new(game.start_fen)
        (ply - 1).times do |index|
          if played = game.move_at(index + 1)
            position.play(played)
          end
        end

        if (san = ply > 0 ? game.moves[ply - 1]? : nil) && (move = game.move_at(ply))
          io << "\nThe player is looking at move #{ply}, #{san} (played by #{Review.mover_of(ply, game.white_moves_first?)}).\n"
          io << judgement_line(judgements, comments, ply)
          if (verdict = verdicts[ply - 1]?) && !verdict.alternatives.empty?
            io << top_moves_line(verdict, position, ply, game.white_moves_first?)
          end
          io << "FEN before the move: #{position.fen}\n"
          position.play(move)
          io << move_facts(move, position)
          io << "FEN after the move: #{position.fen}\n"
        else
          io << "\nThe player is looking at the starting position.\n"
          io << "FEN: #{position.fen}\n"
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
        io << "#{game.white} vs #{game.black}, result #{game.result.empty? ? "unfinished" : game.result}.\n"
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

        before_fen = position.fen
        position.play(move)
        if position.checkmate?
          io << ", checkmate"
        elsif position.in_check?
          io << ", check"
        end

        if judgement = judgements[ply]?
          io << ": #{judgement.after}, #{judgement.label.label_name}"
          io << verdict_preferred(judgement, verdicts, mover, ply, before_fen)
        end
      end
    end

    # For a move the engine regretted: the move it preferred, what it
    # thought of it, and how it expected the line to run on.
    private def self.verdict_preferred(judgement : Judgement, verdicts : Hash(Int32, Verdict),
                                       mover : Side, ply : Int32, before_fen : String) : String
      return "" unless judgement.better?

      before = verdicts[ply - 1]?
      return "" unless before

      String.build do |io|
        io << ", the engine preferred #{judgement.best_san}"
        if line = before.alternatives.first?
          io << " (#{line.score.for(mover)})"
          continuation = continuation_of(Position.new(before_fen), line)
          io << ", then #{continuation}" unless continuation.empty?
        end
      end
    end

    # What the coach is told when it is asked to sum a whole game up: the
    # moves with the engine's mark and its evaluation for each.
    def self.summary(game : Game, judgements : Hash(Int32, Judgement)) : String
      String.build do |io|
        io << "#{game.white} vs #{game.black}, result #{game.result.empty? ? "unfinished" : game.result}.\n"
        io << "Evaluations are from white's point of view.\n"
        if judgements.empty?
          io << "The engine did not judge this game.\n"
        else
          io << "The moves, with the engine's mark and its evaluation after each (from white's point of view):\n"
        end

        ((game.size + 1) // 2).times do |index|
          io << "#{index + 1}."
          [index * 2 + 1, index * 2 + 2].each do |ply|
            next unless san = game.moves[ply - 1]?

            io << " #{san}"
            if judgement = judgements[ply]?
              io << " #{judgement.label.mark}" unless judgement.label.mark.empty?
              io << " (#{judgement.after})"
            end
          end
          io << "\n"
        end
        io << "How it ended: #{game.outcome}\n" if game.outcome
      end
    end

    # How the engine graded the move on the board, for the context.
    private def self.judgement_line(judgements : Hash(Int32, Judgement),
                                    comments : Hash(Int32, String), ply : Int32) : String
      String.build do |io|
        judgement = judgements[ply]?
        if judgement
          io << "The engine judged it #{judgement.label.label_name}"
          io << ", giving up #{("%.1f" % judgement.loss)} pawns" if judgement.loss > 0.05
          io << ".\n"
          io << "Evaluation before the move: #{judgement.before}, after: #{judgement.after}.\n"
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

      "The engine's top moves here — suggest only these: #{named.join(", ")}.\n"
    end

    # The engine's rated moves for the position, in SAN, each with how
    # the engine expects the line to run on — so the coach can explain
    # the tactical consequences, and can only suggest moves that exist.
    private def self.top_moves_line(verdict : Verdict, position : Position, ply : Int32, white_first : Bool) : String
      named = verdict.alternatives.compact_map do |line|
        candidate = position.from_uci(line.move)
        next unless candidate

        detail = line.score.for(Review.mover_of(ply, white_first)).to_s
        continuation = continuation_of(position, line)
        detail += ", then #{continuation}" unless continuation.empty?
        "#{San.of(position, candidate)} (#{detail})"
      end
      return "" if named.empty?

      "The engine's top moves here — suggest only these: #{named.join(", ")}.\n"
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
          # The move's number as the scoresheet has it — 11. Qc5, not a
          # ply count: the model counts moves by what it reads.
          number = (judgement.ply + 1) // 2
          written = side.white? ? "#{number}. #{san}" : "#{number}...#{san}"
          cost = judgement.loss >= 0 ? "#{judgement.loss.round(2)} pawns of value lost" : "#{(-judgement.loss).round(2)} pawns gained"
          io << "#{written} (#{owner}) — #{judgement.label.label_name}, #{cost}\n"
        end
      end
    end

    # Whose moves are whose, said at the end of the context where the
    # model reads it best.
    private def self.ownership_note(game : Game, user : String?) : String
      side = player_side(game, user)
      return "" if side.nil?

      "The moves marked (you) are the player's own moves; the moves marked (opponent) belong to the other player. " \
      "Only ever call a (you) move the player's, and an (opponent) move the opponent's.\n"
    end

    # The moves, each marked with the side that played it as "you" or
    # "opponent" when the player is one of them: a colour asks the model
    # to work out whose move it is, and this model gets that wrong —
    # it handed the player's own move to their opponent, with the
    # instruction that says otherwise sitting in the same context.
    private def self.numbered_moves(game : Game, player : Side?) : String
      white_first = game.white_moves_first?
      rows = [] of String
      ((game.size + 1) // 2).times do |index|
        pair = [move_mark(game, index * 2 + 1, white_first, player),
                move_mark(game, index * 2 + 2, white_first, player)].compact.join(" ")
        rows << "#{index + 1}. #{pair}"
      end
      rows.join(" ")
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

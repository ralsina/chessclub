require "json"
require "http/client"

require "./engine"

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

    record Config, base_url : String, model : String, api_key : String?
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
      TEXT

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
    @worker : Fiber::ExecutionContext::Parallel

    def initialize(@config : Config, &context : -> String)
      @messages = [] of ChatMessage
      @turns = [] of ChatMessage
      @arrived = [] of ChatMessage
      @lock = Mutex.new
      @worker = Fiber::ExecutionContext::Parallel.new("coach", 1)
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
      @worker.spawn do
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
    # through #poll_comments. Asked once; runs on the coach's worker
    # after anything already queued.
    #
    # One failed round trip must not cost the whole game its comments:
    # the request is retried, a little longer apart each time, before it
    # is given up for empty.
    def request_comments(context : String, moves : Array(String)? = nil,
                         retry_wait : Time::Span = 3.seconds) : Nil
      return if @comments_requested

      @comments_requested = true
      @worker.spawn do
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
      turns = [{"role" => "system", "content" => "#{SYSTEM}\n\nWhat the player is looking at now:\n#{context}"}]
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
      client.read_timeout = 150.seconds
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

    # The message an endpoint puts in its error answer, when it does.
    private def error_of(body : String) : String
      JSON.parse(body).dig?("error", "message").try(&.as_s) || body[0, 200]
    end
  end

  # What the coach is told about the position on the board: the moves so
  # far, the move played there, what the engine thought of it, and the
  # lines it preferred.
  module CoachContext
    def self.of(game : Game, verdicts : Hash(Int32, Verdict), judgements : Hash(Int32, Judgement),
                ply : Int32, comments : Hash(Int32, String) = {} of Int32 => String) : String
      String.build do |io|
        io << "#{game.white} vs #{game.black}, result #{game.result.empty? ? "unfinished" : game.result}.\n"
        io << "The game so far: #{numbered_moves(game)}\n" unless game.moves.empty?

        position = Position.new(game.start_fen)
        (ply - 1).times do |index|
          if played = game.move_at(index + 1)
            position.play(played)
          end
        end

        if (san = ply > 0 ? game.moves[ply - 1]? : nil) && (move = game.move_at(ply))
          io << "\nThe player is looking at move #{ply}, #{san} (played by #{Review.mover_of(ply)}).\n"
          io << judgement_line(judgements, comments, ply)
          if (verdict = verdicts[ply - 1]?) && !verdict.alternatives.empty?
            io << top_moves_line(verdict, position, ply)
          end
          io << "FEN before the move: #{position.fen}\n"
          position.play(move)
          io << "FEN after the move: #{position.fen}\n"
        else
          io << "\nThe player is looking at the starting position.\n"
          io << "FEN: #{position.fen}\n"
        end
      end
    end

    # What the coach is told when it is asked to sum a whole game up: the
    # moves with the engine's verdict and evaluation for each.
    def self.summary(game : Game, judgements : Hash(Int32, Judgement)) : String
      String.build do |io|
        io << "#{game.white} vs #{game.black}, result #{game.result.empty? ? "unfinished" : game.result}.\n"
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

    # The engine's rated moves for the position, in SAN, so the coach
    # can only suggest moves that exist.
    private def self.top_moves_line(verdict : Verdict, position : Position, ply : Int32) : String
      named = verdict.alternatives.compact_map do |line|
        candidate = position.from_uci(line.move)
        "#{San.of(position, candidate)} (#{line.score.for(Review.mover_of(ply))})" if candidate
      end
      return "" if named.empty?

      "The engine's top moves here — suggest only these: #{named.join(", ")}.\n"
    end

    # The moves as "1. e4 e5 2. f4 exf4".
    private def self.numbered_moves(game : Game) : String
      String.build do |io|
        ((game.size + 1) // 2).times do |index|
          io << " " unless index == 0
          io << "#{index + 1}. #{game.moves[index * 2]}"
          io << " #{game.moves[index * 2 + 1]}" if game.moves.size > index * 2 + 1
        end
      end
    end
  end
end

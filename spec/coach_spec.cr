require "spec"
require "http/server"
require "../src/llm"

module Chessclub
  # Waits until the coach has taken in an answer, or fails the example.
  def self.wait_for_reply(coach : Coach) : Coach::ChatMessage
    reply = nil
    500.times do
      reply = coach.poll
      break if reply

      sleep 10.milliseconds
    end
    raise "the coach never answered" unless reply

    reply
  end

  # A chat endpoint on the loopback, answering what `answer` says (given
  # the request body), and remembering what it was asked.
  def self.fake_endpoint(status : Int32 = 200, &answer : String -> String) : {HTTP::Server, Channel({String, String?})}
    # Buffered: the endpoint must be able to finish answering before the
    # example gets around to reading what it was asked.
    asked = Channel({String, String?}).new(32)
    server = HTTP::Server.new do |context|
      body = context.request.body.try(&.gets_to_end) || ""
      asked.send({body, context.request.headers["Authorization"]?})
      context.response.content_type = "application/json"
      context.response.status_code = status
      context.response.print(answer.call(body))
    end
    {server, asked}
  end

  describe Coach do
    it "assembles the copyable coach text" do
      messages = [
        Coach::ChatMessage.new("user", "why was Qf3 bad?"),
        Coach::ChatMessage.new("assistant", "It hung a knight."),
        Coach::ChatMessage.new("error", "the endpoint failed"),
      ]
      # The coach's own words only, in order.
      Coach.copy_text(messages, {} of Int32 => String, [] of String)
        .should eq("It hung a knight.")

      # The per-move comments follow, by ply, with the game's moves.
      comments = {2 => "takes the center", 1 => "best by test"}
      text = Coach.copy_text(messages, comments, ["e4", "e5"]) || raise "there is text"
      text.should contain("1| e4 — best by test")
      text.should contain("2| e5 — takes the center")
      first = text.index("It hung a knight.") || raise "the reply is in the text"
      second = text.index("1| e4") || raise "the comments are in the text"
      first.should be < second

      # Nothing said at all: nothing to copy.
      Coach.copy_text([] of Coach::ChatMessage, {} of Int32 => String, [] of String)
        .should be_nil
    end

    it "answers through an endpoint, with the position in the system prompt" do
      server, asked = Chessclub.fake_endpoint do
        {"choices" => [{"message" => {"role" => "assistant", "content" => "castle more"}}]}.to_json
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      coach = Coach.new(Coach::Config.new("http://127.0.0.1:#{address.port}/v1", "test-model", "secret")) { "a position" }
      coach.thinking?.should be_false
      coach.ask("  why did I lose the knight? ")
      coach.thinking?.should be_true

      reply = Chessclub.wait_for_reply(coach)
      coach.thinking?.should be_false
      reply.role.should eq("assistant")
      reply.content.should eq("castle more")
      coach.messages.map(&.role).should eq(["user", "assistant"])
      coach.messages.first.content.should eq("why did I lose the knight?")

      body, auth = asked.receive
      auth.should eq("Bearer secret")
      request = JSON.parse(body)
      request["model"].as_s.should eq("test-model")
      turns = request["messages"].as_a
      turns.first["role"].as_s.should eq("system")
      turns.first["content"].as_s.should contain("a position")
      turns.last["role"].as_s.should eq("user")
      turns.last["content"].as_s.should eq("why did I lose the knight?")

      # A second question carries the first exchange along.
      coach.ask("and now?")
      Chessclub.wait_for_reply(coach)
      body, _auth = asked.receive
      turns = JSON.parse(body)["messages"].as_a
      turns.map(&.["role"].as_s).should eq(["system", "user", "assistant", "user"])

      server.close
    end

    it "can open the conversation itself, without showing its question" do
      server, asked = Chessclub.fake_endpoint do
        {"choices" => [{"message" => {"role" => "assistant", "content" => "you lost a knight"}}]}.to_json
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      coach = Coach.new(Coach::Config.new("http://127.0.0.1:#{address.port}/v1", "test-model", nil)) { "now" }
      coach.seed("summarize this", "the whole game")

      reply = Chessclub.wait_for_reply(coach)
      reply.role.should eq("assistant")
      # The question is a real turn for the endpoint, but not the player's.
      coach.messages.map(&.role).should eq(["assistant"])

      body, _auth = asked.receive
      turns = JSON.parse(body)["messages"].as_a
      turns.map(&.["role"].as_s).should eq(["system", "user"])
      turns.last["content"].as_s.should eq("summarize this")
      turns.first["content"].as_s.should contain("the whole game")

      # A later question carries the opening exchange along.
      coach.ask("why?")
      Chessclub.wait_for_reply(coach)
      body, _auth = asked.receive
      turns = JSON.parse(body)["messages"].as_a
      turns.map(&.["role"].as_s).should eq(["system", "user", "assistant", "user"])

      server.close
    end

    it "parses one comment per line out of an answer" do
      text = "Here are the comments:\n```\n1| good developing move\n\n18 | loses a piece; better was g6\n45|\nnope\n```\nDone."
      comments = Coach.parse_comments(text)
      comments.size.should eq(2)
      comments[1]?.should eq("good developing move")
      comments[18]?.should eq("loses a piece; better was g6")
    end

    it "files a comment under the move it names, not the line's number" do
      # The model numbered by move count (two plies per number) but named
      # the move on every line, as the prompt now asks it to.
      moves = ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6"]
      text = "1| e4 — seizes the centre\n1| e5 — the mirror reply\n" \
             "2| Nf3! develops with a hit on e5\n2| Nc6: defends e5\n" \
             "3| Bb5?? loses nothing yet\n3| a6 asks the bishop why\n"
      comments = Coach.parse_comments(text, moves)

      comments.size.should eq(6)
      comments[1]?.should eq("seizes the centre")
      comments[2]?.should eq("the mirror reply")
      comments[3]?.should eq("develops with a hit on e5")
      comments[4]?.should eq("defends e5")
      comments[5]?.should eq("loses nothing yet")
      comments[6]?.should eq("asks the bishop why")
    end

    it "keeps the line's number for comments that name no move" do
      moves = ["e4", "e5"]
      comments = Coach.parse_comments("1| good developing move\n2| an ordinary reply\n", moves)
      comments[1]?.should eq("good developing move")
      comments[2]?.should eq("an ordinary reply")
    end

    it "asks the comments request with the ply listing when moves are given" do
      server, asked = Chessclub.fake_endpoint do
        {"choices" => [{"message" => {"role" => "assistant", "content" => "1| an opening\n"}}]}.to_json
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      coach = Coach.new(Coach::Config.new("http://127.0.0.1:#{address.port}/v1", "test-model", nil)) { "now" }
      coach.request_comments("the whole game", ["e4", "e5"])
      comments = nil
      500.times do
        comments = coach.poll_comments
        break if comments

        sleep 10.milliseconds
      end
      raise "the comments never arrived" unless comments

      body, _auth = asked.receive
      body.should contain("The moves by ply: 1| e4 2| e5")
      server.close
    end

    it "fetches comments for every move, outside the conversation" do
      server, asked = Chessclub.fake_endpoint do
        {"choices" => [{"message" => {"role" => "assistant", "content" => "1| an opening\n2| the reply\n"}}]}.to_json
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      coach = Coach.new(Coach::Config.new("http://127.0.0.1:#{address.port}/v1", "test-model", nil)) { "now" }
      coach.poll_comments.should be_nil

      coach.request_comments("the whole game")
      comments = nil
      500.times do
        comments = coach.poll_comments
        break if comments

        sleep 10.milliseconds
      end
      raise "the comments never arrived" unless comments

      comments[1]?.should eq("an opening")
      comments[2]?.should eq("the reply")
      # Not part of the conversation: nothing to show, nothing to remember.
      coach.messages.should be_empty
      body, _auth = asked.receive
      turns = JSON.parse(body)["messages"].as_a
      turns.map(&.["role"].as_s).should eq(["system", "user"])
      turns.first["content"].as_s.should contain("the whole game")
      turns.last["content"].as_s.should contain("one short coaching comment")

      server.close
    end

    it "speaks chatjimmy's dialect when the provider is jimmy" do
      server, asked = Chessclub.fake_endpoint do
        "working on it\n<|stats|>{\"prefill_tokens\":12,\"decode_tokens\":3}<|/stats|>"
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      coach = Coach.new(Coach::Config.new("http://127.0.0.1:#{address.port}/api/chat", "llama3.1-8B", nil, provider: "jimmy")) { "now" }
      coach.seed("opening question", "the whole position")
      reply = Chessclub.wait_for_reply(coach)
      reply.content.should eq("working on it")

      body, _auth = asked.receive
      parsed = JSON.parse(body)
      # The system prompt rides in chatOptions, not as a system message.
      turns = parsed["messages"].as_a
      turns.map(&.["role"].as_s).should eq(["user"])
      turns.first["content"].as_s.should eq("opening question")
      options = parsed["chatOptions"]
      options["selectedModel"].as_s.should eq("llama3.1-8B")
      options["systemPrompt"].as_s.should contain("the whole position")
      options["topK"].as_i.should eq(8)

      # A follow-up keeps the exchange and stays out of the system message.
      coach.ask("and now?")
      second = Chessclub.wait_for_reply(coach)
      second.role.should eq("assistant")
      body2, _auth2 = asked.receive
      turns2 = JSON.parse(body2)["messages"].as_a
      turns2.map(&.["role"].as_s).should eq(["user", "assistant", "user"])
      turns2.last["content"].as_s.should eq("and now?")

      server.close
    end

    it "paces its requests to chatjimmy and waits out a refusal" do
      spacing = Coach.jimmy_spacing
      backoff = Coach.jimmy_backoff
      begin
        # The schedule: the first wait, then double, never past the cap;
        # the server's own word outranks it when it is longer.
        Coach.jimmy_backoff = 30.seconds
        Coach.jimmy_pause(1).should eq(30.seconds)
        Coach.jimmy_pause(2).should eq(1.minute)
        Coach.jimmy_pause(6).should eq(Coach::JIMMY_BACKOFF_MAX)
        Coach.jimmy_pause(1, 2.minutes).should eq(2.minutes)
        Coach.jimmy_pause(1, 1.second).should eq(30.seconds)

        # Every coach in the app shares one queue: whatever it holds from
        # earlier examples, the moment a request gets is free, the next
        # one is a spacing behind it, and an instant well past the queue
        # is free again.
        Coach.jimmy_spacing = 4.seconds
        Coach.jimmy_next = nil
        now = Time.instant
        first = Coach.jimmy_turn(now)
        first.should be >= Time::Span.zero
        Coach.jimmy_turn(now + first).should eq(4.seconds)
        Coach.jimmy_turn(now + first + 12.seconds).should be < 1.millisecond

        # A server that refuses once and then answers: the reply arrives,
        # the refusal costing a wait rather than the conversation.
        # Which request this is, counted on the server's own thread.
        seen = [] of Int32
        server = HTTP::Server.new do |context|
          context.request.body.try(&.gets_to_end)
          seen << seen.size + 1
          count = seen.last
          if count == 1
            context.response.headers["Retry-After"] = "1"
            context.response.status_code = 429
            context.response.print("{\"error\":\"slow down\"}")
          else
            context.response.print("second time lucky")
          end
        end
        address = server.bind_tcp(0)
        spawn { server.listen }

        # Short spacing and wait, with the queue as the lines above left
        # it forgotten: a fresh app starts with nothing reserved.
        Coach.jimmy_next = nil
        Coach.jimmy_spacing = 10.milliseconds
        Coach.jimmy_backoff = 10.milliseconds
        coach = Coach.new(Coach::Config.new("http://127.0.0.1:#{address.port}/api/chat", "llama3.1-8B", nil, provider: "jimmy")) { "now" }
        coach.seed("a question", "the position")
        Chessclub.wait_for_reply(coach).content.should eq("second time lucky")
        seen.should eq([1, 2])
      ensure
        Coach.jimmy_spacing = spacing
        Coach.jimmy_backoff = backoff
        server.try(&.close)
      end
    end

    it "reports a failing endpoint as an error message" do
      server, _asked = Chessclub.fake_endpoint(status: 500) do
        {"error" => {"message" => "overloaded"}}.to_json
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      coach = Coach.new(Coach::Config.new("http://127.0.0.1:#{address.port}/v1", "test-model", nil)) { "" }
      coach.ask("hello?")

      reply = Chessclub.wait_for_reply(coach)
      reply.role.should eq("error")
      reply.content.should contain("500")

      # The failed exchange is not sent back to the endpoint later.
      server.close
    end

    it "retries the comments when the endpoint fails, then answers" do
      # Two rate-limit answers before the real one, like a busy plan.
      hits = Atomic.new(0)
      server = HTTP::Server.new do |context|
        context.request.body.try(&.gets_to_end)
        context.response.content_type = "application/json"
        if hits.add(1) < 2
          context.response.status_code = 429
          context.response.print({"error" => {"message" => "usage limit"}}.to_json)
        else
          context.response.print({"choices" => [{"message" => {"role" => "assistant", "content" => "1| patient play\n"}}]}.to_json)
        end
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      coach = Coach.new(Coach::Config.new("http://127.0.0.1:#{address.port}/v1", "test-model", nil)) { "now" }
      coach.request_comments("the whole game", ["e4"], retry_wait: 5.milliseconds)

      comments = nil
      2000.times do
        comments = coach.poll_comments
        break if comments

        sleep 5.milliseconds
      end
      raise "the comments never arrived" unless comments

      comments[1]?.should eq("patient play")
      hits.get.should eq(3)

      server.close
    end
  end

  describe CoachContext do
    it "describes the move on the board and what the engine made of it" do
      game = Game.load(SCHOLARS_MATE)
      game.headers["White"] = "Adolf Anderssen"
      game.headers["Black"] = "Lionel Kieseritzky"
      game.headers["Result"] = "1-0"
      game.goto(7)
      move = game.move_at(7).should_not be_nil
      # The ratings are for white, as the analyst keeps them.
      judgement = Judgement.new(7, move, Score.new(10), Score.mate(0).flipped, 19.9, nil, "g6", Label::Blunder)

      verdicts = {} of Int32 => Verdict
      text = CoachContext.of(game, verdicts, {7 => judgement}, 7)
      text.should contain("Adolf Anderssen vs Lionel Kieseritzky")
      # With no player named, the moves keep their colours.
      text.should contain("1. e4(W) e5(B) 2. Qh5(W) Nc6(B)")
      text.should contain("move 7, Qxf7#")
      text.should contain("blunder, giving up 19.9 pawns")
      text.should contain("Evaluation before the move: +0.10, after: M0")
      text.should_not contain("Your earlier")

      remembered = CoachContext.of(game, {} of Int32 => Verdict, {7 => judgement}, 7, {7 => "this loses the queen"})
      remembered.should contain("Your earlier one-line comment on this move: \"this loses the queen\"")
      text.should contain("The engine would have played instead: g6")
      text.should contain("FEN after the move:")
      # Facts that need no chess reasoning: what the move took, what it did.
      text.should contain("It takes a pawn.")
      text.should contain("It is checkmate.")
    end

    it "tells the coach who the player is and on which side" do
      game = Game.load(SCHOLARS_MATE)
      game.headers["White"] = "erik"

      text = CoachContext.of(game, {} of Int32 => Verdict, {} of Int32 => Judgement, 0, user: "erik")
      text.should contain("The player being coached is erik, playing White")
      text.should contain("Evaluations are from white's point of view")

      game.headers["White"] = "someone"
      game.headers["Black"] = "erik"
      black = CoachContext.of(game, {} of Int32 => Verdict, {} of Int32 => Judgement, 0, user: "Erik")
      black.should contain("playing Black")

      spectator = CoachContext.of(game, {} of Int32 => Verdict, {} of Int32 => Judgement, 0, user: "zoe")
      spectator.should contain("reviewing this game as a spectator")
      # Every move of the list carries the colour that played it, so a
      # move number cannot be read as the coached player's own.
      marked = CoachContext.of(game, {} of Int32 => Verdict, {} of Int32 => Judgement, 0, user: "Erik")
      list = marked.lines.find(&.starts_with?("The game so far")) || raise "no list"
      # The player is Black here, so their moves are the second of
      # each pair: marked "you", and the other side "opponent".
      list.should contain("e4(opponent)")
      list.should contain("e5(you)")
      # And the per-move comments are told who they are about.
      comments = CoachContext.comments(game, {} of Int32 => Judgement, {} of Int32 => Verdict, "Erik")
      comments.should contain("playing Black")
    end

    it "summarizes a whole game, move by move" do
      game = Game.load(SCHOLARS_MATE)
      move = game.move_at(6).should_not be_nil
      judgement = Judgement.new(6, move, Score.new(10), Score.new(-1490), 15.0, nil, "g6", Label::Blunder)

      text = CoachContext.summary(game, {6 => judgement})
      text.should contain("White vs Black")
      # Only the judged move carries a mark and a rating.
      text.should contain("1. e4 e5")
      text.should contain("3. Bc4 Nf6 ?? (-14.90)")
      text.should contain("4. Qxf7#")
    end

    it "summarizes a game the engine did not judge" do
      game = Game.load(SCHOLARS_MATE)

      text = CoachContext.summary(game, {} of Int32 => Judgement)
      text.should contain("did not judge")
      text.should contain("4. Qxf7#")
    end

    it "lists the engine's top moves, so the coach can only suggest those" do
      game = Game.load(SCHOLARS_MATE)
      game.goto(6)
      lines = [
        Line.new("g7g6", ["g7g6", "d2d4", "b7b5"], Score.new(10), 12),
        Line.new("g8f6", ["g8f6"], Score.new(-1490), 12),
      ]
      verdicts = {5 => Verdict.new(5, Score.new(10), nil, nil, lines)}

      # The scores are shown as the mover sees them: Black here. The line
      # carries how the engine expects the play to continue.
      text = CoachContext.of(game, verdicts, {} of Int32 => Judgement, 6)
      text.should contain("The engine's top moves here")
      text.should contain("g6 (-0.10, then d4, b5)")
      text.should contain("Nf6 (+14.90)")
    end

    it "hands the comments request the deterministic facts, ply by ply" do
      game = Game.load(SCHOLARS_MATE)

      text = CoachContext.comments(game, {} of Int32 => Judgement, {} of Int32 => Verdict)
      text.should contain("1| e4 (W)")
      text.should contain("2| e5 (B)")
      text.should contain("7| Qxf7# (W, takes a pawn), checkmate")
      text.should contain("Evaluations are from white's point of view")
    end

    it "carries the what-if note into the context" do
      game = Game.load(SCHOLARS_MATE)

      text = CoachContext.of(game, {} of Int32 => Verdict, {} of Int32 => Judgement, 0,
        what_if: "The player is exploring a what-if: from move 3 they played instead: h4.")
      text.should contain("exploring a what-if")
      # The position block still follows, so the coach knows both worlds.
      text.should contain("the starting position")
    end

    it "names the engine's top moves of an arbitrary position" do
      position = Position.new
      lines = [Line.new("e2e4", ["e2e4", "e7e5"], Score.new(30), 12)]

      text = CoachContext.moves_line(position, lines)
      text.should contain("e4 (+0.30, then e5)")
      text.should contain("suggest only these")
    end

    it "tells the coach how the game ended" do
      game = Game.load(SCHOLARS_MATE)
      game.headers["Termination"] = "ralsina won on time"

      text = CoachContext.of(game, {} of Int32 => Verdict, {} of Int32 => Judgement, 0)
      text.should contain("How it ended: ralsina won on time")
    end

    it "describes the starting position" do
      game = Game.load(SCHOLARS_MATE)

      text = CoachContext.of(game, {} of Int32 => Verdict, {} of Int32 => Judgement, 0)
      text.should contain("the starting position")
      text.should_not contain("move 0")
    end
  end
end

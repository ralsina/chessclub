require "spec"
require "http/server"
require "../src/chessclub"

module Chessclub
  class PracticeScreen
    def test_balloon_text : String?
      entry = note_balloon_entry
      entry ? entry[0] : nil
    end

    def test_note_for(fen : String) : String?
      @move_notes[fen]?
    end

    def test_wanted_fen : String?
      @wanted_note_fen
    end

    def test_note_dispatched?(fen : String) : Bool
      @note_requested.includes?(fen)
    end

    def test_chat_message_count : Int32
      coach = @coach
      coach ? coach.messages.size : 0
    end
  end

  # Small local OpenAI-compatible fake server with controllable delays.
  module NoteServer
    def self.json_reply(content : String) : String
      {choices: [{message: {role: "assistant", content: content}, finish_reason: "stop"}]}.to_json
    end

    def self.start(&handler : HTTP::Server::Context ->) : {HTTP::Server, String}
      server = HTTP::Server.new do |context|
        context.response.content_type = "application/json"
        handler.call(context)
      end
      address = server.bind_tcp("127.0.0.1", 0)
      spawn { server.listen }
      {server, "http://127.0.0.1:#{address.port}/v1"}
    end

    def self.config_for(base_url : String) : Coach::Config
      Coach::Config.new(base_url: base_url, model: "fake-coach", api_key: nil, provider: "openai")
    end
  end

  describe "Coach stateless note channel" do
    it "keeps notes off chat messages and history, and runs alongside chat without blocking it" do
      bodies = [] of String
      lock = Mutex.new
      server, base_url = NoteServer.start do |context|
        body = context.request.body.try(&.gets_to_end) || ""
        is_note = body.includes?("watching a player practise")
        lock.synchronize { bodies << body }
        if is_note
          # Notes answer slowly: chat should finish before this does.
          sleep 0.25.seconds
          context.response.print(NoteServer.json_reply("SLOW-NOTE-TEXT"))
        else
          context.response.print(NoteServer.json_reply("CHAT-REPLY-TEXT"))
        end
      end

      begin
        coach = Coach.new(NoteServer.config_for(base_url)) { "context" }
        coach.request_note("pos-A", "note question", "context for A").should be_true
        coach.note_busy?.should be_true
        # A second note while one is running is refused, not queued on top.
        coach.request_note("pos-B", "another note", "ctx B").should be_false
        # Note work never sets the chat's thinking flag.
        coach.thinking?.should be_false

        # User chat asked while slow note is still running goes straight out.
        coach.ask("Why was that bad?")
        chat_reply : Coach::ChatMessage? = nil
        200.times do
          chat_reply = coach.poll
          break if chat_reply

          sleep 5.milliseconds
        end
        chat_reply.should_not be_nil
        chat_reply.try(&.content).should eq("CHAT-REPLY-TEXT")
        # Chat finished while the note request was still in flight.
        coach.note_busy?.should be_true

        notes = [] of {String, String?}
        200.times do
          notes.concat(coach.poll_notes)
          break unless notes.empty?

          sleep 5.milliseconds
        end
        notes.size.should eq(1)
        notes.first[0].should eq("pos-A")
        notes.first[1].should eq("SLOW-NOTE-TEXT")
        coach.note_busy?.should be_false

        # Notes never appear in the chat log or its conversation history:
        # a following user question has only the single user Q&A turn.
        coach.ask("Follow-up question")
        200.times do
          break if coach.poll
          sleep 5.milliseconds
        end
        note_bodies = lock.synchronize { bodies.select(&.includes?("watching a player practise")) }
        note_bodies.size.should eq(1)
        note_body = note_bodies.first
        note_msgs = JSON.parse(note_body)["messages"].as_a
        note_msgs.size.should eq(2)
        note_msgs[1]["content"].as_s.should eq("note question")

        chat_bodies = lock.synchronize { bodies.reject(&.includes?("watching a player practise")) }
        last_chat_msgs = JSON.parse(chat_bodies.last)["messages"].as_a
        last_chat_msgs.none? { |msg| msg["content"].as_s.includes?("note question") }.should be_true
        last_chat_msgs.none? { |msg| msg["content"].as_s.includes?("SLOW-NOTE-TEXT") }.should be_true
        coach.messages.none?(&.content.includes?("SLOW-NOTE-TEXT")).should be_true
      ensure
        server.close
      end
    end
  end

  describe "CoachPanel question queue" do
    it "queues a question typed while busy and flushes it once chat is idle" do
      received = [] of String
      lock = Mutex.new
      server, base_url = NoteServer.start do |context|
        body = context.request.body.try(&.gets_to_end) || ""
        lock.synchronize { received << body }
        sleep 0.1.seconds
        context.response.print(NoteServer.json_reply("ok-answer"))
      end

      begin
        coach = Coach.new(NoteServer.config_for(base_url)) { "context" }
        panel = CoachPanel.new(coach)

        panel.submit_question("   ").should eq(:empty)
        panel.submit_question("first question").should eq(:asked)
        coach.thinking?.should be_true
        panel.submit_question("  second question  ").should eq(:queued)
        panel.pending_question.should eq("second question")

        300.times do
          coach.poll
          panel.flush_pending_question
          break if panel.pending_question.nil? && !coach.thinking?

          sleep 5.milliseconds
        end

        panel.pending_question.should be_nil
        coach.thinking?.should be_false
        # Both questions were sent to the endpoint (second carried first in history or as user turn).
        all_bodies = lock.synchronize { received.join("\n") }
        all_bodies.should contain("first question")
        all_bodies.should contain("second question")

        CoachPanel.new(nil).submit_question("hi").should eq(:no_coach)
      ensure
        server.close
      end
    end
  end

  module PracticeNoteFixtures
    def self.scenario : PlayThrough::Scenario
      game = Game.load("1. e4 e5 2. Nf3 Nc6")
      game.goto(game.size)
      fen = game.position.fen
      after_game = Game.load("1. e4 e5 2. Nf3 Nc6 3. Na3")
      after_game.goto(after_game.size)
      PlayThrough::Scenario.new(fen, Side::White, 1400, PlayThrough::Goal::Outplay, 0.4,
        "Na3", "blunder", true, "ralsina", "Bot")
    end

    def self.pump(sut : PracticeScreen, rounds : Int32 = 1500) : Nil
      rounds.times do
        sut.take_engine_turn
        sut.poll_scenario_coach
        break unless sut.waiting? || sut.scenario_scoring?

        sleep 2.milliseconds
      end
    end

    def self.click_uci(sut : PracticeScreen, uci : String) : Nil
      move = sut.game.position.from_uci(uci) || raise "not legal: #{uci}"
      sut.click(move.from)
      sut.click(move.to)
    end
  end

  describe "PracticeScreen coach notes in balloon (late-note regression)" do
    it "shows local feedback immediately and never swaps a late note from move 1 onto move 2's balloon" do
      Lang.code = "en"
      ENV["CHESSCLUB_STOCKFISH"] = "python3 #{File.join(File.dirname(__FILE__), "fake_engine.py")}"

      first_started = Channel(Nil).new(1)
      first_release = Channel(Nil).new(1)
      note_index = 0
      index_lock = Mutex.new

      server, base_url = NoteServer.start do |context|
        body = context.request.body.try(&.gets_to_end) || ""
        if body.includes?("watching a player practise")
          sys = JSON.parse(body)["messages"].as_a.first["content"].as_s
          san = sys.match(/You just played \S+ (\S+) \(you\)/).try(&.[1]) || "?"
          my_index = index_lock.synchronize do
            note_index += 1
            note_index
          end
          if my_index == 1
            first_started.send(nil)
            select
            when first_release.receive
            when timeout(3.seconds)
            end
          end
          context.response.print(NoteServer.json_reply("COACH-NOTE-#{san}"))
        else
          context.response.print(NoteServer.json_reply("QA-REPLY"))
        end
      end

      begin
        config = NoteServer.config_for(base_url)
        sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "stockfish", "ralsina", config,
          seed: 7, scenario: PracticeNoteFixtures.scenario)

        # Before any move: balloon shows the scenario goal immediately.
        balloon0 = sut.test_balloon_text || raise "balloon should have start text"
        balloon0.should contain("Outplay")

        # Human move 1 (d4).
        PracticeNoteFixtures.click_uci(sut, "d2d4")
        fen_after_move1 = sut.game.position.fen
        # Pump engine until bot replies and local eval is ready and note 1 dispatched.
        deadline1 = Time.instant + 4.seconds
        while Time.instant < deadline1 && !sut.test_note_dispatched?(fen_after_move1)
          PracticeNoteFixtures.pump(sut, 5)
        end
        sut.test_note_dispatched?(fen_after_move1).should be_true

        # Wait until endpoint has note 1 blocked in flight.
        select
        when first_started.receive
        when timeout(3.seconds)
          raise "first note never started"
        end

        # While note 1 is still pending, bot finishes (already done), human plays move 2 now.
        PracticeNoteFixtures.pump(sut)
        move2 = sut.game.position.legal_moves.first || raise "no legal move 2"
        sut.click(move2.from)
        sut.click(move2.to)
        san2 = sut.game.moves.last
        fen_after_move2 = sut.game.position.fen
        fen_after_move2.should_not eq(fen_after_move1)

        # Balloon at move 2 must show move 2's local feedback, not move 1's note (which is not even arrived yet).
        balloon_mid = sut.test_balloon_text || ""
        balloon_mid.should_not contain("COACH-NOTE-")

        # Let note 1 AND note 2 complete.
        first_release.send(nil)
        deadline2 = Time.instant + 6.seconds
        while Time.instant < deadline2
          PracticeNoteFixtures.pump(sut, 20)
          break if sut.test_note_for(fen_after_move1) && sut.test_note_for(fen_after_move2)
          sleep 3.milliseconds
        end

        # Note 1 arrived and was cached under move 1's FEN…
        note1 = sut.test_note_for(fen_after_move1)
        note1.should eq("COACH-NOTE-d4")
        # …while the balloon at the live end keeps showing YOUR move 2 note
        # even after the bot has replied on top of it — never move 1's note
        # and never a generic blank placeholder.
        sut.game.goto(sut.game.size)
        balloon_now = sut.test_balloon_text || ""
        balloon_now.should_not contain("COACH-NOTE-d4")
        expected_note2 = "COACH-NOTE-#{san2}"
        balloon_now.should eq(expected_note2)

        # Stepping back to move 1 brings up move 1's note.
        sut.game.goto(1)
        sut.game.position.fen.should eq(fen_after_move1)
        (sut.test_balloon_text || "").should eq("COACH-NOTE-d4")

        # None of these automatic notes went into chat history.
        sut.test_chat_message_count.should eq(0)
        sut.close
      ensure
        server.close
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "shows deterministic scenario summary immediately at finish, then appends coach debrief" do
      Lang.code = "en"
      ENV["CHESSCLUB_STOCKFISH"] = "python3 #{File.join(File.dirname(__FILE__), "fake_engine.py")}"

      server, base_url = NoteServer.start do |context|
        body = context.request.body.try(&.gets_to_end) || ""
        if body.includes?("Play-through scenario.") || body.includes?("Play-through scenario.")
          context.response.print(NoteServer.json_reply("DEBRIEF-FROM-COACH"))
        else
          context.response.print(NoteServer.json_reply("MOVE-NOTE"))
        end
      end

      begin
        config = NoteServer.config_for(base_url)
        sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "stockfish", "ralsina", config,
          seed: 7, scenario: PracticeNoteFixtures.scenario)

        PracticeNoteFixtures.click_uci(sut, "d2d4")
        PracticeNoteFixtures.pump(sut)
        sut.finish_scenario

        # Right after finishing — before pumping any LLM — the balloon already has numbers.
        immediate = sut.test_balloon_text || raise "summary should show immediately"
        immediate.should contain("Outcome:")

        # Pump until debrief arrives (or time out cleanly to fail with message).
        deadline = Time.instant + 5.seconds
        while Time.instant < deadline
          PracticeNoteFixtures.pump(sut, 10)
          text_now = sut.test_balloon_text || ""
          break if text_now.includes?("DEBRIEF-FROM-COACH")
          sleep 5.milliseconds
        end

        final_balloon = sut.test_balloon_text || ""
        final_balloon.should contain("Outcome:")
        final_balloon.should contain("DEBRIEF-FROM-COACH")
        # Local summary still present and chat log still untouched by auto work.
        sut.test_chat_message_count.should eq(0)
        sut.close
      ensure
        server.close
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end
  end

  describe "PlayThrough pure note helpers" do
    it "converts PV moves to SAN and builds compact grounded context without UCI strings" do
      PlayThrough.pv_san(Position::START, ["e2e4", "e7e5", "g1f3"]).should eq(["e4", "e5", "Nf3"])
      game = Game.load("1. e4 e5")
      game.goto(2)
      before_fen = game.position.fen
      move = game.position.from_uci("g1f3") || raise "Nf3 illegal"
      before_eval = Evaluation.new(Score.new(30), [Line.new("g1f3", ["g1f3", "b8c6", "f1b5"], Score.new(35), 10)])
      game.play(move)
      input = PlayThrough::MoveNoteInput.new(game.position.fen, before_fen, "2.", "Nf3", Side::White)
      evals = {before_fen => before_eval, input.fen => Evaluation.new(Score.new(32), [] of Line)}

      Lang.code = "en"
      ctx = PlayThrough.note_context(input, evals, nil)
      ctx.should contain("2. Nf3 (you)")
      ctx.should contain("option 1: Nf3 Nc6 Bb5")
      ctx.should_not contain("g1f3")
      ctx.bytesize.should be < 4000

      summary = PlayThrough::OutcomeSummary.new("Nf3", 0.05, true, "1-0", :win, 3.0, true)
      scenario = PracticeNoteFixtures.scenario
      dctx = PlayThrough.debrief_context(scenario, summary)
      dctx.should contain("Redeemed: yes")
      dctx.should contain("Na3")
    end

    it "gates note dispatch on evaluation arrival or the short wait deadline" do
      fen = Position::START
      evals = {} of String => Evaluation
      start = Time.instant
      PlayThrough.note_ready?(evals, fen, start, start + 0.2.seconds).should be_false
      PlayThrough.note_ready?(evals, fen, start, start + PlayThrough::NOTE_EVAL_WAIT + 0.01.seconds).should be_true
      evals[fen] = Evaluation.new(Score.new(0), [] of Line)
      PlayThrough.note_ready?(evals, fen, start, start).should be_true
    end
  end
end

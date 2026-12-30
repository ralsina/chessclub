require "spec"
require "../src/chessclub"

module Chessclub
  module FactCheckFixtures
    PGN = %([White "ChessDXB0611"]\n[Black "ralsina"]\n\n1. e4 e5 2. Nc3 Nc6 3. Nf3 Nf6 4. Bb5 Bc5 5. Na4 Qe7 6. Bxc6 bxc6 7. b3 Nxe4 1-0)

    def self.game : Game
      Game.load(PGN)
    end
  end

  describe "CoachContext comment capture facts" do
    it "rejects comments that invent a capture on a quiet move" do
      quiet = FactCheckFixtures.game.move_at(9) || raise "move 9" # Na4
      quiet.captured.should be_nil
      CoachContext.comment_capture_consistent?("your opponent takes a pawn.", quiet).should be_false
      CoachContext.comment_capture_consistent?("your opponent takes the knight.", quiet).should be_false
      CoachContext.comment_capture_consistent?("your opponent develops a knight toward the centre.", quiet).should be_true
      CoachContext.comment_capture_consistent?("your opponent moves Na4 and eyes c5 and b6.", quiet).should be_true
    end

    it "allows alternatives or hedged capture talk on quiet moves without false positives" do
      quiet = FactCheckFixtures.game.move_at(9) || raise "move 9"
      CoachContext.comment_capture_consistent?("Your opponent missed Bxc6, better was taking the knight on c6.", quiet).should be_true
      CoachContext.comment_capture_consistent?("The engine preferred taking a pawn on c6 here.", quiet).should be_true
      CoachContext.comment_capture_consistent?("This threatens to take a pawn next move.", quiet).should be_true
      CoachContext.comment_capture_consistent?("Na4 does not take a pawn.", quiet).should be_true
    end

    it "rejects comments naming the wrong captured piece" do
      knight_capture = FactCheckFixtures.game.move_at(11) || raise "move 11" # Bxc6
      bishop_capture = FactCheckFixtures.game.move_at(12) || raise "move 12" # bxc6
      knight_capture.captured.should eq(Kind::Knight)
      bishop_capture.captured.should eq(Kind::Bishop)

      CoachContext.comment_capture_consistent?("you're taking their bishop.", knight_capture).should be_false
      CoachContext.comment_capture_consistent?("your opponent takes the knight on c6.", knight_capture).should be_true
      CoachContext.comment_capture_consistent?("you take a pawn, which can help you.", bishop_capture).should be_false
      CoachContext.comment_capture_consistent?("you take their bishop, opening the c-file.", bishop_capture).should be_true
      CoachContext.comment_capture_consistent?("anything", nil).should be_true
    end

    it "states no capture explicitly and labels engine alternatives as not played" do
      game = FactCheckFixtures.game
      text = CoachContext.comments(game, {} of Int32 => Judgement, {} of Int32 => Verdict, "ralsina")
      text.should contain("9| Na4 (opponent), no capture")
      text.should contain("7| Bb5 (opponent), no capture")
      capture_lines = text.lines.select(&.includes?("takes a"))
      capture_lines.each(&.should_not(contain("no capture")))
    end

    it "selects only the requested ply lines while keeping context framing lines" do
      game = FactCheckFixtures.game
      context = CoachContext.comments(game, {} of Int32 => Judgement, {} of Int32 => Verdict, "ralsina")
      selected = CoachContext.select_comment_lines(context, [9, 10].to_set)
      numbered = selected.lines.select { |line| line =~ /^\d+\|/ }
      numbered.size.should eq(2)
      numbered[0].should start_with("9| ")
      numbered[1].should start_with("10| ")
      selected.should contain("Evaluations are from white's point of view.")
      selected.lines.reject { |line| line =~ /^\d+\|/ }.should eq(context.lines.reject { |line| line =~ /^\d+\|/ })
    end
  end

  describe "Coach#request_comments fact validation and chunking" do
    it "rejects an invented-capture line and retries only missing plies when game is given" do
      game = Game.load("1. e4 e5 1-0")
      bodies = [] of String
      server = HTTP::Server.new do |context|
        bodies << (context.request.body.try(&.gets_to_end) || "")
        context.response.content_type = "application/json"
        content = if bodies.size == 1
                    "1| e4 — you take a pawn.\n2| e5 — you answer in the centre.\n"
                  else
                    "1| e4 — you open with the king's pawn.\n"
                  end
        context.response.print({"choices" => [{"finish_reason" => "stop", "message" => {"content" => content}}]}.to_json)
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      coach = Coach.new(Coach::Config.new("http://127.0.0.1:#{address.port}/v1", "test-model", nil)) { "now" }
      coach.request_comments("ctx\n1| e4\n2| e5\n", game.moves, retry_wait: 2.milliseconds, game: game)
      comments = Chessclub.wait_for_comments(coach)

      comments[1]?.should eq("you open with the king's pawn.")
      comments[2]?.should eq("you answer in the centre.")
      comments[1]?.to_s.should_not contain("take a pawn")
      bodies.size.should eq(2)
      server.close
    end

    it "splits long games into small ply chunks and merges complete coverage" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. c3 Nf6 5. d4 exd4 6. cxd4 Bb4+ 7. Nc3 d5 8. exd5 Nxd5 9. Bd2 O-O 10. O-O Bxc3 11. bxc3 1-0")
      game.moves.size.should be > 20
      seen_input_counts = [] of Int32
      server = HTTP::Server.new do |context|
        body = context.request.body.try(&.gets_to_end) || ""
        parsed = JSON.parse(body)
        system_text = parsed["messages"].as_a[0]["content"].as_s
        lines = system_text.lines.select { |line| line =~ /^\d+\|/ }
        seen_input_counts << lines.size
        reply_lines = lines.map do |line|
          num = line[/^\d+/]
          "#{num}| #{game.moves[num.to_i - 1]} — solid move here."
        end
        context.response.content_type = "application/json"
        context.response.print({"choices" => [{"finish_reason" => "stop", "message" => {"content" => reply_lines.join("\n")}}]}.to_json)
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      coach = Coach.new(Coach::Config.new("http://127.0.0.1:#{address.port}/v1", "test-model", nil)) { "now" }
      context = CoachContext.comments(game, {} of Int32 => Judgement, {} of Int32 => Verdict, "ralsina")
      coach.request_comments(context, game.moves, retry_wait: 2.milliseconds, game: game)

      snapshots = [] of Hash(Int32, String)
      deadline = Time.instant + 10.seconds
      while Time.instant < deadline
        if snap = coach.poll_comments
          snapshots << snap
          break if Coach.full_coverage?(snap, game.moves)
        else
          sleep 2.milliseconds
        end
      end
      200.times do
        snap = coach.poll_comments
        break unless snap
        snapshots << snap
      end

      merged = {} of Int32 => String
      snapshots.each { |item| merged.merge!(item) }
      Coach.full_coverage?(merged, game.moves).should be_true
      expected_chunks = (game.moves.size + Coach::COMMENT_CHUNK_PLIES - 1) // Coach::COMMENT_CHUNK_PLIES
      seen_input_counts.size.should eq(expected_chunks)
      seen_input_counts.max.should be <= Coach::COMMENT_CHUNK_PLIES
      server.close
    end
  end
end

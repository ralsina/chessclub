require "spec"
require "../src/engine"

module Chessclub
  # The command the specs run in place of Stockfish.
  def self.fake_engine : String
    python = Process.find_executable("python3") || raise "python3 is needed for the stand-in engine"
    "#{python} #{File.join(__DIR__, "fake_engine.py")}"
  end

  SCHOLARS_MATE = "1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0"

  describe Score do
    it "reads in pawns, from white's point of view" do
      Score.new(125).pawns.should eq(1.25)
      Score.new(-40).pawns.should eq(-0.4)
      Score.new(30).for(Side::White).pawns.should eq(0.3)
      Score.new(30).for(Side::Black).pawns.should eq(-0.3)
    end

    it "counts a mate as being far ahead, nearer being more" do
      Score.mate(3).pawns.should be > Score.mate(8).pawns
      Score.mate(3).pawns.should be > 15.0
      Score.mate(-3).pawns.should eq(-Score.mate(3).pawns)
      Score.mate(0).pawns.should eq(-20.0)
      # Black to move and mated in 3 is good for white.
      Score.mate(-3).for(Side::Black).pawns.should eq(Score.mate(3).pawns)
      Score.mate(0).for(Side::Black).pawns.should eq(20.0)
    end

    it "is shown as a number or a mate" do
      Score.new(125).to_s.should eq("+1.25")
      Score.new(-40).to_s.should eq("-0.40")
      Score.new(0).to_s.should eq("+0.00")
      Score.mate(5).to_s.should eq("M5")
      Score.mate(-3).to_s.should eq("M-3")
    end

    it "reads as expected points, 1 winning, 0.5 even, 0 lost" do
      Score.new(0).expected.should eq(0.5)
      Score.new(400).expected.should be > 0.85
      Score.new(-400).expected.should be < 0.15
      Score.mate(3).expected.should eq(1.0)
      Score.mate(-3).expected.should eq(0.0)
    end
  end

  describe Label do
    it "carries the chess.com-style marks" do
      Label::Brilliant.mark.should eq("!!")
      Label::Great.mark.should eq("!")
      Label::Best.mark.should eq("★")
      Label::Excellent.mark.should eq("!")
      Label::Good.mark.should eq("✓")
      Label::Miss.mark.should eq("✗")
      Label::Inaccuracy.mark.should eq("?!")
      Label::Mistake.mark.should eq("?")
      Label::Blunder.mark.should eq("??")
      Label::Blunder.label_name.should eq("blunder")
    end
  end

  describe Review do
    it "grades by expected points lost, chess.com's buckets" do
      Review.classify(0.0, true, false, false, 0.5, 0.5).should eq(Label::Best)
      Review.classify(0.01, false, false, false, 0.5, 0.49).should eq(Label::Excellent)
      Review.classify(0.04, false, false, false, 0.55, 0.51).should eq(Label::Good)
      Review.classify(0.08, false, false, false, 0.60, 0.52).should eq(Label::Inaccuracy)
      Review.classify(0.16, false, false, false, 0.50, 0.34).should eq(Label::Mistake)
      Review.classify(0.40, false, false, false, 0.60, 0.20).should eq(Label::Blunder)
    end
    it "honors the special grades" do
      Review.classify(0.0, true, true, false, 0.50, 0.50).should eq(Label::Great)      # the only good move
      Review.classify(0.0, true, true, true, 0.50, 0.50).should eq(Label::Brilliant)   # ...and a sacrifice
      Review.classify(0.0, false, true, false, 0.50, 0.50).should eq(Label::Great)     # near-best and still the only move
      Review.classify(0.0, true, false, true, 0.90, 0.60).should eq(Label::Best)       # a sacrifice while already winning is no brilliant
      Review.classify(0.12, false, false, false, 0.80, 0.68).should eq(Label::Miss)    # winning, then slipping
      Review.classify(0.12, false, false, false, 0.50, 0.38).should eq(Label::Mistake) # the same slip from even
    end

    it "calls a move great when it turns the game around" do
      Review.classify(0.0, true, false, false, 0.48, 0.70).should eq(Label::Great) # even into winning
      Review.classify(0.0, true, false, false, 0.30, 0.52).should eq(Label::Great) # worse into even
    end

    it "says when the best move was the only good one" do
      e4 = Line.new("e2e4", ["e2e4"], Score.new(30), 12)
      d4 = Line.new("d2d4", ["d2d4"], Score.new(10), 12)
      bad = Line.new("d2d4", ["d2d4"], Score.new(-150), 12)

      # d4 is nearly as good: e4 is not the only good move.
      Review.only_good_move?(Verdict.new(0, Score.new(30), nil, nil, [e4, d4]), Side::White).should be_false

      # With d4 clearly worse, e4 was the only good move.
      Review.only_good_move?(Verdict.new(0, Score.new(30), nil, nil, [e4, bad]), Side::White).should be_true

      # One line says nothing about alternatives.
      Review.only_good_move?(Verdict.new(0, Score.new(30), nil, nil, [e4]), Side::White).should be_false
    end

    it "spots a good piece sacrifice on the engine's own line" do
      position = Position.new("r6r/5ppp/6k1/8/8/8/5PPP/3Q2K1 w - - 0 1")
      move = position.from_uci("d1d8").should_not be_nil

      # The queen lands where a rook takes it back: a sacrifice.
      Review.sacrifice?(position, move, ["d1d8", "a8d8"]).should be_true
      # The rook retreats: no sacrifice, just a move.
      Review.sacrifice?(position, move, ["d1d8", "h8h7"]).should be_false
    end

    it "has white play the odd move numbers" do
      Review.mover_of(1).should eq(Side::White)
      Review.mover_of(2).should eq(Side::Black)
    end
  end

  describe "Review.mover_of" do
    it "knows who moves first when a game starts from a position" do
      black_first = Game.load(%([FEN "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"]\n[SetUp "1"]\n\n1... e5 2. Nf3))
      black_first.white_moves_first?.should be_false
      Review.mover_of(1, black_first.white_moves_first?).should eq(Side::Black)
      Review.mover_of(2, black_first.white_moves_first?).should eq(Side::White)

      Game.load("1. e4 e5").white_moves_first?.should be_true
      Review.mover_of(1).should eq(Side::White)
    end
  end

  describe Accuracy do
    it "reads win chances off a logistic, mates as certainties" do
      Accuracy.win_percent(Score.new(0), Side::White).should eq(50.0)
      Accuracy.win_percent(Score.new(300), Side::White).should be_close(75.1, 0.1)
      Accuracy.win_percent(Score.new(300), Side::Black).should be_close(24.9, 0.1)
      Accuracy.win_percent(Score.mate(3), Side::White).should eq(100.0)
      Accuracy.win_percent(Score.mate(-3), Side::White).should eq(0.0)
    end

    it "scores moves on Lichess's published per-move accuracy curve" do
      # A move that costs nothing scores exactly 100 — the formula's anchor.
      Accuracy.move(Score.new(0), Score.new(0), Side::White).should eq(100.0)
      # Lichess reference values:
      # - one pawn lost from equality (Win% 50.0 -> 40.9) is ~66;
      # - +2.0 to -3.0 (Win% 67.6 -> 24.9) is ~12.9;
      # - a small 0.2 pawn slip (Win% 50.0 -> 48.2) is ~92.
      Accuracy.move(Score.new(0), Score.new(-100), Side::White).should be_close(66.24, 0.01)
      Accuracy.move(Score.new(200), Score.new(-300), Side::White).should be_close(12.88, 0.01)
      Accuracy.move(Score.new(0), Score.new(-20), Side::White).should be_close(92.06, 0.01)
      # Delivering the announced mate is not punished. (A delivered mate
      # is white-centric positive: the side to move — Black — is mated.)
      Accuracy.move(Score.mate(2), Score.new(10_000, 0), Side::White).should eq(100.0)
      # Missing a mate in one (Win% ~100 -> 50) scores ~8.5.
      Accuracy.move(Score.mate(1), Score.new(0), Side::White).should be_close(8.53, 0.01)
      # An improving move cannot score over 100.
      Accuracy.move(Score.new(-300), Score.new(300), Side::White).should eq(100.0)
    end

    it "averages each side's moves once the whole game is judged" do
      game = Game.load("1. e4 e5 1-0")
      verdicts = {
        0 => Verdict.new(0, Score.new(0), nil, nil, [] of Line),
        1 => Verdict.new(1, Score.new(30), nil, nil, [] of Line),
        2 => Verdict.new(2, Score.new(500), nil, nil, [] of Line),
      }
      judgements = Review.of(game, verdicts)
      totals = Accuracy.game(judgements, game.size) || raise "every move was judged"

      totals.white.should eq(100.0) # e4 lost nothing
      black = totals.black || raise "black moved in this game"
      # 1...e5 followed by a position worth +5.0 for White: Black's Win%
      # falls from 47.24% to 13.69% (a 33.55-point drop scoring ~20.8).
      black.should be_close(20.78, 0.01)

      # Not all of the positions are judged yet: no score is claimed.
      Accuracy.game(judgements, 3).should be_nil
    end
  end

  describe Engine do
    it "rates a position for the side to move, as the engine does, and keeps white's view" do
      engine = Engine.new(fake_engine, multipv: 2)
      engine.evaluate(Position::START, 12)
      sleep 50.milliseconds

      evaluation = engine.poll.should_not be_nil
      lines = evaluation.lines
      lines.size.should eq(2)
      lines.first.move.should eq("e2e4")
      lines.first.pv.should eq(["e2e4", "e7e5", "d2d4"])
      lines.first.score.pawns.should eq(0.3)
      lines.first.depth.should eq(12)
      lines[1].move.should eq("d2d4")
      engine.close
    end

    it "is still thinking until it names its move" do
      engine = Engine.new(fake_engine)
      engine.poll.should be_nil
      engine.evaluate(Position::START, 12)

      # Whatever it has had time to print, a search ends with "bestmove".
      tries = 0
      while engine.poll.nil? && tries < 50
        sleep 10.milliseconds
        tries += 1
      end
      tries.should be < 50
      engine.close
    end

    it "gives nothing to play in a position with no move" do
      engine = Engine.new(fake_engine)
      engine.evaluate("r1bqkb1r/pppp1Qpp/2n2n2/4p3/2B1P3/8/PPPP1PPP/RNB1K1NR b kq - 0 4", 12)
      sleep 50.milliseconds

      evaluation = engine.poll.should_not be_nil
      evaluation.lines.should be_empty
      evaluation.score.mate_in.should eq(0)
      engine.close
    end

    it "rates a mate in moves" do
      engine = Engine.new(fake_engine)
      engine.evaluate("7k/8/5K2/8/8/8/8/6Q1 w - - 0 1", 12)
      sleep 50.milliseconds

      evaluation = engine.poll.should_not be_nil
      score = evaluation.score
      score.mate_in.should eq(2)
      score.pawns.should be > 15.0
      engine.close
    end

    it "names a missing engine" do
      expect_raises(Engine::Error, /cannot run/) { Engine.new("/nowhere/at/all") }
    end

    it "raises Engine::Error, never a pipe IO::Error, when the engine exits" do
      engine = Engine.new("sh -c 'sleep 0.1'", multipv: 1)
      sleep 200.milliseconds
      expect_raises(Engine::Error) do
        engine.evaluate("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", 8)
      end
      engine.close
    end
  end

  describe Analyst do
    it "rates every position of a game, one at a time" do
      game = Game.load(SCHOLARS_MATE)
      analyst = Analyst.new(game, Engine.new(fake_engine), 12)
      analyst.start
      analyst.running?.should be_true

      steps = 0
      while !analyst.finished? && steps < 500
        analyst.poll
        sleep 10.milliseconds
        steps += 1
      end
      steps.should be < 500

      analyst.finished?.should be_true
      analyst.total.should eq(7)
      analyst.verdicts.keys.sort!.should eq([0, 1, 2, 3, 4, 5, 6, 7])
      analyst.verdicts[0].best_san.should eq("e4")
      analyst.verdicts[5].best_san.should eq("g6")
      analyst.verdicts[7].score.mate_in.should eq(0)
    end

    it "judges each move from the ratings around it" do
      game = Game.load(SCHOLARS_MATE)
      analyst = Analyst.new(game, Engine.new(fake_engine), 12)
      analyst.start
      until analyst.finished?
        analyst.poll
      end

      review = Review.of(game, analyst.verdicts)

      review.keys.sort!.should eq([1, 2, 3, 4, 5, 6, 7])
      review[1].label.should eq(Label::Best)    # e4, the engine's top move
      review[2].label.should eq(Label::Best)    # e5
      review[3].label.should eq(Label::Good)    # Qh5 gives up a little expected points
      review[4].label.should eq(Label::Best)    # Nc6
      review[5].label.should eq(Label::Best)    # Bc4
      review[6].label.should eq(Label::Blunder) # Nf6?? lets the queen take f7
      review[6].loss.should be > 10.0
      review[6].better?.should_not be_nil
      review[6].best_san.should eq("g6")
      review[7].label.should eq(Label::Best) # Qxf7# mates: as good as the engine's top move
      review[7].after.mate_in.should eq(0)
      review[7].better?.should be_nil
    end

    it "judges only the moves whose positions are both rated" do
      game = Game.load(SCHOLARS_MATE)
      verdicts = {0 => Verdict.new(0, Score.new(30), nil, nil, [] of Line)}

      Review.of(game, verdicts).should be_empty
    end
  end
end

module Chessclub
  # Appends a pipe chunk like the pump does, so #poll runs read_lines.
  class Engine
    def feed_chunk_for_test(chunk : String) : Nil
      @lock.synchronize { @pending += chunk }
    end
  end

  # Stand-in engine whose failures are scripted from the spec.
  class ScriptedFailEngine < EngineBase
    property? fail_on_eval = false
    property? fail_on_poll = false
    getter? closed = false

    def evaluate(fen : String, depth : Int32) : Nil
      raise Engine::Error.new("eval pipe broke") if @fail_on_eval
    end

    def poll : Evaluation?
      raise Engine::Error.new("engine died mid-run") if @fail_on_poll
      nil
    end

    def close : Nil
      @closed = true
    end

    def name : String
      "failstub"
    end

    def max_depth : Int32
      10
    end

    def fingerprint : String
      "failstub-v1"
    end
  end

  module EngineBugfixFixtures
    def self.stub_cmd : String
      python = Process.find_executable("python3") || Process.find_executable("python") || "python3"
      "#{python} #{File.join(__DIR__, "fake_engine.py")}"
    end
  end

  describe "engine bugfix regressions" do
    it "keeps only live engines in the process exit registry (#33)" do
      baseline = Engine.live_count
      engines = Array(Engine).new(3)
      begin
        3.times { engines << Engine.new(EngineBugfixFixtures.stub_cmd, multipv: 1) }
        Engine.live_count.should eq(baseline + 3)
      ensure
        engines.each(&.close)
      end
      Engine.live_count.should eq(baseline)
      # Closing twice is a no-op and does not corrupt the registry.
      engines.first.close
      Engine.live_count.should eq(baseline)
    end

    it "holds partial pipe lines and drains lines after bestmove (#35)" do
      engine = Engine.new(EngineBugfixFixtures.stub_cmd, multipv: 1)
      begin
        sleep 50.milliseconds
        # Incomplete line (no newline) must not be parsed as a score yet.
        engine.feed_chunk_for_test("info depth 5 multipv 1 score cp 4")
        engine.poll.should be_nil
        # Second half arrives in the next chunk; batch also carries bestmove
        # plus a trailing info line belonging to no search we asked for.
        engine.feed_chunk_for_test("5 pv e2e4\nbestmove e2e4\ninfo depth 9 multipv 1 score cp 999 pv d2d4\n")
        ev = engine.poll || raise "expected an evaluation after bestmove"
        ev.score.centipawns.should eq(45)
        ev.lines.size.should eq(1)
        ev.lines.first.move.should eq("e2e4")

        # A UTF-8 character split mid-byte across two reads never produces an invalid string.
        head = ("info string caf" + String.new(Bytes[0xC3_u8]))
        tail = String.new(Bytes[0xA9_u8]) + " e2e4 pv e2e4\nbestmove e2e4\n"
        engine.feed_chunk_for_test(head)
        engine.poll.should be_nil
        engine.feed_chunk_for_test(tail)
        engine.poll.should_not be_nil
      ensure
        engine.close
      end
    end

    it "turns engine failure in start and poll into analyst.error (#31)" do
      game = Game.load("1. e4 e5 1-0")

      eng1 = ScriptedFailEngine.new
      eng1.fail_on_eval = true
      a1 = Analyst.new(game, eng1, 8)
      a1.start
      a1.error.should_not be_nil
      a1.finished?.should be_true
      a1.running?.should be_false
      eng1.closed?.should be_true

      eng2 = ScriptedFailEngine.new
      eng2.fail_on_poll = true
      a2 = Analyst.new(game, eng2, 8)
      a2.start
      a2.poll
      a2.error.should_not be_nil
      a2.finished?.should be_true
      a2.error.to_s.should contain("engine died mid-run")
      eng2.closed?.should be_true
    end

    it "emits ucinewgame once per analyzed game so verdicts do not share TT state (#37)" do
      dir = Dir.tempdir
      script = File.join(dir, "uci_log_#{Process.pid}_#{rand(99999)}.py")
      log = script + ".log"
      File.write(script, <<-PY)
        import sys
        log = open(sys.argv[1], "a")
        for raw in sys.stdin:
            log.write(raw.strip() + chr(10))
            log.flush()
            w = raw.split()
            if w and w[0] == "uci":
                print("uciok", flush=True)
            elif w and w[0] == "isready":
                print("readyok", flush=True)
            elif w and w[0] == "go":
                print("bestmove a2a3", flush=True)
            elif w and w[0] == "quit":
                break
        PY
      python = Process.find_executable("python3") || "python3"
      engine = Engine.new("#{python} #{script} #{log}", multipv: 1)
      begin
        game = Game.load("1. e4 e5 1-0")
        2.times do
          analyst = Analyst.new(game, engine, 6)
          analyst.start
          500.times do
            analyst.poll
            break if analyst.finished?
            sleep 5.milliseconds
          end
          analyst.finished?.should be_true
          analyst.error.should be_nil
        end
        lines = File.read(log).lines.map(&.strip).reject(&.empty?)
        lines.count("ucinewgame").should eq(2)
        first_u = lines.index("ucinewgame") || raise "missing ucinewgame"
        lines[first_u + 1].should start_with("position ")
      ensure
        engine.close
        File.delete?(script)
        File.delete?(log)
      end
    end
  end
end

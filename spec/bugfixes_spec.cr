require "spec"
require "../src/chessclub"

module Chessclub
  class CloseTrackingEngine < EngineBase
    getter? closed = false

    def evaluate(fen : String, depth : Int32) : Nil
    end

    def poll : Evaluation?
      nil
    end

    def close : Nil
      @closed = true
    end

    def name : String
      "tracker"
    end

    def max_depth : Int32
      8
    end

    def fingerprint : String
      "tracker-v1"
    end
  end

  class CoachPanel
    def copy_buffer_for_test(text : String) : Bytes
      self.copy_source = -> : String? { text }
      fill_copy_buffer
      @copy_buffer
    end
  end

  class Window
    def test_engine : EngineBase?
      @engine
    end

    def test_engine_note : String?
      @engine_note
    end

    def test_verdict_count : Int32
      @verdicts.size
    end
  end

  class PracticeScreen
    def test_set_engine(engine : EngineBase?) : Nil
      @engine = engine
      @thinking = true
      @bar_pending = true
    end

    def test_engine_released? : Bool
      @engine.nil? && !@bar_pending
    end
  end

  describe "UI / handoff bugfix regressions" do
    it "keeps the last character and a NUL terminator in the copy buffer (#40)" do
      panel = CoachPanel.new(nil)
      [16_383, 16_384, 16_385].each do |size|
        # Exact byte size ending in a two-byte UTF-8 character:
        text = "a" * (size - 2) + "é"
        buf = panel.copy_buffer_for_test(text)
        buf[text.bytesize].should eq(0_u8)
        String.new(buf[0, text.bytesize]).should eq(text)
      end
    end

    it "opens a cached review without spawning an engine process (#38)" do
      old = ENV["CHESSCLUB_STOCKFISH"]?
      # If any engine process were spawned it would die at once and record an engine error.
      ENV["CHESSCLUB_STOCKFISH"] = "false"
      game = Game.load("1. e4 e5 2. Nf3 Nc6 1-0")
      identity = Trends::Identity.of("stockfish") || raise "stockfish identity"
      key = VerdictsCache.key(identity.fingerprint, 8, game)
      path = File.join(VerdictsCache.dir, "#{key}.json")
      verdicts = (0..game.size).to_h { |ply| {ply, Verdict.new(ply, Score.new(20), nil, nil, [] of Line)} }

      VerdictsCache.save(key, verdicts)
      window = nil
      begin
        w = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 8, nil, user: "u", engine: "stockfish")
        window = w
        w.test_engine.should be_nil
        w.test_engine_note.should be_nil
        w.test_verdict_count.should eq(game.size + 1)
      ensure
        window.try(&.close)
        File.delete?(path)
        ENV["CHESSCLUB_STOCKFISH"] = old
      end
    end

    it "releases the practice engine on handoff without losing the game (#34)" do
      sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "faile", "ralsina", seed: 1)
      eng = CloseTrackingEngine.new
      sut.test_set_engine(eng)
      sut.release_engine
      eng.closed?.should be_true
      sut.test_engine_released?.should be_true
      sut.waiting?.should be_false
      sut.game.moves.should be_empty
    end
  end
end

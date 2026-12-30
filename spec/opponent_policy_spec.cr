require "spec"
require "../src/chessclub"
require "../src/faile"
require "../src/opponent_policy"

module Chessclub
  class PracticeScreen
    def test_choose_lines(lines : Array(Line)) : Move?
      choose_move(lines)
    end

    def test_depth_for(engine : EngineBase) : Int32
      depth_for(engine)
    end
  end
end

module Chessclub
  describe OpponentPolicy do
    it "picks the best mover-side score at zero temperature, for either colour" do
      # White-POV scores: for Black to move +3.00 is BAD for Black, -2.00 is GOOD.
      pos = Position.new(Position::START.sub(" w ", " b "))
      lines = [
        Line.new("e2e4", [] of String, Score.new(300), 4),  # illegal for Black anyway, filtered
        Line.new("e7e5", [] of String, Score.new(300), 4),  # +3.00 for White => -3.00 for Black
        Line.new("d7d5", [] of String, Score.new(-200), 4), # -2.00 for White => +2.00 for Black
        Line.new("c7c5", [] of String, Score.new(0), 4),
      ]
      profile = OpponentPolicy::Profile.new(1800, 4, 0.0, 0.0)
      move = OpponentPolicy.choose(pos, lines, profile, Random.new(1))
      move.should_not be_nil
      move.try(&.to_s).should eq("d7d5")

      white_pos = Position.new(Position::START)
      white_lines = [
        Line.new("e2e4", [] of String, Score.new(10), 4),
        Line.new("d2d4", [] of String, Score.new(45), 4),
        Line.new("g1f3", [] of String, Score.new(20), 4),
      ]
      OpponentPolicy.choose(white_pos, white_lines, profile, Random.new(1)).try(&.to_s).should eq("d2d4")
      OpponentPolicy.choose(white_pos, [] of Line, profile, Random.new(1)).should be_nil
    end

    it "returns only legal moves and makes weak moves much likelier at 500 than at 1600" do
      pos = Position.new(Position::START)
      lines = [
        Line.new("e2e4", [] of String, Score.new(40), 3),
        Line.new("d2d4", [] of String, Score.new(25), 3),
        Line.new("g1f3", [] of String, Score.new(20), 3),
        Line.new("b1c3", [] of String, Score.new(15), 3),
        Line.new("h2h4", [] of String, Score.new(-150), 3), # clearly weak blunder (-1.9 pawns)
        Line.new("a2a3", [] of String, Score.new(-120), 3),
      ]
      p_low = OpponentPolicy::Profile.new(500, 1, 1.2, 0.15)
      p_high = OpponentPolicy::Profile.new(1600, 4, 0.15, 0.01)
      r_low = Random.new(1234)
      r_high = Random.new(1234)
      legal = pos.legal_moves

      low_weak = 0
      high_weak = 0
      2000.times do
        m_low = OpponentPolicy.choose(pos, lines, p_low, r_low) || raise "no move low"
        m_high = OpponentPolicy.choose(pos, lines, p_high, r_high) || raise "no move high"
        legal.should contain(m_low)
        legal.should contain(m_high)
        low_weak += 1 if m_low.to_s.in?("h2h4", "a2a3")
        high_weak += 1 if m_high.to_s.in?("h2h4", "a2a3")
      end
      low_weak.should be > 200
      high_weak.should be < low_weak / 4
    end

    it "interpolates profiles monotonically and clamps outside band range" do
      low = OpponentPolicy.profile_for(300)
      high = OpponentPolicy.profile_for(3200)
      low.temperature.should be > high.temperature
      low.blunder_rate.should be > high.blunder_rate

      prev_t = Float64::INFINITY
      (400..2400).step(100) do |elo|
        p = OpponentPolicy.profile_for(elo)
        p.temperature.should be <= prev_t
        prev_t = p.temperature
      end
    end

    it "FaileEngine honours multipv for opponent candidates while default stays 3" do
      eng = FaileEngine.new(multipv: 7)
      default_eng = FaileEngine.new
      begin
        eng.evaluate(Position::START, 3)
        default_eng.evaluate(Position::START, 3)
        e1 = PolicySpecHelpers.wait_eval(eng)
        e0 = PolicySpecHelpers.wait_eval(default_eng)
        e1.lines.size.should eq(7)
        e0.lines.size.should eq(3)
        # Candidate set is a superset of the best-first lines; best line unchanged.
        e1.lines.first(3).map(&.move).should eq(e0.lines.map(&.move))
      ensure
        eng.close
        default_eng.close
      end
    end

    it "derives a sensible default target Elo from recent game headers" do
      s1 = Summary.new("1", "ralsina", "a", "win", "loss", "blitz", true, 1_i64, %([WhiteElo "1360"]\n\n1. e4 *))
      s2 = Summary.new("2", "b", "ralsina", "win", "loss", "blitz", true, 2_i64, %([WhiteElo "1490"]\n[BlackElo "1395"]\n\n1. d4 *))
      s3 = Summary.new("3", "ralsina", "c", "win", "loss", "blitz", true, 3_i64, %([WhiteElo "?"]\n\n1. e4 *))
      PracticeScreen.typical_user_elo([s1, s2, s3], "ralsina").should eq(1400)
      PracticeScreen.typical_user_elo([] of Summary, "ralsina").should be_nil
    end

    it "PracticeScreen uses target Elo profile for depth and candidate choice, and full move for nil" do
      sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "faile", "ralsina", seed: 7)
      engine = FaileEngine.new(multipv: 6)
      begin
        lines = [
          Line.new("e2e4", [] of String, Score.new(40), 3),
          Line.new("d2d4", [] of String, Score.new(25), 3),
          Line.new("h2h4", [] of String, Score.new(-200), 3),
        ]
        # choose_move uses @game.position (startpos) — lines above are all legal there.

        sut.target_elo = nil
        sut.test_choose_lines(lines).try(&.to_s).should eq("e2e4")
        full_depth = sut.test_depth_for(engine)

        sut.target_elo = 500
        d500 = sut.test_depth_for(engine)
        sut.target_elo = 2000
        d2000 = sut.test_depth_for(engine)
        d500.should be < d2000
        d500.should be < full_depth

        sut.target_elo = 500
        weak_low = 0
        300.times do
          weak_low += 1 if sut.test_choose_lines(lines).try(&.to_s) == "h2h4"
        end
        sut.target_elo = 2200
        weak_high = 0
        300.times do
          weak_high += 1 if sut.test_choose_lines(lines).try(&.to_s) == "h2h4"
        end
        weak_low.should be > weak_high
      ensure
        sut.close
        engine.close
      end
    end

    it "EngineBase.build forwards multipv on faile" do
      eng = EngineBase.build("faile", multipv: 6)
      begin
        eng.evaluate(Position::START, 3)
        PolicySpecHelpers.wait_eval(eng).lines.size.should eq(6)
      ensure
        eng.close
      end
    end
  end

  module PolicySpecHelpers
    def self.wait_eval(engine : EngineBase) : Evaluation
      500.times do
        if e = engine.poll
          return e
        end
        sleep 5.milliseconds
      end
      raise "engine did not answer in time"
    end
  end
end

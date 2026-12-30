require "spec"
require "../src/chessclub"

module Chessclub
  class PuzzlesScreen
    def test_solved_at(index : Int32) : Bool
      @solved[index]? || false
    end

    def test_note_index : Int32
      @play_through_note_index
    end

    def test_note_text : String?
      @play_through_note
    end

    def test_dialog_open? : Bool
      @play_through_open
    end

    def test_puzzle_at(index : Int32) : Puzzles::Puzzle?
      @puzzles[index]?
    end
  end

  class PracticeScreen
    def test_set_summary(summary : PlayThrough::OutcomeSummary?) : Nil
      @scenario_summary = summary
    end
  end

  class Shell
    def test_set_puzzles(puzzles : PuzzlesScreen?) : Nil
      @puzzles = puzzles
    end

    def test_puzzles : PuzzlesScreen?
      @puzzles
    end

    def test_practice : PracticeScreen?
      @practice
    end

    def test_launch_scenario : Bool
      launch_requested_scenario
    end

    def test_leave_practice(practice : PracticeScreen) : Nil
      practice_exited(practice)
    end
  end

  module PlayThroughNavFixtures
    PLAYER   = "navuser"
    OPPONENT = "StrongOpp"

    PGN = <<-PGN
      [Event "club"]
      [White "#{OPPONENT}"]
      [Black "#{PLAYER}"]
      [WhiteElo "1520"]
      [BlackElo "1360"]
      [Result "1-0"]

      1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0
      PGN

    def self.summary : Summary
      Summary.new("https://example.test/nav", OPPONENT, PLAYER, "win", "loss", "blitz", true,
        1_769_000_000_i64, PGN)
    end

    # Verdicts with blunders by Black on plies 4 and 6, and best moves that
    # exist in those positions (a6 for both, as in puzzles_spec).
    def self.cached_puzzles : Array(Puzzles::Puzzle)
      game = Game.load(PGN)
      score = 0
      verdicts = {0 => Verdict.new(0, Score.new(0), nil, nil, [] of Line)}
      drops = {4 => 300, 6 => 300}
      (1..game.size).each do |ply|
        if drop = drops[ply]?
          score += Review.mover_of(ply, true).white? ? -drop : drop
        end
        verdicts[ply] = Verdict.new(ply, Score.new(score), nil, nil, [] of Line)
      end
      game.goto(3)
      best3 = game.position.from_uci("a7a6") || raise "a7a6 illegal"
      game.goto(5)
      best5 = game.position.from_uci("a7a6") || raise "a7a6 illegal"
      verdicts[3] = Verdict.new(3, verdicts[3].score, best3, "a6", [] of Line)
      verdicts[5] = Verdict.new(5, verdicts[5].score, best5, "a6", [] of Line)

      fingerprint = Trends::Identity.of("faile").try(&.fingerprint) || raise "no faile fingerprint"
      VerdictsCache.save(VerdictsCache.key(fingerprint, 10, game), verdicts)
      Puzzles.of([summary], PLAYER, "faile", 10)
    end

    def self.puzzle_fen(puzzles : PuzzlesScreen) : String
      puzzle = puzzles.test_puzzle_at(0) || raise "no puzzle"
      puzzle.fen
    end

    def self.with_sandbox(&) : Nil
      sandbox = File.join(Dir.tempdir, "chessclub-playthrough-nav-#{Random::Secure.hex(4)}")
      Dir.mkdir_p(sandbox)
      previous = ENV["XDG_CACHE_HOME"]?
      ENV["XDG_CACHE_HOME"] = sandbox
      begin
        yield
      ensure
        if previous
          ENV["XDG_CACHE_HOME"] = previous
        else
          ENV["XDG_CACHE_HOME"] = nil
        end
        system("rm -rf #{sandbox.inspect}")
      end
    end
  end

  describe "Play-through bridge from Revenge Mode" do
    it "offers real-opponent, typical, preset and full options with real opponent default" do
      PlayThroughNavFixtures.with_sandbox do
        summaries = [PlayThroughNavFixtures.summary]
        puzzles = PlayThroughNavFixtures.cached_puzzles
        puzzles.should_not be_empty

        sut = PuzzlesScreen.new(summaries, PieceSet.open(PieceSet::BUNDLED), 10, "faile", PlayThroughNavFixtures::PLAYER, nil)
        sut.open_play_through_options
        sut.test_dialog_open?.should be_true

        # Default real-opponent strength is built from the PGN WhiteElo header (1520).
        real_strength = PlayThrough.default_strength(1520, PlayThrough.typical_user_elo(summaries, PlayThroughNavFixtures::PLAYER))
        scenario = sut.build_scenario_for(PlayThrough::StartPoint::Before, real_strength)
        scenario.should_not be_nil
        if built = scenario
          built.target_elo.should eq(1520)
          built.side.should eq(Side::Black)
          built.key_move_mode.should be_true
          built.white_name.should eq(PlayThroughNavFixtures::OPPONENT)
          built.black_name.should eq(PlayThroughNavFixtures::PLAYER)
          built.human_name.should eq(PlayThroughNavFixtures::PLAYER)
          current = sut.test_puzzle_at(0) || raise "no puzzle"
          built.fen.should eq(current.fen)
          built.baseline_pawns.should_not be_nil
          expected_baseline = current.verdicts[current.ply - 1]?.try(&.score.for(current.side).pawns)
          built.baseline_pawns.should eq(expected_baseline)
        end

        # After-mistake option starts on the FEN right after the played blunder (fresh Position walk).
        after_scenario = sut.build_scenario_for(PlayThrough::StartPoint::After, real_strength)
        after_scenario.should_not be_nil
        if built = after_scenario
          current = sut.test_puzzle_at(0) || raise "no puzzle"
          pos = Position.new(current.fen)
          move = San.find(pos, current.played_san) || raise "no mistake move"
          pos.play(move)
          built.fen.should eq(pos.fen)
          built.key_move_mode.should be_false
          built.target_elo.should eq(1520)
        end
        sut.close
      end
    end

    it "hands one scenario request once and redeems the puzzle when play-through succeeds" do
      PlayThroughNavFixtures.with_sandbox do
        summaries = [PlayThroughNavFixtures.summary]
        PlayThroughNavFixtures.cached_puzzles
        sut = PuzzlesScreen.new(summaries, PieceSet.open(PieceSet::BUNDLED), 10, "faile", PlayThroughNavFixtures::PLAYER, nil)

        strength = PlayThrough::StrengthOption.new(:elo, 1100)
        sut.request_play_through(PlayThrough::StartPoint::Before, strength).should be_true
        sut.test_dialog_open?.should be_false

        requested = sut.take_scenario_request
        requested.should_not be_nil
        requested.try(&.target_elo).should eq(1100)
        sut.take_scenario_request.should be_nil

        summary = PlayThrough::OutcomeSummary.new("Nf3", 0.05, true, "0-1", :win, 3.0, true)
        sut.note_play_through_summary(summary)
        sut.test_solved_at(0).should be_true
        sut.test_note_index.should eq(0)
        sut.test_note_text.should eq(Lang.t("Play-through: redeemed!"))

        # Later non-redeemed updates do not un-solve a puzzle already redeemed.
        lost_summary = PlayThrough::OutcomeSummary.new("a6", 2.0, false, "1-0", :loss, -5.0, false)
        sut.note_play_through_summary(lost_summary)
        sut.test_solved_at(0).should be_true
        sut.close
      end
    end

    it "Shell launches scenario Practice above Puzzles and returns to Puzzles with the result on exit" do
      PlayThroughNavFixtures.with_sandbox do
        summaries = [PlayThroughNavFixtures.summary]
        PlayThroughNavFixtures.cached_puzzles
        puzzles = PuzzlesScreen.new(summaries, PieceSet.open(PieceSet::BUNDLED), 10, "faile", PlayThroughNavFixtures::PLAYER, nil)
        strength = PlayThrough::StrengthOption.new(:elo, 1100)
        puzzles.request_play_through(PlayThrough::StartPoint::Before, strength).should be_true

        shell = Shell.new(PlayThroughNavFixtures::PLAYER, PieceSet.open(PieceSet::BUNDLED), 10, nil, engine_preference: "faile")
        shell.test_set_puzzles(puzzles)

        shell.test_launch_scenario.should be_true
        # Second launch finds no pending request.
        shell.test_launch_scenario.should be_false
        puzzles.test_puzzle_at(0).should_not be_nil

        practice = shell.test_practice || raise "practice not launched"
        practice.scenario?.should be_true
        practice.target_elo.should eq(1100)
        practice.game.start_fen.should eq(PlayThroughNavFixtures.puzzle_fen(puzzles))

        # Leave practice with a redeemed summary: Shell forwards it to the
        # preserved puzzles screen underneath.
        summary = PlayThrough::OutcomeSummary.new("Nf3", 0.1, true, "0-1", :win, 2.5, true)
        practice.test_set_summary(summary)
        shell.test_leave_practice(practice)
        shell.test_practice.should be_nil
        shell.test_puzzles.should eq(puzzles)
        puzzles.test_solved_at(0).should be_true

        shell.close
      end
    end
  end
end

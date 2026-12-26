require "spec"
require "../src/chessclub"

module Chessclub
  # The puzzles' fixtures: two games of the player's, judged by hand so
  # the blunders and their costs can be checked by arithmetic.
  module PuzzleFixtures
    PLAYER = "ralsina"

    def self.summary(index : Int32, opponent : String, user_white : Bool) : Summary
      Summary.new("https://example.test/#{index}", user_white ? PLAYER : opponent,
        user_white ? opponent : PLAYER, "win", "loss", "blitz", true,
        1_769_000_000_i64 + index, GAME_PGN)
    end

    GAME_PGN = %(1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0)

    def self.game : Game
      Game.load(GAME_PGN)
    end

    def self.verdicts(drops : Hash(Int32, Int32)) : Hash(Int32, Verdict)
      game = self.game
      score = 0
      result = {0 => Verdict.new(0, Score.new(0), nil, nil, [] of Line)}
      (1..game.size).each do |ply|
        if drop = drops[ply]?
          score += Review.mover_of(ply, true).white? ? -drop : drop
        end
        result[ply] = Verdict.new(ply, Score.new(score), nil, nil, [] of Line)
      end
      result
    end
  end

  describe Puzzles do
    it "collects the player's mistakes and blunders, worst first, from the cache" do
      sandbox = File.join(Dir.tempdir, "chessclub-puzzles-#{Random::Secure.hex(4)}")
      Dir.mkdir_p(sandbox)
      ENV["XDG_CACHE_HOME"] = sandbox
      game = PuzzleFixtures.game
      # The engine preferred the scholar's-mate answer; the player walked
      # into two mistakes as Black and one blunder as White.
      # Big drops on the player's own (Black) plies: blunders under
      # any bucket; the positions before them know the better move.
      verdicts = PuzzleFixtures.verdicts({4 => 300, 6 => 300})
      # The better move in each position before a blunder, legal for
      # the side to move there (Black, after White's third and fifth).
      game.goto(3)
      best3 = game.position.move(Square.parse("a7"), Square.parse("a6")).should_not be_nil
      game.goto(5)
      best5 = game.position.move(Square.parse("a7"), Square.parse("a6")).should_not be_nil
      verdicts[3] = Verdict.new(3, verdicts[3].score, best3, "a6", [] of Line)
      verdicts[5] = Verdict.new(5, verdicts[5].score, best5, "a6", [] of Line)

      begin
        fingerprint = Trends::Identity.of("faile").try(&.fingerprint).should_not be_nil
        VerdictsCache.save(VerdictsCache.key(fingerprint, 10, game), verdicts)
        # A second game with no cached verdicts: skipped silently.
        summaries = [PuzzleFixtures.summary(0, "Ana", false), PuzzleFixtures.summary(1, "Ben", true)]
        puzzles = Puzzles.of(summaries, PuzzleFixtures::PLAYER, "faile", 10)

        puzzles.size.should eq(2)
        puzzles.first.loss.should be >= puzzles[1].loss
        puzzles.all?(&.side.black?).should be_true
        puzzles.all? { |puzzle| puzzle.opponent == "Ana" }.should be_true
        puzzles.all? { |puzzle| puzzle.best_san == "a6" }.should be_true
        # Worst first by the review's expected-points loss (which is
        # not the raw centipawn drop).
        puzzles.first.loss.should be >= puzzles.last.loss
        puzzles.map(&.ply).sort!.should eq([4, 6])
      ensure
        ENV["XDG_CACHE_HOME"] = nil
        system("rm -rf #{sandbox.inspect}")
      end
    end
  end

  describe "puzzles judged by another engine" do
    it "finds verdicts cached under an engine the app is not running" do
      sandbox = File.join(Dir.tempdir, "chessclub-puzzles-#{Random::Secure.hex(4)}")
      Dir.mkdir_p(sandbox)
      ENV["XDG_CACHE_HOME"] = sandbox
      game = PuzzleFixtures.game

      begin
        # Judged by the built-in faile; the app now asks for Stockfish.
        verdicts = PuzzleFixtures.verdicts({4 => 300})
        game.goto(3)
        best = game.position.move(Square.parse("a7"), Square.parse("a6")).should_not be_nil
        verdicts[3] = Verdict.new(3, verdicts[3].score, best, "a6", [] of Line)
        VerdictsCache.save(VerdictsCache.key(FaileEngine::FINGERPRINT, 10, game), verdicts)
        Puzzles.fingerprints_known("stockfish").should contain(FaileEngine::FINGERPRINT)

        puzzles = Puzzles.of([PuzzleFixtures.summary(0, "Ana", false)], PuzzleFixtures::PLAYER, "stockfish", 10)
        puzzles.size.should eq(1)
      ensure
        ENV["XDG_CACHE_HOME"] = nil
        system("rm -rf #{sandbox.inspect}")
      end
    end
  end

  describe "an empty puzzle screen" do
    it "looks again, and finds the puzzles once the cache has them" do
      sandbox = File.join(Dir.tempdir, "chessclub-puzzles-#{Random::Secure.hex(4)}")
      Dir.mkdir_p(sandbox)
      ENV["XDG_CACHE_HOME"] = sandbox
      summaries = [PuzzleFixtures.summary(0, "Ana", false)]

      begin
        # Opened while nothing is judged: empty, and saying so with the
        # number of games it looked through.
        sut = PuzzlesScreen.new(summaries, PieceSet.open(PieceSet::BUNDLED), 10, "faile", "ralsina", nil)
        sut.puzzles_count.should eq(0)

        # The warm-up finishes the game.
        game = PuzzleFixtures.game
        verdicts = PuzzleFixtures.verdicts({4 => 300})
        game.goto(3)
        best = game.position.move(Square.parse("a7"), Square.parse("a6")).should_not be_nil
        verdicts[3] = Verdict.new(3, verdicts[3].score, best, "a6", [] of Line)
        fingerprint = Trends::Identity.of("faile").try(&.fingerprint).should_not be_nil
        VerdictsCache.save(VerdictsCache.key(fingerprint, 10, game), verdicts)

        # Too soon: nothing done yet. Once the interval has passed, the
        # puzzles are there without the screen being reopened.
        sut.look_again
        sut.puzzles_count.should eq(0)
        sut.fast_forward
        sut.look_again
        sut.puzzles_count.should eq(1)
      ensure
        ENV["XDG_CACHE_HOME"] = nil
        system("rm -rf #{sandbox.inspect}")
      end
    end
  end

  describe "the solve margin" do
    it "accepts a decent attempt and rejects a worse one" do
      expected = 0.4
      (expected + 0.4).should be >= expected - 0.0 # sanity of the comparison
      # The screen's rule: achieved + SOLVE_MARGIN >= expected.
      achieved_good = expected - 0.4
      achieved_bad = expected - 1.2
      (achieved_good + PuzzlesScreen::SOLVE_MARGIN >= expected).should be_true
      (achieved_bad + PuzzlesScreen::SOLVE_MARGIN >= expected).should be_false
    end
  end
end

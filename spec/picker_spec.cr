require "spec"
require "../src/chessclub"
require "./puzzles_spec"

module Chessclub
  describe Facts do
    it "reads a game and its cached grades" do
      sandbox = File.join(Dir.tempdir, "chessclub-picker-#{Random::Secure.hex(4)}")
      Dir.mkdir_p(sandbox)
      ENV["XDG_CACHE_HOME"] = sandbox

      begin
        summary = PuzzleFixtures.summary(0, "Ana", false)
        fingerprints = [FaileEngine::FINGERPRINT]

        # Not judged yet: the shape of the game and nothing else.
        plain = Facts.of(summary, PuzzleFixtures::PLAYER, fingerprints, 10)
        plain.accuracy.should be_nil
        plain.blunders.should be_nil
        plain.plies.should eq(7)
        opening = plain.opening || raise "no opening line"
        opening.should contain("1. e4")
        plain.fen.should_not be_empty

        # Judged, with the player's blunders on the board.
        game = PuzzleFixtures.game
        verdicts = PuzzleFixtures.verdicts({4 => 300, 6 => 300})
        game.goto(3)
        best3 = game.position.move(Square.parse("a7"), Square.parse("a6")).should_not be_nil
        game.goto(5)
        best5 = game.position.move(Square.parse("a7"), Square.parse("a6")).should_not be_nil
        verdicts[3] = Verdict.new(3, verdicts[3].score, best3, "a6", [] of Line)
        verdicts[5] = Verdict.new(5, verdicts[5].score, best5, "a6", [] of Line)
        VerdictsCache.save(VerdictsCache.key(FaileEngine::FINGERPRINT, 10, game), verdicts)

        judged = Facts.of(summary, PuzzleFixtures::PLAYER, fingerprints, 10)
        judged.accuracy.should be_a(Float64)
        # Of the two equal drops in the fixture, the grades make one a
        # blunder and the other a mistake: the card counts blunders.
        judged.blunders.should eq(1)
        # The board is the one the game left behind.
        at_end = Game.load(PuzzleFixtures::GAME_PGN)
        at_end.to_end
        judged.fen.should eq(at_end.position.fen)
      ensure
        ENV["XDG_CACHE_HOME"] = nil
        system("rm -rf #{sandbox.inspect}")
      end
    end

    it "survives a game it cannot read" do
      summary = Summary.new("https://example.test/x", "a", "b", "win", "loss", "blitz", true, 0_i64, "not a game at all")
      facts = Facts.of(summary, "a", [FaileEngine::FINGERPRINT], 10)
      facts.plies.should eq(0)
      facts.opening.should be_nil
      facts.accuracy.should be_nil
    end
  end
end

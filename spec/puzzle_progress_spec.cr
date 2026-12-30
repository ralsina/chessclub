require "spec"
require "../src/chessclub"

module Chessclub
  class PuzzlesScreen
    def test_solved_count : Int32
      @solved.count { |done| done }
    end

    def test_solve_current : Nil
      puzzle = @puzzles[@index] || return
      mark_solved(puzzle, @index)
    end

    def test_current_fen : String
      (@puzzles[@index] || raise "no puzzle").fen
    end
  end

  module PuzzleProgressFixtures
    def self.with_sandbox(&) : Nil
      sandbox = File.join(Dir.tempdir, "chessclub-puzzle-progress-#{Random::Secure.hex(4)}")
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

    def self.puzzle(pgn : String) : Puzzles::Puzzle
      game = Game.load(pgn)
      game.goto(2)
      fen = game.position.fen
      best = game.position.from_uci("g1f3") || raise "g1f3 legal"
      Puzzles::Puzzle.new(game, 3, fen, "e5", best, "Nf3", Label::Mistake, 1.5,
        {} of Int32 => Verdict, {} of Int32 => Judgement, "opponent", "2026-12-30", Side::White)
    end

    def self.pair : Array(Puzzles::Puzzle)
      [puzzle("1. e4 e5 2. Nf3 Nc6 1-0"), puzzle("1. d4 d5 2. Nc3 Nf6 1-0")]
    end

    def self.screen : PuzzlesScreen
      PuzzlesScreen.new([] of Summary, PieceSet.open(PieceSet::BUNDLED), 10, "faile", "ralsina", nil)
    end
  end

  describe PuzzleProgress do
    it "keys by position and best move, ignoring move counters" do
      a = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
      b = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 4 9"
      PuzzleProgress.key(a, "Nf3").should eq(PuzzleProgress.key(b, "Nf3"))
      PuzzleProgress.key(a, "Nf3").should_not eq(PuzzleProgress.key(a, "Bc4"))
    end

    it "persists recorded solves and survives corrupt files" do
      PuzzleProgressFixtures.with_sandbox do
        puzzles = PuzzleProgressFixtures.pair
        PuzzleProgress.load.should be_empty

        PuzzleProgress.record(puzzles[0])
        PuzzleProgress.load.should eq(Set{PuzzleProgress.key(puzzles[0])})

        File.write(PuzzleProgress.path, "{broken json")
        PuzzleProgress.load.should be_empty
      end
    end

    it "keeps solved count and first-unsolved position across screen reopenings" do
      PuzzleProgressFixtures.with_sandbox do
        puzzles = PuzzleProgressFixtures.pair

        first = PuzzleProgressFixtures.screen
        first.test_seed_two_puzzles(puzzles)
        first.test_solved_count.should eq(0)
        first.test_solve_current
        first.test_solved_count.should eq(1)

        reopened = PuzzleProgressFixtures.screen
        reopened.test_seed_two_puzzles(puzzles)
        reopened.test_solved_count.should eq(1)
        reopened.test_puzzle_index.should eq(1)
        reopened.test_current_fen.should eq(puzzles[1].fen)

        reopened.test_solve_current
        third = PuzzleProgressFixtures.screen
        third.test_seed_two_puzzles(puzzles)
        third.test_solved_count.should eq(2)
        third.test_puzzle_index.should eq(0)
      end
    end
  end
end

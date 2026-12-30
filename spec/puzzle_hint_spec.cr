require "spec"
require "../src/chessclub"

module Chessclub
  class PuzzlesScreen
    def test_hint_stage_call : Nil
      hint
    end

    def test_hint_mark : Tuple(Square, Square)?
      hint_mark_for
    end

    def test_load_hint_puzzle : Nil
      game = Game.load("1. e4 e5 2. Nf3 Nc6 1-0")
      game.goto(2)
      best = game.position.from_uci("d2d4") || raise "d2d4 legal"
      puzzle = Puzzles::Puzzle.new(game, 3, game.position.fen, "Nf3", best, "d4",
        Label::Mistake, 1.5, {} of Int32 => Verdict, {} of Int32 => Judgement,
        "opp", "2026-12-30", Side::White)
      @puzzles = [puzzle]
      @index = 0
      @solved = [false]
      @hint_stage = 0
      @puzzle_game = fresh_game
    end
  end

  describe "Puzzles hint stages" do
    it "marks origin square on first hint and full arrow on second" do
      sandbox = File.join(Dir.tempdir, "chessclub-hint-#{Random::Secure.hex(4)}")
      Dir.mkdir_p(sandbox)
      old_cache = ENV["XDG_CACHE_HOME"]?
      ENV["XDG_CACHE_HOME"] = sandbox
      begin
        sut = PuzzlesScreen.new([] of Summary, PieceSet.open(PieceSet::BUNDLED), 10, "faile", "ralsina", nil)
        sut.test_load_hint_puzzle

        sut.test_hint_mark.should be_nil
        sut.test_hint_stage_call
        sut.test_hint_stage.should eq(1)
        origin = Square.parse("d2")
        dest = Square.parse("d4")
        sut.test_hint_mark.should eq({origin, origin})

        sut.test_hint_stage_call
        sut.test_hint_stage.should eq(2)
        sut.test_hint_mark.should eq({origin, dest})
      ensure
        if old_cache
          ENV["XDG_CACHE_HOME"] = old_cache
        else
          ENV["XDG_CACHE_HOME"] = nil
        end
        system("rm -rf #{sandbox.inspect}")
      end
    end
  end
end

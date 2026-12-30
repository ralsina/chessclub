require "spec"
require "../src/chessclub"

module Chessclub
  class PuzzlesScreen
    def test_apply_hint_to(board : Board) : Nil
      apply_hint(board)
    end

    def test_seed_hint_puzzle_for_spec(game : Game, best : Move) : Nil
      puzzle = Puzzles::Puzzle.new(game, 3, game.position.fen, "e5", best, "d4",
        Label::Mistake, 1.5, {} of Int32 => Verdict, {} of Int32 => Judgement,
        "opp", "2026-12-30", Side::White)
      @puzzles = [puzzle]
      @index = 0
      @solved = [false]
      @puzzle_game = fresh_game
    end

    def test_set_hint_stage(stage : Int32) : Nil
      @hint_stage = stage
    end
  end

  class Window
    def test_seed_arrow_data(verdicts : Hash(Int32, Verdict), judgements : Hash(Int32, Judgement), ply : Int32) : Nil
      @verdicts = verdicts
      @judgements = judgements
      @game.goto(ply)
    end

    def test_review_hint : Move?
      review_hint_move(board_state)
    end
  end

  describe "Review best-move arrow and puzzle hint marks" do
    it "points at the engine best move for the board position on screen, not the pre-move alternative" do
      # Play a short game where ply 2 has a pre-move alternative different
      # from the best move from the position after ply 2.
      game = Game.load("1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 1-0")
      game.goto(2)
      pre_alt = game.position.from_uci("g1f3") || raise "g1f3 legal"
      # Verdict at ply 2 (after 1... e5, White to move): best Nf3 or Bc4 —
      # pick Bc4 so it differs from the pre-move alternative Nf3 from ply 1.
      here_best = game.position.from_uci("f1c4") || raise "Bc4 legal"
      ply2 = Verdict.new(2, Score.new(20), here_best, "Bc4", [] of Line)

      # Judgement at ply 2 has before.best = g1f3 (alternative to e5? irrelevant —
      # what matters is judgement[2].better? belongs to position BEFORE ply 2).
      e5_move = game.move_at(2) || raise "e5"
      # Position before ply 2 had g1f3 legal; put judgement[2] with best pre_alt.
      judgement2 = Judgement.new(2, e5_move, Score.new(30), Score.new(-50), 0.8, pre_alt, "Nf3", Label::Mistake)

      window = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 0, nil)
      begin
        window.test_seed_arrow_data({2 => ply2}, {2 => judgement2}, 2)
        hint = window.test_review_hint
        hint.should_not be_nil
        chosen = hint || raise "expected hint"
        chosen.from.should eq(Square.parse("f1"))
        chosen.to.should eq(Square.parse("c4"))
      ensure
        window.close
      end
    end

    it "sets hint_square without arrow on puzzle hint stage 1 and arrow on stage 2" do
      sandbox = File.join(Dir.tempdir, "chessclub-hint-ring-#{Random::Secure.hex(4)}")
      Dir.mkdir_p(sandbox)
      old_cache = ENV["XDG_CACHE_HOME"]?
      ENV["XDG_CACHE_HOME"] = sandbox
      begin
        sut = PuzzlesScreen.new([] of Summary, PieceSet.open(PieceSet::BUNDLED), 10, "faile", "ralsina", nil)
        # Seed one puzzle directly.
        game = Game.load("1. e4 e5 2. Nf3 Nc6 1-0")
        game.goto(2)
        best = game.position.from_uci("d2d4") || raise "d2d4 legal"
        sut.test_seed_hint_puzzle_for_spec(game, best)
        board = Board.new(game.position.fen)

        sut.test_set_hint_stage(1)
        sut.test_apply_hint_to(board)
        board.hint_square.should eq(best.from)
        board.hint.should be_nil

        sut.test_set_hint_stage(2)
        sut.test_apply_hint_to(board)
        board.hint_square.should eq(best.from)
        board.hint.should eq({best.from, best.to})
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

require "spec"
require "../src/chessclub"
require "../src/scoresheet"

module Chessclub
  class Window
    def test_moves_offset_at(ply : Int32) : Float64
      moves_offset_for(ply)
    end

    def test_effective_moves_h : Int32
      moves_height_for(@layout.moves_h)
    end

    def test_where_it_left_at(branch_at : Int32, localized : Bool = false) : String
      @branch_at = branch_at
      localized ? where_it_left_text : where_it_left(@game)
    end
  end

  describe Scoresheet do
    it "keeps White and Black columns paired for a White-first game" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 *")
      rows = Scoresheet.rows(game)
      rows.map(&.label).should eq(["1.", "2."])
      rows[0].white_ply.should eq(1)
      rows[0].black_ply.should eq(2)
      rows[1].white_ply.should eq(3)
      rows[1].black_ply.should eq(4)

      Scoresheet.row_index_for_ply(rows, 0).should eq(0)
      Scoresheet.row_index_for_ply(rows, 1).should eq(0)
      Scoresheet.row_index_for_ply(rows, 2).should eq(0)
      Scoresheet.row_index_for_ply(rows, 3).should eq(1)
      Scoresheet.row_index_for_ply(rows, 4).should eq(1)
    end

    it "puts Black's opening move in the Black cell of an n... row for a Black-first FEN" do
      pgn = %([FEN "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 37"]\n[SetUp "1"]\n\n37... e5 38. Nf3 Nc6 39. Bc4 1-0)
      game = Game.load(pgn)
      game.white_moves_first?.should be_false
      rows = Scoresheet.rows(game)
      rows.size.should eq(3)

      rows[0].label.should eq("37...")
      rows[0].white_ply.should be_nil
      rows[0].black_ply.should eq(1)

      rows[1].label.should eq("38.")
      rows[1].white_ply.should eq(2)
      rows[1].black_ply.should eq(3)

      rows[2].label.should eq("39.")
      rows[2].white_ply.should eq(4)
      rows[2].black_ply.should be_nil

      # Every White cell's move is a White move and every Black cell's a Black move.
      rows.each do |row|
        if wp = row.white_ply
          Review.mover_of(wp, game.white_moves_first?).should eq(Side::White)
          game.moves[wp - 1].should_not eq("e5")
        end
        if bp = row.black_ply
          Review.mover_of(bp, game.white_moves_first?).should eq(Side::Black)
        end
      end

      Scoresheet.row_index_for_ply(rows, 0).should eq(0)
      Scoresheet.row_index_for_ply(rows, 1).should eq(0)
      Scoresheet.row_index_for_ply(rows, 2).should eq(1)
      Scoresheet.row_index_for_ply(rows, 3).should eq(1)
      Scoresheet.row_index_for_ply(rows, 4).should eq(2)
    end

    it "limits rows to max_ply on a what-if fork without leaking the game's next moves" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 *")
      rows = Scoresheet.rows(game, max_ply: 3)
      rows.size.should eq(2)
      rows[1].white_ply.should eq(3)
      rows[1].black_ply.should be_nil
    end

    it "computes scroll offset from the same row mapping, not ply // 2" do
      pgn = %([FEN "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 10"]\n[SetUp "1"]\n\n10... e5 11. Nf3 Nc6 12. Bc4 Nf6 13. O-O Be7 14. Re1 O-O 15. c3 d6 16. d4 exd4 17. Nxd4 Bd7 18. a3 h6 19. h3 Re8 *)
      game = Game.load(pgn)
      window = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 0, nil, engine: "faile")
      begin
        rows = Scoresheet.rows(game)
        mh = window.test_effective_moves_h.to_f32
        pitch = game.clocks.present? ? TIMED_MOVE_ROW_HEIGHT : MOVE_ROW_HEIGHT
        (1..game.size).each do |ply|
          top = (Scoresheet.row_index_for_ply(rows, ply) * pitch).to_f32
          expected = {top - MOVE_IN_VIEW, top + pitch - mh, 0.0_f32}.max.to_f64
          window.test_moves_offset_at(ply).should eq(expected)
        end
      ensure
        window.close
      end
    end
  end

  describe "what-if branch scoresheet rows (#46)" do
    it "places branch moves by branch's own side to move on an odd-ply fork" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 *")
      game.goto(1)
      branch = Game.new(start_fen: game.position.fen)
      ucis = ["d7d5", "g1f3", "g8f6"]
      ucis.each do |uci|
        move = branch.position.from_uci(uci) || raise "legal #{uci}"
        branch.play(move)
      end

      rows = Scoresheet.rows(branch)
      rows.size.should eq(2)
      rows[0].label.should eq("1...")
      rows[0].white_ply.should be_nil
      rows[0].black_ply.should eq(1)
      bp0 = rows[0].black_ply || raise "black ply 1"
      branch.moves[bp0 - 1].should eq("d5")

      rows[1].label.should eq("2.")
      rows[1].white_ply.should eq(2)
      rows[1].black_ply.should eq(3)
      wp1 = rows[1].white_ply || raise "white ply 2"
      bp1 = rows[1].black_ply || raise "black ply 3"
      branch.moves[wp1 - 1].should eq("Nf3")
      branch.moves[bp1 - 1].should eq("Nf6")

      rows.each do |row|
        if wp = row.white_ply
          Review.mover_of(wp, branch.white_moves_first?).should eq(Side::White)
        end
        if bp = row.black_ply
          Review.mover_of(bp, branch.white_moves_first?).should eq(Side::Black)
        end
      end
    end

    it "numbers branch rows from a non-1 FEN fullmove counter" do
      pgn = %([FEN "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 37"]\n[SetUp "1"]\n\n37... e5 38. Nf3 1-0)
      branch = Game.load(pgn)
      rows = Scoresheet.rows(branch)
      rows[0].label.should eq("37...")
      rows[0].black_ply.should eq(1)
      rows[1].label.should eq("38.")
      rows[1].white_ply.should eq(2)
    end

    it "labels the fork point by full move number in where_it_left" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 4. O-O Be7 5. Nc3 d6 *")
      window = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 0, nil, engine: "faile")
      begin
        # Ply 10 is Black's reply on move 5 -> full move 5, not ply 10.
        window.test_where_it_left_at(10).should start_with("from move 5 ")
        window.test_where_it_left_at(10, localized: true).should contain("move 5")
        window.test_where_it_left_at(0).should eq("from the start position")
      ensure
        window.close
      end
    end
  end
end

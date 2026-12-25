require "spec"
require "../src/board"

module Chessclub
  describe Board do
    describe Square do
      it "names squares by file and rank" do
        Square.parse("a1").to_s.should eq("a1")
        Square.parse("h8").to_s.should eq("h8")
        Square.parse("e4").should eq(Square.new(4, 3))
      end

      it "rejects what is not a square" do
        expect_raises(ArgumentError) { Square.parse("e9") }
        expect_raises(ArgumentError) { Square.parse("ie") }
      end
    end

    describe Piece do
      it "reads FEN letters, upper case for white" do
        Piece.from_fen('N').should eq(Piece.new(Side::White, Kind::Knight))
        Piece.from_fen('q').should eq(Piece.new(Side::Black, Kind::Queen))
      end

      it "writes back the letter it read" do
        "PNBRQKpnbrqk".each_char do |letter|
          Piece.from_fen(letter).to_fen.to_s.should eq(letter.to_s)
        end
      end
    end

    describe "#reset" do
      it "starts from the standard position" do
        board = Board.new
        board.piece_at(Square.parse("e1")).should eq(Piece.from_fen('K'))
        board.piece_at(Square.parse("d8")).should eq(Piece.from_fen('q'))
        board.piece_at(Square.parse("e4")).should be_nil
      end

      it "round-trips through FEN" do
        fen = "r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R"
        Board.new(fen).to_fen.should eq(fen)
      end

      it "takes only the piece placement of a full FEN" do
        Board.new("8/8/8/3p4/4P3/8/8/8 w - - 0 1").to_fen.should eq("8/8/8/3p4/4P3/8/8/8")
      end

      it "rejects a placement without eight rows" do
        expect_raises(ArgumentError) { Board.new("8/8/8") }
      end
    end

    describe "#square_at" do
      it "maps a point to its square with white at the bottom" do
        board = Board.new

        board.square_at(5.0_f32, 635.0_f32, 640.0_f32, 640.0_f32).should eq(Square.parse("a1"))
        board.square_at(635.0_f32, 5.0_f32, 640.0_f32, 640.0_f32).should eq(Square.parse("h8"))
        board.square_at(360.0_f32, 360.0_f32, 640.0_f32, 640.0_f32).should eq(Square.parse("e4"))
      end

      it "rotates when flipped: Black's view, h8 at the bottom-left" do
        board = Board.new
        board.flipped = true

        board.square_at(5.0_f32, 635.0_f32, 640.0_f32, 640.0_f32).should eq(Square.parse("h8"))
        board.square_at(635.0_f32, 5.0_f32, 640.0_f32, 640.0_f32).should eq(Square.parse("a1"))
        board.square_at(5.0_f32, 5.0_f32, 640.0_f32, 640.0_f32).should eq(Square.parse("h1"))
        board.square_at(635.0_f32, 635.0_f32, 640.0_f32, 640.0_f32).should eq(Square.parse("a8"))
      end

      it "is nil outside the board" do
        board = Board.new

        board.square_at(-1.0_f32, 10.0_f32, 640.0_f32, 640.0_f32).should be_nil
        board.square_at(10.0_f32, 10.0_f32, 640.0_f32, 100.0_f32).should be_nil
      end
    end
  end
end

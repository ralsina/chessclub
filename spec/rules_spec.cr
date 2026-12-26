require "spec"
require "../src/game"
require "../src/demo"

module Chessclub
  # The notation of the move from one square to another in `position`.
  def self.san_of(position : Position, from : String, to : String, promotion : Kind? = nil) : String
    move = position.move(Square.parse(from), Square.parse(to), promotion).should_not be_nil
    San.of(position, move)
  end

  describe Position do
    it "starts from the standard position" do
      position = Position.new

      position.fen.should eq(Position::START)
      position.side_to_move.should eq(Side::White)
      position.legal_moves.size.should eq(20)
      position.piece_on(Square.parse("b1")).should eq(Piece.from_fen('N'))
      position.piece_on(Square.parse("e4")).should be_nil
    end

    it "rejects what is not a position" do
      expect_raises(ArgumentError) { Position.new("not a fen") }
      expect_raises(ArgumentError) { Position.new("8/8/8/8/8/8/8/8 w - - 0 1") }
    end

    it "plays a move and takes it back" do
      position = Position.new
      move = position.move(Square.parse("e2"), Square.parse("e4")).should_not be_nil

      position.play(move).should be_true
      position.fen.should eq("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1")
      position.side_to_move.should eq(Side::Black)
      position.undo.should be_true
      position.fen.should eq(Position::START)
    end

    it "finds no move where there is none" do
      position = Position.new

      position.move(Square.parse("e2"), Square.parse("e5")).should be_nil
      position.move(Square.parse("e7"), Square.parse("e5")).should be_nil
    end

    it "does not play an illegal move" do
      position = Position.new
      pawn = position.piece_on(Square.parse("e2")).should_not be_nil
      fake = Move.new(Square.parse("e2"), Square.parse("e5"), MoveType::Normal, pawn.kind, nil, nil)

      position.play(fake).should be_false
      position.fen.should eq(Position::START)
    end

    it "does not undo when nothing was played" do
      Position.new.undo.should be_false
    end

    it "names castling by where the king goes" do
      position = Position.new("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")

      kingside = position.move(Square.parse("e1"), Square.parse("g1")).should_not be_nil
      kingside.castling?.should be_true
      position.play(kingside).should be_true
      position.fen.should eq("r3k2r/8/8/8/8/8/8/R4RK1 b kq - 1 1")
    end

    it "finds a promotion, as a queen unless told otherwise" do
      position = Position.new("8/4P3/8/8/8/8/8/k6K w - - 0 1")

      queen = position.move(Square.parse("e7"), Square.parse("e8")).should_not be_nil
      rook = position.move(Square.parse("e7"), Square.parse("e8"), Kind::Rook).should_not be_nil

      queen.promotion.should eq(Kind::Queen)
      rook.promotion.should eq(Kind::Rook)
      position.move(Square.parse("e7"), Square.parse("d8")).should be_nil
    end

    it "knows checkmate" do
      position = Position.new("rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3")

      position.in_check?.should be_true
      position.checkmate?.should be_true
      position.legal_moves.should be_empty
    end

    it "knows stalemate" do
      position = Position.new("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1")

      position.in_check?.should be_false
      position.stalemate?.should be_true
    end
  end

  describe San do
    it "writes pawn moves, captures and promotions" do
      position = Position.new("1n5k/P4ppp/8/8/8/8/5PPP/6K1 w - - 0 1")

      san_of(position, "a7", "a8", Kind::Queen).should eq("a8=Q")
      san_of(position, "a7", "b8", Kind::Knight).should eq("axb8=N")
      san_of(position, "g2", "g3").should eq("g3")
    end

    it "writes an en passant capture as one" do
      position = Position.new("rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1")

      san_of(position, "d4", "e3").should eq("dxe3")
    end

    it "disambiguates pieces by file, rank or square" do
      position = Position.new("1k6/8/8/8/8/8/8/KN3N2 w - - 0 1")

      san_of(position, "b1", "d2").should eq("Nbd2")
      san_of(position, "f1", "d2").should eq("Nfd2")
    end

    it "disambiguates by rank when files do not tell" do
      position = Position.new("k7/8/8/1N6/8/8/8/KN6 w - - 0 1")

      san_of(position, "b1", "c3").should eq("N1c3")
      san_of(position, "b5", "c3").should eq("N5c3")
    end

    it "disambiguates by square when neither file nor rank does" do
      position = Position.new("8/k7/8/8/4Q2Q/8/8/K6Q w - - 0 1")

      san_of(position, "h4", "e1").should eq("Qh4e1")
    end

    it "writes castling and the end of the game" do
      position = Position.new("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")

      san_of(position, "e1", "g1").should eq("O-O")
      san_of(position, "e1", "c1").should eq("O-O-O")
    end

    it "finds the move a token names, with or without its marks" do
      position = Position.new("rnbqkbnr/pppp1ppp/8/4p3/5PP1/8/PPPPP2P/RNBQKBNR b KQkq g3 0 2")

      San.find(position, "Qh4+").should eq(San.find(position, "Qh4"))
      San.find(position, "exf4").should_not be_nil
      San.find(position, "Ke4").should be_nil
    end

    it "finds a move written with more disambiguation than it needs" do
      position = Position.new("rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b KQkq - 1 1")

      move = San.find(position, "Nf6").should_not be_nil
      San.find(position, "Ngf6").should eq(move)
    end

    it "reads castling written with zeros" do
      position = Position.new("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")

      San.find(position, "0-0").should eq(San.find(position, "O-O"))
    end

    it "round-trips every legal move of a position" do
      position = Position.new("1n5k/P4ppp/8/8/8/8/5PPP/6K1 w - - 0 1")

      position.legal_moves.each do |move|
        San.find(position, San.of(position, move)).should eq(move)
      end
    end
  end

  describe Pgn do
    it "reads the headers and the move tokens of a game" do
      parsed = Pgn.parse(DEMO_PGN)

      parsed.headers["White"].should eq("Adolf Anderssen")
      parsed.headers["Result"].should eq("1-0")
      parsed.moves.size.should eq(45)
      parsed.moves.first(6).should eq(["e4", "e5", "f4", "exf4", "Bc4", "Qh4+"])
      parsed.moves.last.should eq("Be7#")
    end

    it "drops comments, variations, numbers, glyphs and the result" do
      movetext = "1. e4 {[%clk 0:03:00]} e5 (1... c5 2. Nf3 (2. c3)) 2. Nf3 $1 Nc6; a remark\n3. Bb5 a6 1/2-1/2"

      Pgn.tokens(movetext)[0].should eq(["e4", "e5", "Nf3", "Nc6", "Bb5", "a6"])
    end

    it "takes a move written after its number without a space" do
      Pgn.tokens("1.e4 e5 2.Nf3 2...Nc6 *")[0].should eq(["e4", "e5", "Nf3", "Nc6"])
    end

    it "keeps the clock each move left the mover with" do
      parsed = Pgn.parse(%([Event "Live"]\n\n1. e4 {[%clk 0:03:00.1]} e5 {[%clk 0:02:57]} 2. Qh5 1-0))
      parsed.moves.should eq(["e4", "e5", "Qh5"])
      parsed.clocks[0].should eq(180.1)
      parsed.clocks[1].should eq(177.0)
      parsed.clocks[2].should be_nil
    end

    it "knows how a timeout game ended" do
      game = Game.load("[Termination \"ralsina won on time\"]\n[Result \"1-0\"]\n\n1. e4 e5 1-0")
      game.goto(game.size)
      game.outcome.should eq("ralsina won on time")
    end

    it "falls back to the result when the termination is generic" do
      game = Game.load("[Termination \"Normal\"]\n[Result \"0-1\"]\n\n1. e4 e5 0-1")
      game.goto(game.size)
      game.outcome.should eq("Black wins")
    end

    it "knows a resignation from chess.com's wording" do
      game = Game.load("[Termination \"Bencornus resigned\"]\n[Result \"1-0\"]\n\n1. e4 e5 1-0")
      game.goto(game.size)
      game.outcome.should eq("Bencornus resigned")
    end

    it "names the opening from lichess-style headers" do
      headers = %([Opening "Scandinavian Defense"]\n[Variation "Modern Variation"]\n[ECO "B01"]\n)
      game = Game.load(headers + "\n1. e4 d5 2. exd5 Qxd5 1-0")

      game.opening_label.should eq("B01 · Scandinavian Defense, Modern Variation")
    end

    it "names the opening from chess.com's ECOUrl slug" do
      headers = %([ECO "C46"]\n[ECOUrl "https://www.chess.com/openings/Three-Knights-Opening-3...Bc5"]\n)
      game = Game.load(headers + "\n1. e4 e5 2. Nf3 Nc6 3. Nc3 Bc5 1-0")

      game.opening_label.should eq("C46 · Three Knights Opening 3...Bc5")
    end

    it "has no opening to name when the headers say nothing" do
      game = Game.load("[White \"A\"]\n\n1. e4 e5 1-0")

      game.opening_label.should be_nil
    end

    it "reads only the first game of a file" do
      parsed = Pgn.parse("[White \"A\"]\n\n[Result \"1-0\"]\n\n1. e4 1-0\n\n[White \"B\"]\n[Result \"0-1\"]\n\n1. d4 0-1")

      parsed.headers.should eq({"White" => "A", "Result" => "1-0"})
      parsed.moves.should eq(["e4"])
    end
  end

  describe Game do
    it "names the time control the way the player would" do
      quick = Game.load(%([TimeControl "180+2"]\n\n1. e4 1-0))
      quick.time_control_label.should eq("3+2 blitz")

      daily = Game.load(%([TimeControl "1/259200"]\n\n1. e4 1-0))
      daily.time_control_label.should eq("daily")
      # No increment, no clock, no idea: the first is a label, the rest
      # are placeholders and earn no badge.
      plain = Game.load(%([TimeControl "600"]\n\n1. e4 e5 1/2-1/2))
      (plain.time_control_label || raise "a label").starts_with?("10+0 ").should be_true
      Game.load(%([TimeControl "-"]\n\n1. e4 e5 *)).time_control_label.should be_nil
      Game.load(%([TimeControl "?"]\n\n1. e4 e5 *)).time_control_label.should be_nil
    end

    it "loads a game and steps through it" do
      game = Game.load(DEMO_PGN)

      game.white.should eq("Adolf Anderssen")
      game.black.should eq("Lionel Kieseritzky")
      game.size.should eq(45)
      game.ply.should eq(0)
      game.position.fen.should eq(Position::START)
      game.last_move.should be_nil

      game.forward(4)
      game.ply.should eq(4)
      game.last_move.try(&.from.to_s).should eq("e5")
      game.position.piece_on(Square.parse("f4")).should eq(Piece.from_fen('p'))

      game.goto(45)
      game.ply.should eq(45)
      game.position.checkmate?.should be_true
      game.outcome.should eq("White wins by checkmate")

      game.back(45)
      game.ply.should eq(0)
      game.position.fen.should eq(Position::START)
    end

    it "loads a game from a position other than the start" do
      pgn = "[SetUp \"1\"]\n[FEN \"8/4P3/8/8/8/8/8/k6K w - - 0 1\"]\n\n1. e8=Q 1-0"

      game = Game.load(pgn)
      game.to_end

      game.position.piece_on(Square.parse("e8")).should eq(Piece.from_fen('Q'))
    end

    it "names the move that cannot be played" do
      expect_raises(Game::InvalidMove, /move 3 \(Ke3\)/) do
        Game.load("1. e4 e5 2. Ke3")
      end
    end

    it "plays a move at the end, replacing the rest of the game" do
      game = Game.load(DEMO_PGN)
      game.goto(1)
      move = game.position.move(Square.parse("e7"), Square.parse("e5")).should_not be_nil

      game.play(move).should eq("e5")

      game.ply.should eq(2)
      game.size.should eq(2)
      game.moves.should eq(["e4", "e5"])
    end

    it "does not play a move that is not legal" do
      game = Game.load("1. e4 e5 *")
      game.to_end
      fake = Move.new(Square.parse("e1"), Square.parse("e5"), MoveType::Normal, Kind::King, nil, nil)

      game.play(fake).should be_nil
      game.size.should eq(2)
    end
  end
end

module Chessclub
  describe Pgn do
    it "reads the escapes of a header" do
      parsed = Pgn.parse(<<-'PGN')
        [Site "A \"room\", line one\nline two"]

        1. e4 *
        PGN

      parsed.headers["Site"].should eq("A \"room\", line one\nline two")
    end
  end
end

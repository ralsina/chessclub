require "spec"
require "../src/chessclub"

module Chessclub
  module ThreatFixtures
    def self.move_in(fen : String, from : String, to : String) : {Position, Move}
      pos = Position.new(fen)
      move = pos.move(Square.parse(from), Square.parse(to)) || raise "no legal move #{from}->#{to} in #{fen}"
      {pos, move}
    end
  end

  describe Threats do
    it "points from a pawn to a queen it newly attacks" do
      before, move = ThreatFixtures.move_in("6k1/8/5q2/8/4P3/8/8/6K1 w - - 0 1", "e4", "e5")
      arrows = Threats.created(before, move)
      arrows.should eq([{Square.parse("e5"), Square.parse("f6")}])
    end

    it "draws both arrows of a knight fork between a queen and a rook" do
      before, move = ThreatFixtures.move_in("r6k/8/4q3/1N6/8/8/8/7K w - - 0 1", "b5", "c7")
      arrows = Threats.created(before, move)
      arrows.size.should eq(2)
      arrows.to_set.should eq(Set{
        {Square.parse("c7"), Square.parse("e6")},
        {Square.parse("c7"), Square.parse("a8")},
      })
    end

    it "detects a discovered rook attack when a knight vacates the file" do
      before, move = ThreatFixtures.move_in("4q2k/8/8/8/4N3/8/8/4R2K w - - 0 1", "e4", "g5")
      arrows = Threats.created(before, move)
      arrows.should eq([{Square.parse("e1"), Square.parse("e8")}])
    end

    it "draws nothing for quiet development or already-existing attacks" do
      before, move = ThreatFixtures.move_in(Position::START, "b1", "c3")
      Threats.created(before, move).should be_empty
    end

    it "never draws a threat a pinned piece is not legally allowed to make" do
      before, move = ThreatFixtures.move_in("3r3k/8/8/8/7q/8/3R4/3K4 w - - 0 1", "d2", "d4")
      Threats.created(before, move).should be_empty
    end

    it "draws nothing while the enemy king is in check" do
      # White knight hops to f7 giving check on Black king h8? Use bishop check:
      # Bishop from b1 to g6+? Build simple check by rook: rook e1 to e7? Use Qh5xf7# style check:
      # White queen on d1 to d8? Use queen h5 to f7 check on king e8? Simplest: queen h5 to e5+ checking king e8.
      before, move = ThreatFixtures.move_in("3k4/8/8/8/8/8/8/R3K3 w - - 0 1", "a1", "d1")
      after = Position.new(before.fen)
      after.play(move)
      after.in_check?.should be_true
      Threats.created(before, move).should be_empty
    end

    it "draws a mating-threat arrow only when Qxf7 is genuinely mate (Bc4 defends f7)" do
      setup = Game.load("1. e4 e5 2. Bc4 Nc6 1-0")
      setup.goto(4)
      before = Position.new(setup.position.fen)
      move = before.move(Square.parse("d1"), Square.parse("h5")) || raise "Qh5 legal"
      Threats.created(before, move).should contain({Square.parse("h5"), Square.parse("f7")})

      # Without bishop on c4, Kxf7 escapes: Qh5 does NOT threaten mate on f7.
      bare, bare_move = ThreatFixtures.move_in("rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2", "d1", "h5")
      Threats.created(bare, bare_move).should_not contain({Square.parse("h5"), Square.parse("f7")})
    end

    it "caps arrows at MAX_ARROWS even when a queen forks three rooks" do
      before, move = ThreatFixtures.move_in("3r4/7k/8/8/r6r/8/1Q6/6K1 w - - 0 1", "b2", "d4")
      arrows = Threats.created(before, move)
      arrows.size.should eq(Threats::MAX_ARROWS)
    end
  end

  class Window
    def test_threat_arrows_at(ply : Int32) : Array(Tuple(Square, Square))
      @game.goto(ply)
      review_threat_arrows(BoardState.of(@game))
    end
  end

  describe "Threat arrows in review state and window" do
    it "BoardState records the FEN before the last move" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 1-0")
      game.goto(2)
      state = BoardState.of(game)
      state.previous_fen.should_not be_nil
      prev = Position.new(state.previous_fen || raise "expected fen")
      prev.piece_on(Square.parse("e7")).try(&.side).should eq(Side::Black)
      prev.piece_on(Square.parse("e5")).should be_nil
      state.last_move.try(&.from).should eq(Square.parse("e7"))
      game.goto(0)
      BoardState.of(game).previous_fen.should be_nil
    end

    it "Window always computes threat arrows for the cursor position" do
      game = Game.load("1. e4 e5 2. Bc4 Nc6 3. Qh5 a6 1-0")
      window = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 0, nil)
      begin
        # Ply 5 is 3. Qh5: with bishop on c4 it threatens Qxf7# mate on f7.
        window.test_threat_arrows_at(5).should eq([{Square.parse("h5"), Square.parse("f7")}])
        window.test_threat_arrows_at(0).should be_empty
      ensure
        window.close
      end
    end
  end
end

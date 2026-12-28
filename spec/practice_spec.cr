require "spec"
require "../src/chessclub"

module Chessclub
  # The fake engine, standing in for Stockfish: from the positions the
  # Scholar's Mate goes through, its best lines are the game's own
  # moves. The helpers the practice specs drive the screen through.
  module PracticeFixtures
    def self.engine_stub : String
      python = Process.find_executable("python3") || Process.find_executable("python")
      "#{python} #{File.join(__DIR__, "fake_engine.py")}"
    end

    # Seeded: the opponent wanders among its good moves, but the same
    # way on every run.
    def self.screen : PracticeScreen
      PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "auto", "ralsina", seed: 42)
    end

    def self.drive(sut : PracticeScreen) : Nil
      5000.times do
        sut.take_engine_turn
        break unless sut.waiting?

        sleep 1.millisecond
      end
      sut.waiting?.should be_false
    end

    def self.click(sut : PracticeScreen, from : String, to : String) : Nil
      sut.click(Square.parse(from))
      sut.click(Square.parse(to))
    end
  end

  describe PracticeScreen do
    it "plays a clicked move and the engine answers" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub

      begin
        sut = PracticeFixtures.screen
        PracticeFixtures.click(sut, "e2", "e4")
        sut.game.moves.first?.should eq("e4")
        PracticeFixtures.drive(sut)
        # The fake engine's answer from the position after 1. e4: one
        # of its good ones, with the player's move in front.
        sut.game.moves.size.should eq(2)
        sut.game.moves.first.should eq("e4")
        sut.game.ply.should eq(2)
      ensure
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "plays an Italian trio and hands the PGN back" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub

      begin
        sut = PracticeFixtures.screen
        PracticeFixtures.click(sut, "e2", "e4")
        PracticeFixtures.drive(sut)
        PracticeFixtures.click(sut, "d1", "h5")
        PracticeFixtures.drive(sut)
        PracticeFixtures.click(sut, "f1", "c4")
        PracticeFixtures.drive(sut)
        # Whatever the engine answered, the game is the player's — its
        # three moves on the odd plies — and the PGN carries it whole.
        sut.game.moves.size.should eq(6)
        sut.game.moves.each_slice(2).map(&.first).to_a.should eq(["e4", "Qh5", "Bc4"])

        pgn = sut.to_pgn
        pgn.should contain("[White \"ralsina\"]")
        pgn.should contain("#{sut.game.moves.last} *")
        back = Game.load(pgn)
        back.moves.should eq(sut.game.moves)
      ensure
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "undoes the engine's answer and the player's move" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub

      begin
        sut = PracticeFixtures.screen
        PracticeFixtures.click(sut, "e2", "e4")
        PracticeFixtures.drive(sut)
        sut.game.ply.should eq(2)

        sut.undo
        # The cursor went home: the next move truncates, not appends.
        sut.game.ply.should eq(0)
        PracticeFixtures.click(sut, "e2", "e4")
        PracticeFixtures.drive(sut)
        sut.game.ply.should eq(2)
        sut.game.moves.should eq(["e4", "e5"])
      ensure
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "tells the opponent whose move was just played" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub

      begin
        sut = PracticeFixtures.screen
        # Playing White, the player faces an opponent on Black.
        sut.opponent_context.should contain("You play Black and the human ralsina plays White")
        sut.opponent_context.should contain("Nothing has been played yet; it is the human's move")

        PracticeFixtures.click(sut, "e2", "e4")
        PracticeFixtures.drive(sut)
        context = sut.opponent_context
        context.should contain("Moves so far: 1. e4 e5")
        context.should contain("Just played: your move 1...e5")
        context.should contain("It is now the human's turn")
      ensure
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "records a resignation in the headers and the PGN" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub

      begin
        sut = PracticeFixtures.screen
        PracticeFixtures.click(sut, "e2", "e4")
        PracticeFixtures.drive(sut)
        sut.resign

        sut.to_pgn.should contain("[Termination \"ralsina resigned\"]")
        sut.to_pgn.should contain("[Result \"0-1\"]")
        Game.load(sut.to_pgn).outcome.should eq("ralsina resigned")
      ensure
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "does not let the engine answer a resignation" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub

      begin
        sut = PracticeFixtures.screen
        PracticeFixtures.click(sut, "e2", "e4")
        # The engine is thinking its answer when the player resigns.
        sut.resign
        sut.take_engine_turn
        # The answer never lands: the game is over, and it is still the
        # resignation that ended it.
        sut.game.moves.size.should eq(1)
        sut.over_message.should eq(Lang.t("You resigned"))
        sut.waiting?.should be_false
      ensure
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "ends the game when the engine dies, instead of the app" do
      # A command that exists and exits at once: the engine is dead the
      # moment it is asked.
      ENV["CHESSCLUB_STOCKFISH"] = "false"

      begin
        # "stockfish" rather than "auto": under "auto" a Stockfish that
        # fails to start legitimately falls back to faile (which then
        # plays fine), whereas here we test an engine dying in a game.
        sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "stockfish", "ralsina", seed: 42)
        PracticeFixtures.click(sut, "e2", "e4")
        # The engine is asked, dies, and the app is told: the failure is
        # noticed as the frames keep coming.
        200.times do
          sut.take_engine_turn
          break if sut.over_message
          sleep 10.milliseconds
        end
        sut.over_message.should_not be_nil
        sut.waiting?.should be_false
      ensure
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "keeps the delay before the engine's move, and plays it after" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub

      begin
        sut = PracticeFixtures.screen
        PracticeFixtures.click(sut, "e2", "e4")
        # The answer is found but held for the delay: the engine still
        # owes its move.
        200.times do
          sut.take_engine_turn
          break if sut.holding?
          sleep 10.milliseconds
        end
        sut.holding?.should be_true
        sut.waiting?.should be_true
        sut.game.moves.size.should eq(1)

        # After the delay it lands.
        sleep 600.milliseconds
        sut.take_engine_turn
        sut.waiting?.should be_false
        sut.game.moves.size.should eq(2)
      ensure
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "animates the undo of the opening pair" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub

      begin
        sut = PracticeFixtures.screen
        PracticeFixtures.click(sut, "e2", "e4")
        PracticeFixtures.drive(sut)
        sut.game.ply.should eq(2)

        sut.undo
        sut.game.ply.should eq(0)
        # The first pair is undone with the move flying back, not
        # snapping away.
        sut.flying?.should be_true
      ensure
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "opens for Black with the engine to move" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub

      begin
        sut = PracticeFixtures.screen
        sut.play_as(Side::Black)
        PracticeFixtures.drive(sut)
        # The engine opened the game; it is the player's turn now.
        sut.game.moves.size.should eq(1)
        sut.game.position.side_to_move.should eq(Side::Black)
      ensure
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end
  end
end

module Chessclub
  class PracticeScreen
    def test_remark_prompt : String?
      @remark_prompt
    end

    def test_seed_remark(text : String?) : Nil
      @remark_prompt = text
    end
  end

  describe "practice remark attribution" do
    it "records whose move a remark is about at play time, and gives resignation its own prompt" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub
      sut = PracticeFixtures.screen
      begin
        PracticeFixtures.click(sut, "e2", "e4")
        # The human's own move is described to the opponent as the human's.
        (sut.test_remark_prompt || raise "no prompt").should contain("The human just played e4")

        PracticeFixtures.drive(sut)
        last_san = sut.game.moves.last
        # After the engine's reply it is White's turn (`side_to_move` ==
        # White for a White player) — the exact state where resign used
        # to misattribute the human's last move to the opponent.
        sut.game.position.side_to_move.should eq(Side::White)
        prompt = sut.test_remark_prompt || raise "no engine-move prompt"
        prompt.should contain("Your move #{last_san}")
        prompt.should contain("why you played it")

        sut.resign
        sut.test_remark_prompt.should eq(PracticeScreen::RESIGN_REMARK_QUESTION)
        (sut.test_remark_prompt || raise "no resign prompt").should_not contain("why you played it")
      ensure
        sut.close
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "drops an unspoken pending remark when a pair is undone" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub
      sut = PracticeFixtures.screen
      begin
        PracticeFixtures.click(sut, "e2", "e4")
        PracticeFixtures.drive(sut)
        sut.test_seed_remark("stale remark about undone move")
        sut.undo
        sut.game.size.should eq(0)
        sut.test_remark_prompt.should be_nil
      ensure
        sut.close
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end
  end
end

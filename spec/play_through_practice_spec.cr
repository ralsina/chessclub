require "spec"
require "../src/chessclub"

module Chessclub
  # Drives both the opponent's engine turns and the one-shot scenario
  # coach evaluations without opening a window.
  module ScenarioDrive
    def self.pump(sut : PracticeScreen) : Nil
      5000.times do
        sut.take_engine_turn
        sut.poll_scenario_coach
        break unless sut.waiting? || sut.scenario_scoring?

        sleep 1.millisecond
      end
      sut.waiting?.should be_false
      sut.scenario_scoring?.should be_false
    end

    def self.click_uci(sut : PracticeScreen, uci : String) : Nil
      move = sut.game.position.from_uci(uci) || raise "not legal in scenario position: #{uci}"
      sut.click(move.from)
      sut.click(move.to)
    end

    def self.before_fen : String
      game = Game.load("1. e4 e5 2. Nf3 Nc6")
      game.goto(game.size)
      game.position.fen
    end

    def self.after_fen : String
      game = Game.load("1. e4 e5 2. Nf3 Nc6 3. Na3")
      game.goto(game.size)
      game.position.fen
    end

    def self.scenario(start_point : PlayThrough::StartPoint = PlayThrough::StartPoint::Before) : PlayThrough::Scenario
      strength = PlayThrough.default_strength(1450, 1300)
      source = PlayThrough::Source.new(before_fen, after_fen, Side::White, 0.40, -1.90,
        "Na3", "blunder", "ralsina", "RealOpponent", 1450, 1300)
      PlayThrough.build_scenario(source, start_point, strength) || raise "scenario did not build"
    end
  end

  describe "PracticeScreen scenario play-through" do
    it "starts from the scenario FEN with the requested target Elo and headers" do
      scenario = ScenarioDrive.scenario
      sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "stockfish", "ralsina", seed: 7, scenario: scenario)

      sut.scenario?.should be_true
      sut.game.start_fen.should eq(scenario.fen)
      sut.game.position.fen.should eq(scenario.fen)
      sut.game.moves.should be_empty
      sut.target_elo.should eq(1450)
      sut.game.headers["White"].should eq("ralsina")
      sut.game.headers["Black"].should eq("RealOpponent")
      sut.opponent_context.should contain("Play-through from a custom starting position")
      sut.opponent_context.should contain("You play Black and the human ralsina plays White")
    ensure
      sut.try(&.close)
    end

    it "scores a good key move as found and stops cleanly with cursor-independent PGN" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub
      begin
        scenario = ScenarioDrive.scenario
        sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "stockfish", "ralsina", seed: 7, scenario: scenario)

        ScenarioDrive.click_uci(sut, "d2d4")
        ScenarioDrive.pump(sut)
        sut.game.moves.size.should be >= 2

        sut.finish_scenario
        ScenarioDrive.pump(sut)
        sut.scenario_finished?.should be_true

        summary = sut.scenario_summary || raise "expected a scenario summary"
        summary.key_move_fixed.should be_true
        loss = summary.key_move_loss || raise "expected key move loss"
        loss.should be_close(0.02, 0.01)
        summary.redeemed.should be_true
        summary.lines.join("\n").should contain("Redeemed!")

        # Browse backward, then export: PGN must still hold the whole line.
        sut.game.goto(1)
        pgn = sut.to_pgn
        pgn.should contain(%([SetUp "1"]))
        pgn.should contain(%([FEN "#{scenario.fen}"]))
        pgn.should contain(%([Result "*"]))
        back = Game.load(pgn)
        back.goto(back.size)
        sut.game.goto(sut.game.size)
        back.position.fen.should eq(sut.game.position.fen)
        back.moves.should eq(sut.game.moves)
      ensure
        sut.try(&.close)
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "does not call a poor key move redeemed even when the position is not lost" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub
      begin
        scenario = ScenarioDrive.scenario
        sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "stockfish", "ralsina", seed: 7, scenario: scenario)

        ScenarioDrive.click_uci(sut, "b1a3")
        ScenarioDrive.pump(sut)
        sut.finish_scenario
        ScenarioDrive.pump(sut)

        summary = sut.scenario_summary || raise "expected a scenario summary"
        summary.key_move_fixed.should be_false
        loss = summary.key_move_loss || raise "expected key move loss"
        loss.should be_close(2.30, 0.01)
        summary.redeemed.should be_false
      ensure
        sut.try(&.close)
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "locks clicks, undo and resign after an early scenario end until restarted" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub
      begin
        scenario = ScenarioDrive.scenario
        sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "stockfish", "ralsina", seed: 7, scenario: scenario)
        ScenarioDrive.click_uci(sut, "d2d4")
        ScenarioDrive.pump(sut)
        sut.finish_scenario
        ScenarioDrive.pump(sut)
        sut.scenario_finished?.should be_true

        moves_after_finish = sut.game.moves.dup
        # Try to move a piece on the human's side, undo, or resign: none may change the game.
        ScenarioDrive.click_uci(sut, "e7e6") rescue nil
        if legal = sut.game.position.legal_moves.find { |move| move.from.rank == 1 }
          sut.click(legal.from)
          sut.click(legal.to)
        end
        sut.undo
        sut.resign

        sut.game.moves.should eq(moves_after_finish)
        sut.over_message.should be_nil
        sut.scenario_summary.should_not be_nil

        # Restart unlocks play again on the same starting FEN.
        sut.restart_scenario
        sut.scenario_finished?.should be_false
        sut.game.start_fen.should eq(scenario.fen)
        sut.game.moves.should be_empty
      ensure
        sut.try(&.close)
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "starts after-mistake scenarios with the bot to move and scores the player's fight-back" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub
      begin
        scenario = ScenarioDrive.scenario(PlayThrough::StartPoint::After)
        sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "stockfish", "ralsina", seed: 7, scenario: scenario)

        # Bot is Black and starts automatically on creation of an After scenario.
        ScenarioDrive.pump(sut)
        sut.game.moves.size.should eq(1)
        sut.game.position.side_to_move.should eq(Side::White)

        # Human makes their first legal move, then ends and scores.
        first_legal = sut.game.position.legal_moves.first || raise "no legal move"
        sut.click(first_legal.from)
        sut.click(first_legal.to)
        ScenarioDrive.pump(sut)
        sut.finish_scenario
        ScenarioDrive.pump(sut)

        summary = sut.scenario_summary || raise "expected a scenario summary"
        summary.key_move_fixed.should be_nil
        summary.first_move_san.should eq(sut.game.moves[1])
      ensure
        sut.try(&.close)
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "restarts a scenario to its own starting FEN and clears prior scoring state" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub
      begin
        scenario = ScenarioDrive.scenario(PlayThrough::StartPoint::After)
        sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "stockfish", "ralsina", seed: 7, scenario: scenario)
        ScenarioDrive.pump(sut)
        sut.game.moves.size.should eq(1)

        sut.restart_scenario
        # Restart puts Black's engine to move again; until driven, summary is cleared.
        sut.scenario_finished?.should be_false
        sut.scenario_summary.should be_nil
        sut.game.start_fen.should eq(scenario.fen)
        ScenarioDrive.pump(sut)
        sut.game.moves.size.should eq(1)
      ensure
        sut.try(&.close)
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end

    it "derives a checkmate result header from the board on natural scenario end" do
      ENV["CHESSCLUB_STOCKFISH"] = PracticeFixtures.engine_stub
      begin
        # Position after 1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 — White mates with Qxf7#.
        setup = Game.load("1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6")
        setup.goto(setup.size)
        scenario = PlayThrough::Scenario.new(setup.position.fen, Side::White, 1400,
          PlayThrough::Goal::Convert, 2.0, "Nf6", "blunder", true, "ralsina", "RealOpponent")
        sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "stockfish", "ralsina", seed: 7, scenario: scenario)

        ScenarioDrive.click_uci(sut, "h5f7")
        sut.game.position.checkmate?.should be_true
        sut.scenario_finished?.should be_true
        ScenarioDrive.pump(sut)

        pgn = sut.to_pgn
        pgn.should contain(%([Result "1-0"]))
        back = Game.load(pgn)
        back.goto(back.size)
        back.position.checkmate?.should be_true
      ensure
        sut.try(&.close)
        ENV["CHESSCLUB_STOCKFISH"] = nil
      end
    end
  end
end

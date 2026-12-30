require "spec"
require "../src/play_through"

module Chessclub
  describe PlayThrough do
    before_each { Lang.code = "en" }

    it "translates all play-through UI strings in every supported language" do
      keys = [
        "Convert: you were %{eval} here — turn it into a win.",
        "Fight back: you were %{eval} — hold the draw or turn it around.",
        "Outplay: find a better plan than in the game (position %{eval}).",
        "Before my mistake", "After my mistake",
        "Opponent (~%{elo})", "Your level (~%{elo})",
        "Same as the real opponent (~%{elo})", "Your usual level (~%{elo})", "Target Elo ~%{elo}",
        "First move: you played %{san}.", "Key move: you found a good move (%{san}).",
        "Key move: still off (%{san}, %{loss} pawns worse).",
        "Won", "Lost", "Stopped early", "Play-through ended",
        "Outcome: %{result} (position %{eval} for you).", "Outcome: %{result}.",
        "Redeemed! You handled the position better than in the game.",
        "Not redeemed yet — you can replay this position to try again.",
        "Your move notes appear in the bubble above. Ask here about any move or plan.",
        "Ask the coach…",
        "Notes are for your move; ask questions below anytime.",
        "Restart position", "Opponent target: %{strength}", "In the game you played %{san}.",
        "End & score", "Comfortably ahead — you can end and score this now.",
        "Play-through: redeemed!", "Play-through: tried, not redeemed yet",
        "Play through…", "Play through this position",
        "Play out from this position against an opponent of the chosen level. It answers fresh, not with the game's script.",
        "Opponent strength", "Start play-through",
        "Question queued — sending as soon as the coach finishes…",
        "You played %{san} (position %{eval} for you).", "You played %{san}.",
        "Play your move — coach notes appear here as you play.", "Score for you: %{eval}",
        "Coach notes: on", "Coach notes: off",
      ]
      Lang::DICTIONARIES.each do |code, dictionary|
        keys.each do |key|
          dictionary.has_key?(key).should be_true, "#{code} is missing #{key}"
        end
      end
    end

    describe "opponent strength options" do
      it "offers real-opponent, typical, preset, and full options when Elos are known" do
        options = PlayThrough.strength_options(1520, 1380)
        options.map(&.kind).should eq([:real_opponent, :typical, :elo, :elo, :elo, :elo, :elo, :full])
        options.first.label(1520, 1380).should eq("Opponent (~1520)")
        options[1].label(1520, 1380).should eq("Your level (~1380)")
        options.last.label(1520, 1380).should eq("Full strength")
        PlayThrough.default_strength(1520, 1380).kind.should eq(:real_opponent)
        PlayThrough.default_strength_index(options, 1520, 1380).should eq(0)
      end

      it "offers typical and presets when the opponent Elo is missing, and presets when neither is known" do
        options = PlayThrough.strength_options(nil, 1372)
        options.map(&.kind).should eq([:typical, :elo, :elo, :elo, :elo, :elo, :full])
        PlayThrough.default_strength(nil, 1372).kind.should eq(:typical)
        PlayThrough.default_strength(nil, 1372).resolved_elo(nil, 1372).should eq(1372)

        no_elos = PlayThrough.strength_options(nil, nil)
        no_elos.first.kind.should eq(:elo)
        PlayThrough.default_strength(nil, nil).resolved_elo(nil, nil).should eq(1400)
      end

      it "resolves choices to target Elo values, with nil meaning full strength" do
        real = PlayThrough::StrengthOption.new(:real_opponent, nil)
        typical = PlayThrough::StrengthOption.new(:typical, nil)
        preset = PlayThrough::StrengthOption.new(:elo, 1100)
        full = PlayThrough::StrengthOption.new(:full, nil)

        real.resolved_elo(1640, 1400).should eq(1640)
        real.resolved_elo(nil, 1400).should eq(1400)
        real.resolved_elo(nil, nil).should eq(PlayThrough::FALLBACK_ELO)
        typical.resolved_elo(1640, 1390).should eq(1390)
        preset.resolved_elo(1640, 1390).should eq(1100)
        full.resolved_elo(1640, 1390).should be_nil
      end

      it "ignores implausible Elo values in headers and computes opponent Elo for the right side" do
        headers = {"WhiteElo" => "1410", "BlackElo" => "?"}
        PlayThrough.opponent_elo_for(headers, Side::White).should be_nil
        PlayThrough.opponent_elo_for(headers, Side::Black).should eq(1410)
        headers["BlackElo"] = "1585"
        PlayThrough.opponent_elo_for(headers, Side::White).should eq(1585)

        PlayThrough.plausible_elo(3).should be_nil
        PlayThrough.plausible_elo(99999).should be_nil
      end

      it "computes a player's typical Elo from the median of their rated headers" do
        summaries = [
          Summary.new("u1", "ralsina", "a", "win", "loss", "blitz", true, 1_i64, "[WhiteElo \"1300\"]\n\n1-0"),
          Summary.new("u2", "ralsina", "b", "win", "loss", "blitz", true, 2_i64, "[WhiteElo \"1420\"]\n\n1-0"),
          Summary.new("u3", "c", "ralsina", "loss", "win", "blitz", true, 3_i64, "[BlackElo \"1410\"]\n\n1-0"),
          Summary.new("u4", "d", "ralsina", "loss", "win", "blitz", true, 4_i64, "[BlackElo \"?\"]\n\n1-0"),
        ]
        # Elos present for ralsina: 1300, 1420, 1410 -> median 1410 -> 1400.
        PlayThrough.typical_user_elo(summaries, "ralsina").should eq(1400)
        PlayThrough.typical_user_elo([] of Summary, "ralsina").should be_nil
      end
    end

    describe "goals and starting points" do
      it "derives goals from the pre-blunder score band" do
        PlayThrough.goal_for(2.4).should eq(PlayThrough::Goal::Convert)
        PlayThrough.goal_for(PlayThrough::CONVERT_FROM).should eq(PlayThrough::Goal::Convert)
        PlayThrough.goal_for(0.3).should eq(PlayThrough::Goal::Outplay)
        PlayThrough.goal_for(nil).should eq(PlayThrough::Goal::Outplay)
        PlayThrough.goal_for(-1.5).should eq(PlayThrough::Goal::Defend)
        PlayThrough.goal_for(-3.2).should eq(PlayThrough::Goal::Defend)
      end

      it "computes the after-mistake FEN on a fresh position without touching shared game state" do
        game = Game.load("1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6")
        game.goto(5)
        before_fen = game.position.fen
        after_fen = PlayThrough.after_mistake_fen(before_fen, "Nf6")
        after_fen.should_not be_nil
        position = Position.new(after_fen || Position::START)
        position.side_to_move.should eq(Side::White)
        position.piece_on(Square.parse("f6")).should eq(Piece.new(Side::Black, Kind::Knight))
        PlayThrough.after_mistake_fen(before_fen, "Qxf7#").should be_nil
      end

      it "builds scenarios for before and after the blunder with matching baseline and key-move mode" do
        strength = PlayThrough::StrengthOption.new(:real_opponent, nil)
        source = PlayThrough::Source.new("fen-before", "fen-after", Side::Black, 1.2, -2.5,
          "Nf6", "blunder", "Ana", "Ben", 1500, 1300)
        before = PlayThrough.build_scenario(source, PlayThrough::StartPoint::Before, strength)
        before.should_not be_nil
        if built = before
          built.fen.should eq("fen-before")
          built.target_elo.should eq(1500)
          built.baseline_pawns.should eq(1.2)
          built.goal.should eq(PlayThrough::Goal::Outplay)
          built.key_move_mode.should be_true
          built.human_name.should eq("Ben")
          built.side.should eq(Side::Black)
        end

        after = PlayThrough.build_scenario(source, PlayThrough::StartPoint::After, strength)
        after.should_not be_nil
        if built = after
          built.fen.should eq("fen-after")
          built.baseline_pawns.should eq(-2.5)
          built.goal.should eq(PlayThrough::Goal::Defend)
          built.key_move_mode.should be_false
        end

        no_after = PlayThrough::Source.new("fen-before", nil, Side::Black, 1.2, -2.5,
          "Nf6", "blunder", "Ana", "Ben", 1500, 1300)
        PlayThrough.build_scenario(no_after, PlayThrough::StartPoint::After, strength).should be_nil
      end
    end

    describe "outcome evaluation" do
      it "treats alternative first moves within half a pawn as finding the key idea" do
        scenario = PlayThrough::Scenario.new(Position::START, Side::White, 1400,
          PlayThrough::Goal::Convert, 2.0, "f3", "blunder", true, "Me", "Bot")

        good = PlayThrough.evaluate(scenario, "Nf3", 1.65, "1-0", 5.0)
        good.key_move_fixed.should be_true
        loss = good.key_move_loss || raise "expected key move loss"
        loss.should be_close(0.35, 0.0001)
        good.redeemed.should be_true

        bad = PlayThrough.evaluate(scenario, "Qh5", 0.2, "1-0", 5.0)
        bad.key_move_fixed.should be_false
        bad.redeemed.should be_false
      end

      it "requires a win to redeem a Convert goal and accepts a draw for Outplay or Defend" do
        convert = PlayThrough::Scenario.new(Position::START, Side::White, 1400,
          PlayThrough::Goal::Convert, 2.0, "f3", "mistake", true, "Me", "Bot")
        draw = PlayThrough.evaluate(convert, "Nf3", 1.95, "1/2-1/2", 1.0)
        draw.redeemed.should be_false
        win = PlayThrough.evaluate(convert, "Nf3", 1.95, "1-0", 5.0)
        win.redeemed.should be_true

        defend = PlayThrough::Scenario.new(Position::START, Side::Black, 1400,
          PlayThrough::Goal::Defend, -2.4, "f3", "mistake", true, "Bot", "Me")
        draw_hold = PlayThrough.evaluate(defend, "d6", -2.3, "1/2-1/2", -0.4)
        draw_hold.redeemed.should be_true
        lost = PlayThrough.evaluate(defend, "d6", -2.3, "1-0", -9.0)
        lost.redeemed.should be_false
      end

      it "judges early-stopped play-throughs by position change and never credits a game nobody moved in" do
        scenario = PlayThrough::Scenario.new(Position::START, Side::White, 1400,
          PlayThrough::Goal::Outplay, 0.5, "f3", "mistake", true, "Me", "Bot")
        # Stopped early (result "*") but position improved from +0.5 to +1.8: redeemed.
        stopped_ok = PlayThrough.evaluate(scenario, "Nf3", 0.4, "*", 1.8)
        stopped_ok.player_outcome.should eq(:ongoing)
        stopped_ok.redeemed.should be_true

        # Position collapsed to -2.0: not redeemed.
        stopped_bad = PlayThrough.evaluate(scenario, "Nf3", 0.4, "*", -2.0)
        stopped_bad.redeemed.should be_false

        # Never played a move: never redeemed.
        no_move = PlayThrough.evaluate(scenario, nil, nil, "*", 3.0)
        no_move.redeemed.should be_false

        # Black player stops early in a 1-0 game (Black lost): loss, not redeemed.
        black_loss = PlayThrough.evaluate(
          PlayThrough::Scenario.new(Position::START, Side::Black, 1400,
            PlayThrough::Goal::Outplay, 0.0, "f3", "mistake", false, "Me", "Bot"),
          "c5", nil, "1-0", nil)
        black_loss.player_outcome.should eq(:loss)
        black_loss.redeemed.should be_false
      end

      it "offers early conversion only for Convert goals comfortably ahead after enough plies" do
        convert = PlayThrough::Scenario.new(Position::START, Side::White, 1400,
          PlayThrough::Goal::Convert, 2.0, "f3", "mistake", true, "Me", "Bot")
        PlayThrough.conversion_offer?(convert, PlayThrough::CONVERT_OFFER_PLIES - 1, 5.0).should be_false
        PlayThrough.conversion_offer?(convert, PlayThrough::CONVERT_OFFER_PLIES, 3.9).should be_false
        PlayThrough.conversion_offer?(convert, PlayThrough::CONVERT_OFFER_PLIES, 4.2).should be_true
      end
    end

    it "renders distinct summary text for fixed, wrong, and unmeasured key moves" do
      scenario = PlayThrough::Scenario.new(Position::START, Side::White, 1400,
        PlayThrough::Goal::Outplay, 0.4, "f3", "blunder", true, "Me", "Bot")
      fixed_lines = PlayThrough.evaluate(scenario, "Nf3", 0.35, "1/2-1/2", 0.3).lines.join("\n")
      wrong_lines = PlayThrough.evaluate(scenario, "a3", -1.9, "1/2-1/2", 0.3).lines.join("\n")
      unmeasured_lines = PlayThrough.evaluate(scenario, "Nf3", nil, "1/2-1/2", nil).lines.join("\n")

      fixed_lines.should contain("Key move: you found a good move")
      wrong_lines.should contain("Key move: still off")
      wrong_lines.should contain("a3")
      unmeasured_lines.should contain("First move: you played Nf3.")
      unmeasured_lines.should_not contain("Key move:")
    end

    describe "PGN serialization" do
      it "ignores the browse cursor and keeps result headers consistent with outcome" do
        game = Game.load("[White \"Me\"]\n[Black \"You\"]\n[Result \"1-0\"]\n[TimeControl \"300+2\"]\n\n1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0")
        # Cursor left browsing move 2 of 7.
        game.goto(3)
        pgn = PlayThrough.pgn(game)
        pgn.should contain("[Result \"1-0\"]")
        pgn.should contain("[TimeControl \"300+2\"]")
        back = Game.load(pgn)
        game.goto(game.size)
        back.goto(back.size)
        back.position.fen.should eq(game.position.fen)
        back.moves.should eq(game.moves)
        back.result.should eq("1-0")
      end

      it "writes SetUp and FEN headers and Black-first fullmove numbers for FEN starts" do
        start_fen = "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 3 8"
        game = Game.new({"White" => "Ana", "Black" => "Ben", "Opening" => "ShouldBeDropped"}, start_fen)
        game.play(game.position.from_uci("g8f6").should_not be_nil)
        # From Black-to-move FEN, play legal moves and leave cursor in the middle.
        san_moves = ["d2d4", "d7d5", "b1c3", "f8b4"]
        san_moves.each do |uci|
          position = game.position
          move = position.from_uci(uci) || break
          game.play(move)
        end
        end_fen = game.position.fen
        game.goto(1)

        pgn = PlayThrough.pgn(game)
        pgn.should contain(%([SetUp "1"]))
        pgn.should contain(%([FEN "#{start_fen}"]))
        pgn.should contain("8... Nf6")
        pgn.should contain("9. d4 d5")
        pgn.should_not contain("ShouldBeDropped")
        pgn.should end_with(" *")

        back = Game.load(pgn)
        back.goto(back.size)
        back.position.fen.should eq(end_fen)
        game.goto(game.size)
        back.position.fen.should eq(game.position.fen)
      end

      it "round-trips a normal resignation and derives checkmate results from the board without Result headers" do
        game = Game.new({"White" => "A", "Black" => "B"})
        ["e2e4", "e7e5", "d1h5", "b8c6", "f1c4", "g8f6", "h5f7"].each do |uci|
          move = game.position.from_uci(uci) || raise "illegal"
          game.play(move)
        end
        pgn = PlayThrough.pgn(game)
        pgn.should contain(%([Result "1-0"]))
        loaded = Game.load(pgn)
        loaded.goto(loaded.size)
        loaded.position.fen.should eq(game.position.fen)

        resign_game = Game.new({"White" => "ralsina", "Black" => "Op", "Result" => "0-1", "Termination" => "ralsina resigned"})
        resign_game.play(resign_game.position.from_uci("e2e4").should_not be_nil)
        back = Game.load(PlayThrough.pgn(resign_game))
        back.result.should eq("0-1")
        back.outcome.should eq("ralsina resigned")
      end
    end

    describe "Elo opponent policy integration" do
      it "offers calibrated policy bands and presets inside the calibrated range" do
        PlayThrough::PRACTICE_ELO_MENU.should eq(OpponentPolicy::BANDS.map(&.elo))
        lo = OpponentPolicy::BANDS.first.elo
        hi = OpponentPolicy::BANDS.last.elo
        PlayThrough::TARGET_ELO_PRESETS.each do |preset|
          preset.should be >= lo
          preset.should be <= hi
        end
      end

      it "drives opponent depth and choice from OpponentPolicy in Elo mode, and best line on full strength" do
        sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "faile", "ralsina", seed: 3)
        engine = FaileEngine.new(multipv: 6)
        begin
          sut.target_elo = 500
          sut.test_policy_depth(engine).should eq(OpponentPolicy.profile_for(500).depth)
          sut.target_elo = 1400
          sut.test_policy_depth(engine).should eq(OpponentPolicy.profile_for(1400).depth)

          sut.target_elo = nil
          full_depth = sut.test_policy_depth(engine)
          full_depth.should eq(10.clamp(1, engine.max_depth))
          lines = [
            Line.new("e2e4", [] of String, Score.new(10), 3),
            Line.new("d2d4", [] of String, Score.new(45), 3),
            Line.new("g1f3", [] of String, Score.new(20), 3),
          ]
          sut.test_policy_choose(lines).try(&.to_s).should eq("d2d4")

          sut.target_elo = 500
          sut.test_policy_depth(engine).should be < full_depth
        ensure
          sut.close
          engine.close
        end
      end
    end
  end
end

module Chessclub
  class PracticeScreen
    def test_policy_depth(engine : EngineBase) : Int32
      depth_for(engine)
    end

    def test_policy_choose(lines : Array(Line)) : Move?
      choose_move(lines)
    end
  end
end

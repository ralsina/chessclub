require "./game"
require "./engine"
require "./scoresheet"
require "./summary"
require "./lang"

module Chessclub
  # Pure model for "play through" practice launched from a Revenge puzzle
  # (or any position with a goal): where to start, which opponent strength
  # to ask for, how the player's outcome is judged against the original
  # mistake, and how a scenario game is serialized as PGN.
  #
  # Strength options resolve to `target_elo` (Int32?, nil = full strength).
  # They deliberately do not know HOW an opponent plays at a given Elo:
  # that belongs to the opponent policy (Elo calibration work).
  module PlayThrough
    # Baseline evaluation bands (pawns, player point of view) that pick
    # the scenario's goal.
    CONVERT_FROM =  1.5
    DEFEND_BELOW = -1.5

    # Same half-pawn tolerance as Revenge Mode's solve margin: a first move
    # that keeps within half a pawn of the baseline counts as finding the
    # idea, even when it is not the exact SAN choice.
    KEY_MOVE_MARGIN = 0.5

    # Offer to mark a conversion done once comfortably ahead after a few
    # plies, and the band a stopped-early Convert play-through must still hold.
    CONVERT_OFFER_PAWNS = 4.0
    CONVERT_OFFER_PLIES =   6
    CONVERT_HOLD_PAWNS  = 2.0
    ONGOING_SLACK_PAWNS = 0.5

    # Sanity bounds for Elo values read from PGN headers.
    MIN_PLAUSIBLE_ELO =  100
    MAX_PLAUSIBLE_ELO = 3600
    FALLBACK_ELO      = 1200

    # Preset target Elo values offered both in the launcher dialog and in
    # scenario Practice's strength menu.
    TARGET_ELO_PRESETS = [800, 1100, 1400, 1800, 2200]

    # Levels used by scenario Practice's live opponent menu (matches the
    # Elo band menu used by the opponent-calibration branch).
    PRACTICE_ELO_MENU = [500, 800, 1100, 1400, 1800, 2200]

    enum Goal
      Convert
      Outplay
      Defend

      def label(baseline_pawns : Float64?) : String
        formatted = PlayThrough.format_pawns(baseline_pawns)
        case self
        in .convert?
          Lang.t("Convert: you were %{eval} here — turn it into a win.", eval: formatted)
        in .defend?
          Lang.t("Fight back: you were %{eval} — hold the draw or turn it around.", eval: formatted)
        in .outplay?
          Lang.t("Outplay: find a better plan than in the game (position %{eval}).", eval: formatted)
        end
      end
    end

    enum StartPoint
      Before
      After

      def label : String
        case self
        in .before? then Lang.t("Before my mistake")
        in .after?  then Lang.t("After my mistake")
        end
      end
    end

    # An opponent strength option offered in the launcher. `:real_opponent`
    # and `:typical` are dynamic choices resolved when a scenario is built;
    # `:elo` is a fixed preset; `:full` asks for full strength (`nil` Elo).
    record StrengthOption, kind : Symbol, elo : Int32? do
      def label(real_elo : Int32?, typical_elo : Int32?) : String
        case kind
        when :real_opponent
          Lang.t("Opponent (~%{elo})", elo: real_elo || "?")
        when :typical
          Lang.t("Your level (~%{elo})", elo: typical_elo || "?")
        when :elo
          "~#{elo}"
        else
          Lang.t("Full strength")
        end
      end

      def full_label(real_elo : Int32?, typical_elo : Int32?) : String
        case kind
        when :real_opponent
          Lang.t("Same as the real opponent (~%{elo})", elo: real_elo || "?")
        when :typical
          Lang.t("Your usual level (~%{elo})", elo: typical_elo || "?")
        when :elo
          Lang.t("Target Elo ~%{elo}", elo: elo || PlayThrough::FALLBACK_ELO)
        else
          Lang.t("Full strength")
        end
      end

      def resolved_elo(real_elo : Int32?, typical_elo : Int32?) : Int32?
        case kind
        when :real_opponent then real_elo || typical_elo || FALLBACK_ELO
        when :typical       then typical_elo || real_elo || FALLBACK_ELO
        when :elo           then elo || FALLBACK_ELO
        end
      end
    end

    # One scenario play-through: a position to start from, who the human
    # is, the opponent's target Elo, and the context needed to judge how
    # the attempt compares with the original mistake.
    record Scenario,
      fen : String,
      side : Side,
      target_elo : Int32?,
      goal : Goal,
      baseline_pawns : Float64?,
      original_san : String,
      original_label : String,
      key_move_mode : Bool,
      white_name : String,
      black_name : String do
      def human_name : String
        side.white? ? white_name : black_name
      end
    end

    # Deterministic result of a play-through, computed from the first move
    # and the position/game outcome — no LLM needed.
    record OutcomeSummary,
      first_move_san : String?,
      key_move_loss : Float64?,
      key_move_fixed : Bool?,
      pgn_result : String,
      player_outcome : Symbol,
      final_pawns : Float64?,
      redeemed : Bool do
      def lines : Array(String)
        lines = [] of String
        if line = key_move_line
          lines << line
        end
        lines << result_line
        lines << verdict_line
        lines
      end

      private def key_move_line : String?
        san = first_move_san || return
        fixed = key_move_fixed
        return Lang.t("First move: you played %{san}.", san: san) if fixed.nil?

        if fixed
          Lang.t("Key move: you found a good move (%{san}).", san: san)
        else
          loss_text = key_move_loss ? ("%.1f" % key_move_loss) : "?"
          Lang.t("Key move: still off (%{san}, %{loss} pawns worse).", san: san, loss: loss_text)
        end
      end

      private def result_line : String
        label = case player_outcome
                when :win  then Lang.t("Won")
                when :draw then Lang.t("Draw")
                when :loss then Lang.t("Lost")
                else            Lang.t("Stopped early")
                end
        if pawns = final_pawns
          Lang.t("Outcome: %{result} (position %{eval} for you).", result: label, eval: PlayThrough.format_pawns(pawns))
        else
          Lang.t("Outcome: %{result}.", result: label)
        end
      end

      private def verdict_line : String
        if redeemed
          Lang.t("Redeemed! You handled the position better than in the game.")
        else
          Lang.t("Not redeemed yet — you can replay this position to try again.")
        end
      end
    end

    # -- Opponent Elo options ---------------------------------------------

    def self.plausible_elo(raw : Int32?) : Int32?
      return unless raw

      (MIN_PLAUSIBLE_ELO..MAX_PLAUSIBLE_ELO).covers?(raw) ? raw : nil
    end

    def self.opponent_elo_for(headers : Hash(String, String), human_side : Side) : Int32?
      key = human_side.white? ? "BlackElo" : "WhiteElo"
      plausible_elo(headers[key]?.try(&.to_i?))
    end

    # Player's typical Elo from loaded summaries: median of their numeric
    # Elo headers, rounded to the nearest 50 and clamped to 500..2400.
    def self.typical_user_elo(summaries : Array(Summary), user : String) : Int32?
      elos = [] of Int32
      summaries.each do |summary|
        elo = plausible_elo(summary.side_of(user) == :white ? summary.white_elo : summary.black_elo)
        elos << elo if elo
      end
      return if elos.empty?

      elos.sort!
      median = elos[elos.size // 2]
      ((median.to_f / 50.0).round.to_i * 50).clamp(500, 2400)
    end

    # The strength options to offer, in display order. Real-opponent and
    # usual-level options appear only when their Elo is known.
    def self.strength_options(real_elo : Int32?, typical_elo : Int32?) : Array(StrengthOption)
      options = [] of StrengthOption
      options << StrengthOption.new(:real_opponent, nil) if real_elo
      options << StrengthOption.new(:typical, nil) if typical_elo
      TARGET_ELO_PRESETS.each do |preset|
        options << StrengthOption.new(:elo, preset)
      end
      options << StrengthOption.new(:full, nil)
      options
    end

    def self.default_strength(real_elo : Int32?, typical_elo : Int32?) : StrengthOption
      if real_elo
        StrengthOption.new(:real_opponent, nil)
      elsif typical_elo
        StrengthOption.new(:typical, nil)
      else
        StrengthOption.new(:elo, 1400)
      end
    end

    def self.default_strength_index(options : Array(StrengthOption), real_elo : Int32?, typical_elo : Int32?) : Int32
      wanted = default_strength(real_elo, typical_elo)
      options.index(wanted) || 0
    end

    # -- Scenario construction --------------------------------------------

    def self.goal_for(baseline_pawns : Float64?) : Goal
      return Goal::Outplay unless baseline_pawns

      if baseline_pawns >= CONVERT_FROM
        Goal::Convert
      elsif baseline_pawns <= DEFEND_BELOW
        Goal::Defend
      else
        Goal::Outplay
      end
    end

    def self.format_pawns(pawns : Float64?) : String
      pawns ? ("%+.1f" % pawns) : "?"
    end

    # Position after the original mistake, computed on a fresh Position so
    # shared game cursors are never touched. Nil when the SAN cannot be
    # replayed on the given start FEN.
    def self.after_mistake_fen(fen : String, played_san : String) : String?
      position = Position.new(fen)
      move = San.find(position, played_san)
      return unless move

      position.play(move) ? position.fen : nil
    end

    # Everything from a Revenge puzzle needed to build a play-through
    # scenario, grouped so pure specs and the screen pass one value.
    record Source,
      fen : String,
      after_fen : String?,
      side : Side,
      baseline_pawns : Float64?,
      after_blunder_pawns : Float64?,
      mistake_san : String,
      mistake_label : String,
      white_name : String,
      black_name : String,
      real_opponent_elo : Int32?,
      typical_elo : Int32?

    def self.build_scenario(
      source : Source,
      start_point : StartPoint,
      strength : StrengthOption,
    ) : Scenario?
      if start_point.before?
        scenario_pawns = source.baseline_pawns
        key_move_mode = true
        start_fen = source.fen
      else
        return unless after_fen = source.after_fen

        scenario_pawns = source.after_blunder_pawns
        key_move_mode = false
        start_fen = after_fen
      end

      Scenario.new(start_fen, source.side,
        strength.resolved_elo(source.real_opponent_elo, source.typical_elo),
        goal_for(scenario_pawns), scenario_pawns, source.mistake_san, source.mistake_label,
        key_move_mode, source.white_name, source.black_name)
    end

    # -- Outcome evaluation -----------------------------------------------

    # PGN result from a finished game's board at its end ply, or its Result
    # header when the game ended off the board (resignation). Independent of
    # interface language.
    def self.pgn_result_for(game : Game) : String
      if game.ply == game.size
        position = game.position
        return position.side_to_move.white? ? "0-1" : "1-0" if position.checkmate?
        return "1/2-1/2" if position.stalemate? || position.drawn?
      end
      header = game.headers["Result"]?
      header && header.in?("1-0", "0-1", "1/2-1/2") ? header : "*"
    end

    def self.result_kind(pgn_result : String) : Symbol
      case pgn_result
      when "1-0"     then :white
      when "0-1"     then :black
      when "1/2-1/2" then :draw
      else                :ongoing
      end
    end

    def self.result_for_side(pgn_result : String, side : Side) : Symbol
      kind = result_kind(pgn_result)
      return kind if kind.in?(:draw, :ongoing)

      won = (kind == :white) == side.white?
      won ? :win : :loss
    end

    def self.evaluate(
      scenario : Scenario,
      first_move_san : String?,
      first_move_after_pawns : Float64?,
      pgn_result : String,
      final_pawns : Float64?,
      baseline_override : Float64? = nil,
    ) : OutcomeSummary
      key_move_loss : Float64? = nil
      key_move_fixed : Bool? = nil
      effective_baseline = baseline_override || scenario.baseline_pawns
      if scenario.key_move_mode && first_move_san && first_move_after_pawns && (baseline = effective_baseline)
        loss = baseline - first_move_after_pawns
        loss = 0.0 if loss.negative?
        key_move_loss = loss
        key_move_fixed = loss <= KEY_MOVE_MARGIN
      end

      redeemed = redeemed?(scenario, first_move_san, key_move_fixed, pgn_result, final_pawns)
      OutcomeSummary.new(first_move_san, key_move_loss, key_move_fixed, pgn_result,
        result_for_side(pgn_result, scenario.side), final_pawns, redeemed)
    end

    def self.redeemed?(
      scenario : Scenario,
      first_move_san : String?,
      key_move_fixed : Bool?,
      pgn_result : String,
      final_pawns : Float64?,
    ) : Bool
      return false if first_move_san.nil?
      return false if key_move_fixed == false

      case result_for_side(pgn_result, scenario.side)
      when :loss
        false
      when :win
        true
      when :draw
        scenario.goal.outplay? || scenario.goal.defend?
      else
        ongoing_redeemed?(scenario, final_pawns)
      end
    end

    # When a play-through is stopped before a natural finish, position is
    # judged by its current evaluation against the baseline.
    private def self.ongoing_redeemed?(scenario : Scenario, final_pawns : Float64?) : Bool
      return false unless final_pawns

      baseline = scenario.baseline_pawns || 0.0
      if scenario.goal.convert?
        final_pawns >= CONVERT_HOLD_PAWNS && final_pawns >= baseline - ONGOING_SLACK_PAWNS
      else
        final_pawns >= baseline - ONGOING_SLACK_PAWNS
      end
    end

    def self.conversion_offer?(
      scenario : Scenario,
      plies_played : Int32,
      current_pawns : Float64?,
    ) : Bool
      return false unless scenario.goal.convert? && current_pawns

      plies_played >= CONVERT_OFFER_PLIES && current_pawns >= CONVERT_OFFER_PAWNS
    end

    # -- Coach move-note contexts & local feedback ------------------------

    # Facts about one move played, captured at the moment it is played so a
    # note can be built later (with whatever evaluations have arrived)
    # without depending on the browse cursor.
    record MoveNoteInput,
      fen : String,
      previous_fen : String,
      move_label : String,
      san : String,
      mover : Side

    # How long a move note waits for local engine evaluation before going
    # out anyway: engine evals give real scores and lines, but a slow CPU
    # must not hold notes past this budget.
    NOTE_EVAL_WAIT = 0.8.seconds

    MOVE_NOTE_QUESTION        = "Give your brief coaching note on the player's move just played."
    SCENARIO_DEBRIEF_QUESTION = "In at most two short sentences, comment on how the play-through went compared with the original mistake and one concrete habit to carry into games. Use only the facts and numbers given."

    # UCI PV moves from `start_fen` written as SAN ("d4 exd4 Nxd4"), stopping
    # cleanly on the first move that cannot be played.
    def self.pv_san(start_fen : String, uci_moves : Array(String), max_plies : Int32 = 4) : Array(String)
      position = Position.new(start_fen)
      sans = [] of String
      uci_moves.first(max_plies).each do |uci|
        move = position.from_uci(uci) || break
        sans << San.of(position, move)
        break unless position.play(move)
      end
      sans
    end

    def self.note_ready?(evaluations : Hash(String, Evaluation), fen : String,
                         since : Time::Instant, now : Time::Instant) : Bool
      evaluations.has_key?(fen) || (now - since) >= NOTE_EVAL_WAIT
    end

    def self.local_move_line(san : String, player_pawns : Float64?) : String
      if player_pawns
        Lang.t("You played %{san} (position %{eval} for you).", san: san, eval: format_pawns(player_pawns))
      else
        Lang.t("You played %{san}.", san: san)
      end
    end

    # Grounded context for a short stateless move note on `input`: exact
    # before/after scores for the mover when evaluated, engine top moves
    # with SAN continuations, and capture/check facts from the board.
    def self.note_context(input : MoveNoteInput, evaluations : Hash(String, Evaluation),
                          scenario : Scenario?) : String
      lines = [] of String
      colour = input.mover.white? ? "White" : "Black"
      lines << "The player (you) plays #{colour} in a practice game. Your move just played is marked (you)."
      lines << "You just played #{input.move_label} #{input.san} (you)."
      lines << "Position FEN after your move: #{input.fen}"
      if score_text = score_comparison_text(input, evaluations)
        lines << score_text
      end
      lines.concat(fact_lines(input))
      if before_eval = evaluations[input.previous_fen]?
        lines << "Engine's top moves from the position before your move (scores from your point of view):"
        lines.concat(candidate_lines_text(input, before_eval.lines))
      end
      if scenario
        lines << "Scenario goal: #{scenario.goal.label(scenario.baseline_pawns)}"
        lines << "In your original game at this spot you played #{scenario.original_san} (a #{scenario.original_label})."
      end
      lines.join("\n")
    end

    def self.debrief_context(scenario : Scenario, summary : OutcomeSummary) : String
      lines = [
        "Play-through scenario.",
        "Play-through starting position FEN: #{scenario.fen}",
        "Goal: #{scenario.goal.label(scenario.baseline_pawns)}",
        "Baseline evaluation before your attempt: #{format_pawns(scenario.baseline_pawns)} pawns for you.",
        "In your original game you played #{scenario.original_san} (#{scenario.original_label}).",
        "Your play-through result: #{summary.lines.join(" | ")}",
        "Redeemed: #{summary.redeemed ? "yes" : "no"}",
        "Quote only moves and numbers listed above; do not invent variations.",
      ]
      lines.join("\n")
    end

    private def self.score_comparison_text(input : MoveNoteInput, evaluations : Hash(String, Evaluation)) : String?
      before_eval = evaluations[input.previous_fen]?
      after_eval = evaluations[input.fen]?
      return unless after_eval

      after_pawns = after_eval.score.for(input.mover).pawns
      if before_eval
        before_pawns = before_eval.score.for(input.mover).pawns
        loss = before_pawns - after_pawns
        loss = 0.0 if loss.negative?
        "Position score for you: before the move #{"%.2f" % before_pawns} pawns, after it #{"%.2f" % after_pawns} pawns (loss #{"%.2f" % loss} pawns)."
      else
        "Position score for you after the move: #{"%.2f" % after_pawns} pawns."
      end
    end

    private def self.fact_lines(input : MoveNoteInput) : Array(String)
      position = Position.new(input.fen)
      facts = [] of String
      if move = position_before_move(input)
        if captured = move.captured
          facts << "Your move captured a #{piece_word(captured)}."
        end
        facts << "Your move castled your king." if move.castling?
      end
      if position.checkmate?
        facts << "The position is checkmate."
      elsif position.in_check?
        facts << "Your move gives check to the opponent's king."
      end
      facts
    end

    private def self.position_before_move(input : MoveNoteInput) : Move?
      position = Position.new(input.previous_fen)
      San.find(position, input.san)
    end

    private def self.candidate_lines_text(input : MoveNoteInput, lines : Array(Line)) : Array(String)
      items = [] of String
      lines.first(3).each_with_index do |line, index|
        moves = line.pv.first? == line.move ? line.pv : [line.move] + line.pv
        sans = pv_san(input.previous_fen, moves, 5)
        score = line.score.for(input.mover).pawns
        items << "- option #{index + 1}: #{sans.join(" ")} (#{format_pawns(score)} pawns for you)"
      end
      items
    end

    private def self.piece_word(kind : Kind) : String
      case kind
      when Kind::Pawn   then "pawn"
      when Kind::Knight then "knight"
      when Kind::Bishop then "bishop"
      when Kind::Rook   then "rook"
      when Kind::Queen  then "queen"
      when Kind::King   then "king"
      else                   "piece"
      end
    end

    # -- Interim strength mapping -----------------------------------------
    #
    # Placeholder translation of target Elo into the fixed-depth/wander
    # practice engine's settings, used until the calibrated opponent
    # policy branch lands. Scenario UI never touches depths directly; it
    # sets `target_elo` only.

    def self.interim_depth(elo : Int32?, base_depth : Int32, engine_max : Int32) : Int32
      wanted = case
               when elo.nil?    then base_depth
               when elo <= 600  then 1
               when elo <= 900  then 2
               when elo <= 1200 then 4
               when elo <= 1500 then 7
               when elo <= 1900 then 10
               else                  base_depth
               end
      wanted.clamp(1, engine_max)
    end

    def self.interim_wander(elo : Int32?) : Float64
      return 0.15 unless elo

      case
      when elo <= 600  then 1.6
      when elo <= 900  then 1.0
      when elo <= 1200 then 0.65
      when elo <= 1500 then 0.4
      when elo <= 1900 then 0.22
      else                  0.1
      end
    end

    # -- PGN serialization --------------------------------------------------

    # Serialize `game` at its full played length (independent of where the
    # browse cursor sits), safe to load back from any starting FEN.
    # Drops the original game's opening labels when the line may have
    # diverged so review names the line actually played.
    def self.pgn(game : Game) : String
      saved_ply = game.ply
      game.goto(game.size)
      begin
        result = pgn_result_for(game)
        headers = output_headers(game, result)
        String.build do |io|
          {"Event", "Site", "Date", "Round", "White", "Black", "WhiteElo", "BlackElo", "Result", "TimeControl", "SetUp", "FEN", "Termination"}.each do |key|
            if value = headers[key]?
              io << %([#{key} "#{escape(value)}"]\n)
            end
          end
          io << '\n'
          text = movetext(game)
          io << text << ' ' unless text.empty?
          io << result
        end
      ensure
        game.goto(saved_ply)
      end
    end

    private def self.output_headers(game : Game, result : String) : Hash(String, String)
      keep = %w[White Black WhiteElo BlackElo Event Date Round Termination]
      headers = {} of String => String
      keep.each do |key|
        if value = game.headers[key]?
          headers[key] = value
        end
      end
      headers["Result"] = result
      headers["TimeControl"] = game.time_control || "-"
      if game.start_fen != Position::START
        headers["SetUp"] = "1"
        headers["FEN"] = game.start_fen
      end
      headers
    end

    private def self.movetext(game : Game) : String
      parts = [] of String
      Scoresheet.rows(game, game.size).each do |row|
        if white_ply = row.white_ply
          cell = "#{row.label} #{game.moves[white_ply - 1]}"
          if black_ply = row.black_ply
            cell = "#{cell} #{game.moves[black_ply - 1]}"
          end
          parts << cell
        elsif black_ply = row.black_ply
          parts << "#{row.label} #{game.moves[black_ply - 1]}"
        end
      end
      parts.join(' ')
    end

    private def self.escape(value : String) : String
      value.gsub("\\", "\\\\").gsub("\"", "\\\"")
    end
  end
end

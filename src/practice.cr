require "./cui"
require "./board"
require "./board_state"
require "./opponent_policy"
require "./game"
require "./engine"
require "./trends"
require "./summary"
require "./lang"
require "./fonts"
require "./llm"
require "./coach_panel"
require "./scoresheet"
require "./play_through"

module Chessclub
  # The practice game: the player against the engine, on the same board
  # the reviews use. A game of their own — clicks play legal moves, the
  # engine answers from its search, and when it is over the ordinary
  # coach review can take it from here.
  class PracticeScreen
    enum Difficulty
      Easy
      Club
      Full

      def label : String
        case self
        in .easy? then Lang.t("Easy")
        in .club? then Lang.t("Club")
        in .full? then Lang.t("Full strength")
        end
      end
    end

    # How far under its best move, in pawns, the opponent may wander in
    # legacy non-Elo difficulty mode.
    WANDER = {Difficulty::Easy => 1.5, Difficulty::Club => 0.5, Difficulty::Full => 0.15}
    # Root candidates the opponent engine rates so lower-Elo policies have
    # weaker moves available to choose; analysis and coach evals stay MultiPV 3.
    CANDIDATE_LINES = 6

    # The engine's answer never lands faster than this, so its move
    # reads as a move and not as a flicker.
    MOVE_DELAY = 0.5.seconds

    TITLE = "Practice"

    # Who the coach is at the practice board: the opponent across it,
    # with a club player's mouth on it. It never picks a move — the
    # engine's answer is handed to it, already played.
    OPPONENT_SYSTEM = <<-TEXT
      You are the opponent in a friendly game at a chess club, playing against the human named in the context. You are a strong, cocky club player with a dry wit: you tease the human's moves, crow a little over your own good ones and never let a blunder go by without a remark. It is friendly banter between club players, never cruel, and you take as well as you give.
      You do not choose your moves: they are handed to you, already played. Never say you considered other moves, and never quote engine lines or evaluation numbers as if you computed them — talk like someone who saw something over the board. Your latest move is already on the board, named under "Just played" when it is yours: remark on THAT move, and never announce a different move as one you are about to play or are "playing". Plans you mention must fit the moves actually listed.
      Every remark is one or two sentences, plain text, no markdown. When the human asks something, answer it well: you are a decent sort and a patient teacher under the swagger, so explain concretely what is going on and may go a little longer. Name moves in standard algebraic notation.
      The context says which colour is yours and which is the human's, and whose move was just played. The human is "you"; your own moves are "I" and "my". Never mix the two up.
      TEXT
    # The opponent's word on the move just played, or on a resignation: its own, already on
    # the board, or the human's.
    OWN_REMARK_QUESTION    = "Your move %{san} is already on the board. Remark on it — why you played it, or what it does — in your own voice."
    HUMAN_REMARK_QUESTION  = "The human just played %{san}. React to it — in your own voice."
    RESIGN_REMARK_QUESTION = "The human just resigned the game. React to it briefly, in your own voice."

    # The opponent's column, beside the moves on a wide window and
    # under the board on a narrow one.
    COACH_WIDTH = 300
    # Below this width the coach goes under the board.
    WIDE_WINDOW = 1280

    MOVES_WIDTH  = 320
    MOVES_HEIGHT = 380
    # Every row of the scoresheet is this tall, so the follow places a
    # move by arithmetic instead of by measuring a frame behind.
    ROW_HEIGHT   = 34.0
    ROWS_IN_VIEW =    3
    # Every second row of the scoresheet, barely tinted.
    ROW_TINT = LibCui::Color.new(r: 255_u8, g: 255_u8, b: 255_u8, a: 12_u8)
    CLEAR    = LibCui::Color.new(r: 0_u8, g: 0_u8, b: 0_u8, a: 0_u8)

    @game : Game
    @my_side : Side = Side::White
    @difficulty : Difficulty = Difficulty::Club
    # Opponent target Elo (nil = full-strength best move at @depth).
    @eval_visible : Bool = true
    # The checkbox edits this in place through a pointer.
    @eval_flag : Bool = true
    # The checkbox keeps its label node across frames: the string must
    # outlive them, or the collector reclaims it under the C layer.
    @eval_label : String = Lang.t("Strength bar")
    @selected : Square? = nil
    @engine : EngineBase? = nil
    @thinking : Bool = false
    # How the game ended on the board, or why the player gave it up.
    @over : String? = nil
    @review_pgn : String? = nil
    @mark : PieceMark
    @eval_bar : EvalBar = EvalBar.new
    @board_state_cache : BoardState? = nil
    @board_state_key : {UInt64, Int32, Int32}? = nil
    # The engine's answer, held until the delay has passed, and the
    # piece gliding onto its square while the frames keep coming.
    @held : Evaluation? = nil
    @held_at : Time::Instant? = nil
    @flight : Flight? = nil
    # Every score the engine's searches already produced, by the ply of
    # the position it was looking at — the bar browses through them.
    @bar_scores : Hash(Int32, Score) = {} of Int32 => Score
    @bar_pending : Bool = false
    @bar_ply : Int32 = 0
    # The move the scoresheet was last scrolled to, and the height the
    # scroll was drawn at.
    @followed_ply : Int32 = -1
    @moves_height : Int32 = MOVES_HEIGHT
    # The opening's name, asked of the explorer once the game has
    # enough of a shape to have one.
    @openings : Openings::Lookup? = nil
    @opening_label : String? = nil
    # The pieces each side has taken, and by how much material the
    # leader is ahead.
    @captured_w : CapturedRow
    @captured_b : CapturedRow
    @material_lead : Int32 = 0
    # The opponent's voice, when an endpoint is configured: the coach
    # with the club player's instructions on, and its place on screen.
    @coach_config : Coach::Config?
    @coach : Coach? = nil
    @panel : CoachPanel
    # Exact question queued for the opponent's next remark, captured
    # when the event happened so a later state cannot change whose move
    # it was about.
    @remark_prompt : String? = nil
    @random : Random
    # Scenario play-through (from Revenge Mode): optional position, goal,
    # and target opponent strength.
    @scenario : PlayThrough::Scenario? = nil
    getter target_elo : Int32? = nil
    # When true, opponent strength follows calibrated OpponentPolicy
    # for @target_elo (or full strength for nil); when false, @difficulty rules.
    @elo_mode : Bool = false
    @scenario_stopped : Bool = false
    @scenario_first_move_san : String? = nil
    @key_move_after_fen : String? = nil
    @scenario_end_fen : String? = nil
    @scenario_end_result : String? = nil
    @scenario_summary : PlayThrough::OutcomeSummary? = nil
    @scenario_attempt : Int32 = 0
    # Full-strength coach evaluations cached by FEN and run sequentially on
    # one engine process, separate from the opponent engine so deep lines
    # never steer the bot or share its search budget. Results land by FEN so
    # late evals update summary and notes without clobbering anything.
    @coach_engine : EngineBase? = nil
    @active_eval_fen : String? = nil
    @eval_queue : Array(String) = [] of String
    @eval_failed : Set(String) = Set(String).new
    @evaluations : Hash(String, Evaluation) = {} of String => Evaluation
    # Position-keyed stateless coach notes: keyed by FEN of the position on
    # screen, so a note that arrives late never replaces a newer position's
    # balloon text. Chat is used only for user Q&A.
    @note_inputs : Hash(String, PlayThrough::MoveNoteInput) = {} of String => PlayThrough::MoveNoteInput
    @move_notes : Hash(String, String) = {} of String => String
    @note_requested : Set(String) = Set(String).new
    @note_failed : Set(String) = Set(String).new
    @wanted_note_fen : String? = nil
    @last_human_note_fen : String? = nil
    @wanted_note_since : Time::Instant = Time.instant
    @notes_enabled : Bool = true
    @debrief_pending : Bool = false

    SCENARIO_QA_SYSTEM = <<-TEXT
      You are a chess coach helping a player through a practice position. Answer
      concretely and simply using the supplied position, moves and evaluations.
      Only suggest moves listed as engine candidates when suggesting moves; say
      so plainly when unsure. The player is "you". Keep answers brief (two to four
      short sentences) unless asked for more detail.
      TEXT

    def initialize(@pieces : PieceSet, @depth : Int32, @engine_preference : String, @user : String,
                   @coach_config : Coach::Config? = nil, seed : UInt64? = nil,
                   @scenario : PlayThrough::Scenario? = nil)
      @random = seed ? Random.new(seed) : Random.new
      @mark = PieceMark.new(pieces, Piece.from_fen('N'))
      if scenario = @scenario
        @my_side = scenario.side
        @target_elo = scenario.target_elo
        @elo_mode = true
      end
      @game = fresh_game
      @panel = CoachPanel.new(nil)
      @panel.balloon = -> { note_balloon_entry.as(CoachPanel::Entry) }
      @captured_w = CapturedRow.new(pieces, Side::White)
      @captured_b = CapturedRow.new(pieces, Side::Black)
      if @coach_config
        if @scenario
          @panel.placeholder_title = Lang.t("Ask the coach about this position.")
          @panel.placeholder_body = Lang.t("Your move notes appear in the bubble above. Ask here about any move or plan.")
          @panel.input_hint = Lang.t("Ask the coach…")
          @panel.note_line = -> { Lang.t("Notes are for your move; ask questions below anytime.") }
        else
          @panel.placeholder_title = Lang.t("Your opponent is waiting to speak.")
          @panel.placeholder_body = Lang.t("It plays the other side — ask why it played what it did, or what it thinks of your position.")
          @panel.input_hint = Lang.t("Talk to your opponent…")
          @panel.note_line = -> { Lang.t("The opponent sees the board and the moves.") }
        end
        @panel.copy_source = -> { copy_text }
      end
      if scenario && @game.position.side_to_move != @my_side
        start_engine_turn
      end
    end

    # The bar across the top: the way back, the app's name and mark,
    # and the engine at work.
    private def draw_header(screen : Cui::Frame) : Bool
      back = false
      screen.row(pad_left: 24, pad_right: 24, pad_top: 12, pad_bottom: 12, gap: 12) do
        back = true if screen.icon_button(Cui::CUI_ICON_CHEVRON_LEFT, Lang.t("Back to the games"))
        @mark.draw(screen)
        Fonts.title(screen, TITLE)
        screen.spacer
        if name = Trends::Identity.of(@engine_preference).try(&.name)
          screen.badge(Lang.t("%{engine} · depth %{n}", engine: name, n: @depth), tone: LibCui::Tone::Neutral)
        end
      end
      screen.separator
      back
    end

    # Draws the screen. :back when the player asked to leave.
    def frame(screen : Cui::Frame) : Symbol
      Fonts.install_once(screen)
      drive_engine(screen)
      poll_openings
      drive_coach
      poll_scenario_eval(screen)
      # Delays and glides need frames even when nothing else asks.
      update_bar
      screen.request_frames if @thinking || @held || @flight || @bar_pending || @remark_prompt ||
                               @coach.try(&.thinking?)

      back = draw_header(screen)
      viewport = screen.viewport_size
      draw_layout(screen, viewport)
      follow_movesheet(screen, @moves_height)

      browse_keys(screen)

      escape = screen.key_pressed?(LibCui::Key::Escape) && !@panel.input_focused?
      (back || escape) ? :back : :stay
    end

    # The arrow keys step back and forth through the played game.
    private def browse_keys(screen : Cui::Frame) : Nil
      return if @panel.input_focused?

      if screen.key_pressed?(LibCui::Key::Left) && @game.ply > 0
        @game.back
        glide_back
      elsif screen.key_pressed?(LibCui::Key::Right) && @game.ply < @game.size
        @game.forward
        glide_last
      end
    end

    # Stops the engine, for when the view is left.
    def close : Nil
      release_engine
      @openings.try(&.close)
      @openings = nil
    end

    # Releases just the engine (e.g. when the finished game is handed to
    # a review window that brings its own engine); the game stays put.
    def release_engine : Nil
      @engine.try(&.close)
      @engine = nil
      @thinking = false
      @bar_pending = false
      @held = nil
      @held_at = nil
      release_coach_engine
    end

    # The PGN of the played game, once, for the review that follows it.
    def take_review_pgn : String?
      asked = @review_pgn
      @review_pgn = nil
      asked
    end

    # The game as it stands, and whether the engine owes a move — the
    # spec drives both.
    getter game

    def thinking? : Bool
      @thinking
    end

    # Whether the engine's answer is being held for the delay.
    def holding? : Bool
      !@held.nil?
    end

    # Whether a piece is still gliding onto its square.
    def flying? : Bool
      !@flight.nil?
    end

    # Why the game ended, when it has.
    def over_message : String?
      @over
    end

    # The engine owes a move: thinking, or holding one for the delay.
    def waiting? : Bool
      @thinking || !@held.nil?
    end

    # The opponent's strength, for the games to come.
    def difficulty=(@difficulty : Difficulty) : Nil
      @elo_mode = false
    end

    # Target opponent Elo (nil = full strength). Public seam shared with
    # the opponent-calibration work: callers only set target_elo.
    def target_elo=(@target_elo : Int32?) : Nil
      @elo_mode = true
    end

    def scenario? : Bool
      !@scenario.nil?
    end

    def scenario_summary : PlayThrough::OutcomeSummary?
      @scenario_summary
    end

    def scenario_finished? : Bool
      !@scenario.nil? && (!@over.nil? || @scenario_stopped)
    end

    # Restart a scenario from its starting FEN, keeping options unchanged.
    def restart_scenario : Nil
      return unless @scenario

      new_game
    end

    def scenario_scoring? : Bool
      !@active_eval_fen.nil? || !@eval_queue.empty?
    end

    # Pump the coach evaluation queue, arrived notes and wanted-note
    # dispatch without needing a screen, so specs drive them directly.
    def poll_scenario_coach : Nil
      take_arrived_notes
      pump_eval_engine
      maybe_send_scenario_debrief
      drive_wanted_note
    end

    # Stop a scenario play-through before natural game end and judge it
    # from the position on the board (and the key move played).
    def finish_scenario : Nil
      return unless @scenario
      return if scenario_finished?

      release_engine
      @scenario_stopped = true
      @remark_prompt = nil
      capture_scenario_finish
    end

    # Take the given colour and start over (not in a scenario, whose side is fixed).
    def play_as(side : Side) : Nil
      return if @scenario

      @my_side = side
      new_game
    end

    # ------------------------------------------------------------------
    # The game

    private def fresh_game : Game
      if scenario = @scenario
        game = Game.new(start_fen: scenario.fen)
        game.headers["White"] = scenario.white_name
        game.headers["Black"] = scenario.black_name
        return game
      end

      game = Game.new
      game.headers["White"] = @my_side.white? ? @user : opponent_name
      game.headers["Black"] = @my_side.black? ? @user : opponent_name
      game
    end

    # Who the headers say the engine is, without starting it.
    private def opponent_name : String
      Trends::Identity.of(@engine_preference).try(&.name) || "Chessclub"
    end

    private def new_game : Nil
      @thinking = false
      @held = nil
      @held_at = nil
      @flight = nil
      @bar_scores.clear
      @bar_pending = false
      @selected = nil
      @over = nil
      release_coach_engine
      reset_note_and_eval_state
      @review_pgn = nil
      # A restarted game is a new conversation with the opponent.
      @coach = nil
      @panel.coach = nil
      @game = fresh_game
      @openings.try(&.close)
      @openings = nil
      @opening_label = nil
      @eval_bar.show(nil)
      start_engine_turn
    end

    # Whose turn it is to move with the mouse.
    private def my_turn? : Bool
      !@over && !@scenario_stopped && !@held && !@thinking && @game.ply == @game.size &&
        @game.position.side_to_move == @my_side
    end

    # One board click: selects, or plays. The spec plays through it.
    def click(square : Square) : Nil
      return unless my_turn?

      position = board_state.position
      if from = @selected
        if move = position.move(from, square)
          if played_san = @game.play(move)
            glide_last
            @selected = nil
            track_player_move(played_san)
            check_over
            # Remember at play time whose move this was: later events
            # must never re-decide from a changed side_to_move.
            @remark_prompt = HUMAN_REMARK_QUESTION % {san: played_san}
            start_engine_turn unless @over
          end
          return
        end
      end

      piece = position.piece_on(square)
      @selected = piece && piece.side == @my_side ? square : nil
    end

    def undo : Nil
      return if @thinking || @held || @over || @scenario_stopped || @game.size < 2

      # The moves come off for real, from the live end. The undone pair
      # flies back before the game forgets it: afterwards there is no
      # move left to fly.
      @game.goto(@game.size)
      2.times { @game.back }
      glide_back
      @game.truncate(@game.ply)
      if @scenario && @game.size.zero?
        @scenario_first_move_san = nil
        @key_move_after_fen = nil
      end
      @scenario_end_fen = nil
      @scenario_end_result = nil
      @scenario_summary = nil
      @wanted_note_fen = nil
      @last_human_note_fen = nil
      @selected = nil
      # Any unspoken remark was about a move that just left the board.
      @remark_prompt = nil
    end

    def resign : Nil
      return if @over || @scenario_stopped || (@game.ply.zero? && @my_side.white?)

      # The game is over now: an answer the engine is still thinking
      # about, or holding for its delay, is dropped rather than played
      # onto a finished board.
      @thinking = false
      @held = nil
      @held_at = nil
      @bar_pending = false
      @over = Lang.t("You resigned")
      # A resignation is not a move: never frame it as the opponent's move.
      @remark_prompt = RESIGN_REMARK_QUESTION
      @game.headers["Result"] = @my_side.white? ? "0-1" : "1-0"
      @game.headers["Termination"] = "#{@user} resigned"
      capture_scenario_finish if @scenario
    end

    # The board's own verdict, at the last move played.
    private def check_over : Nil
      @over = @game.outcome if @game.ply == @game.size
      capture_scenario_finish if @scenario && @over
    end

    # ------------------------------------------------------------------
    # The engine's turns

    private def depth_for(engine : EngineBase) : Int32
      if @elo_mode
        wanted = (elo = @target_elo) ? OpponentPolicy.profile_for(elo).depth : @depth
        return wanted.clamp(1, engine.max_depth)
      end

      wanted = case @difficulty
               in .easy? then 2
               in .club? then 8
               in .full? then @depth
               end
      wanted.clamp(1, engine.max_depth)
    end

    private def start_engine_turn : Nil
      return if @over || @game.position.side_to_move == @my_side

      engine = @engine
      unless engine
        begin
          engine = EngineBase.build(@engine_preference, multipv: CANDIDATE_LINES)
        rescue ex : Engine::Error
          @over = ex.message
          return
        end
        @engine = engine
      end

      # A real move outranks a bar refresh; that search is lost.
      @bar_pending = false
      @thinking = true
      engine.evaluate(@game.position.fen, depth_for(engine))
    rescue ex : Engine::Error
      @thinking = false
      @over = ex.message
    end

    # One pump of the engine's turn: the frame calls it while the
    # engine thinks; the spec drives it without a screen.
    private def drive_engine(screen : Cui::Frame) : Nil
      screen.request_frames
      take_engine_turn
      drive_bar
    end

    # A lazy evaluation for a browsed position nothing has scored yet.
    private def drive_bar : Nil
      engine = @engine
      return unless @bar_pending && engine

      begin
        if evaluation = engine.poll
          @bar_pending = false
          @bar_scores[@bar_ply] = evaluation.score
          @eval_bar.show(evaluation.score) if @bar_ply == @game.ply
        end
      rescue Engine::Error
        # A failed bar refresh drops the engine; a turn builds a new one.
        @bar_pending = false
        release_engine
      end
    end

    # The bar for the position under the cursor: remembered when the
    # engine's own searches have scored it, asked for when not — but
    # never while the engine is busy with a real move.
    private def update_bar : Nil
      return unless @eval_visible

      state = board_state
      ply = state.ply
      if score = @bar_scores[ply]?
        @eval_bar.show(score)
      elsif !@bar_pending && !@thinking && !@held && (engine = @engine)
        @bar_pending = true
        @bar_ply = ply
        begin
          engine.evaluate(state.position.fen, 8)
        rescue Engine::Error
          release_engine
        end
      end
    end

    def take_engine_turn : Nil
      apply_held_answer
      engine = @engine
      return unless engine && @thinking

      if evaluation = engine.poll
        # Hold the answer for the delay before playing it.
        @thinking = false
        @held = evaluation
        @held_at = Time.instant
      end
      # An engine that died mid-search is the end of the game, not of
      # the app: its error goes where a resignation would.


    rescue ex : Engine::Error
      @thinking = false
      @held = nil
      @held_at = nil
      @over = ex.message
    end

    # Plays a held answer, once the delay has let it read as a move.
    private def apply_held_answer : Nil
      return if @over

      evaluation = @held || return
      held_at = @held_at || return
      return if (Time.instant - held_at) < MOVE_DELAY

      @held = nil
      @held_at = nil
      # The engine was looking at the position before its move.
      @bar_scores[@game.ply - 1] = evaluation.score
      @eval_bar.show(evaluation.score)
      # A real engine names legal moves for its own side; a line that
      # is not playable is skipped, and an answer with none left ends
      # the game rather than looping on it.
      if move = choose_move(evaluation.lines)
        browsing = @game.ply < @game.size
        @game.goto(@game.size)
        @game.play(move)
        glide_last unless browsing
        check_over
        @game.goto(browsing ? @game.ply : @game.size)
        @remark_prompt = @game.moves.last?.try { |san| OWN_REMARK_QUESTION % {san: san} }
      elsif move2 = @game.position.legal_moves.first?
        # A stub engine can name a move for the wrong side; keep the
        # game alive with whatever is legal rather than stopping it.
        @game.play(move2)
        check_over
        @remark_prompt = @game.moves.last?.try { |san| OWN_REMARK_QUESTION % {san: san} }
      end
      start_engine_turn unless @over || @game.position.side_to_move == @my_side
    end

    # The move the opponent plays: one of its good ones, not always the
    # best. Only playable lines count; those within the strength's
    # wander of the best are candidates, the best of them the likeliest.
    # Opponent's move: calibrated Elo policy in Elo mode, legacy pawn
    # wander in non-Elo difficulty mode. Opponent engine only — never the
    # coach evaluation engine.
    private def choose_move(lines : Array(Line)) : Move?
      if @elo_mode
        if elo = @target_elo
          return OpponentPolicy.choose(@game.position, lines, OpponentPolicy.profile_for(elo), @random)
        end
        return best_playable_move(lines)
      end

      choose_wander(lines)
    end

    private def best_playable_move(lines : Array(Line)) : Move?
      side = @game.position.side_to_move
      best : Tuple(Move, Float64)? = nil
      lines.each do |line|
        if move = @game.position.from_uci(line.move)
          value = line.score.for(side).pawns
          if current = best
            best = {move, value} if value > current[1]
          else
            best = {move, value}
          end
        end
      end
      best.try(&.[0])
    end

    private def choose_wander(lines : Array(Line)) : Move?
      side = opponent_side
      playable = lines.select { |line| @game.position.from_uci(line.move) }
      return playable.first?.try { |line| @game.position.from_uci(line.move) } if playable.size < 2

      best = playable.max_of(&.score.for(side).pawns)
      candidates = playable.select do |line|
        best - line.score.for(side).pawns <= WANDER[@difficulty]
      end
      candidates = [playable.first] if candidates.empty?
      roll = @random.rand * (1..candidates.size).sum { |rank| 1.0 / rank }
      candidates.each_with_index do |line, index|
        roll -= 1.0 / (index + 1)
        return @game.position.from_uci(line.move) if roll <= 0
      end
      @game.position.from_uci(candidates.last.move)
    end

    # ------------------------------------------------------------------
    # Coach evaluations and position-keyed notes

    private def reset_note_and_eval_state : Nil
      @scenario_stopped = false
      @scenario_first_move_san = nil
      @key_move_after_fen = nil
      @scenario_end_fen = nil
      @scenario_end_result = nil
      @scenario_summary = nil
      @scenario_attempt += 1
      @active_eval_fen = nil
      @eval_queue.clear
      @eval_failed.clear
      @evaluations.clear
      @note_inputs.clear
      @move_notes.clear
      @note_requested.clear
      @note_failed.clear
      @wanted_note_fen = nil
      @last_human_note_fen = nil
      @debrief_pending = false
    end

    private def track_player_move(played_san : String) : Nil
      after_fen = @game.position.fen
      before_fen = position_fen_at(@game.size - 1)
      mover = @my_side
      label = move_label_for(@game.size, mover)
      @note_inputs[after_fen] = PlayThrough::MoveNoteInput.new(after_fen, before_fen, label, played_san, mover)
      @wanted_note_fen = after_fen
      @last_human_note_fen = after_fen
      @wanted_note_since = Time.instant
      prioritize_eval(before_fen)
      prioritize_eval(after_fen)
      trim_eval_queue

      if scenario = @scenario
        if @scenario_first_move_san.nil?
          @scenario_first_move_san = played_san
          @key_move_after_fen = after_fen if scenario.key_move_mode
        end
        recompute_scenario_summary if scenario_finished?
      end
    end

    private def position_fen_at(ply : Int32) : String
      saved_ply = @game.ply
      @game.goto(ply)
      begin
        @game.position.fen
      ensure
        @game.goto(saved_ply)
      end
    end

    private def move_label_for(ply : Int32, mover : Side) : String
      number = Scoresheet.fullmove_number(@game.white_moves_first?, @game.start_fen, ply)
      mover.white? ? "#{number}." : "#{number}..."
    end

    private def enqueue_eval(fen : String) : Nil
      return if @evaluations.has_key?(fen) || @eval_failed.includes?(fen)
      return if @active_eval_fen == fen || @eval_queue.includes?(fen)

      @eval_queue << fen
    end

    private def prioritize_eval(fen : String?) : Nil
      return unless fen
      return if @evaluations.has_key?(fen) || @eval_failed.includes?(fen)

      @eval_queue.delete(fen)
      @eval_queue.unshift(fen) unless @active_eval_fen == fen
    end

    private def trim_eval_queue : Nil
      while @eval_queue.size > 8
        @eval_queue.pop
      end
    end

    private def player_pawns_at(fen : String?) : Float64?
      return unless fen

      @evaluations[fen]?.try(&.score.for(@my_side).pawns)
    end

    private def capture_scenario_finish : Nil
      scenario = @scenario || return
      return unless scenario_finished?
      return if @scenario_end_fen

      saved_ply = @game.ply
      @game.goto(@game.size)
      begin
        result = PlayThrough.pgn_result_for(@game)
        fen = @game.position.fen
      ensure
        @game.goto(saved_ply)
      end
      @scenario_end_result = result
      @scenario_end_fen = fen
      # Finish-position and key-move evals jump the queue so numbers land
      # after one or two quick searches, never behind old moves.
      enqueue_eval(scenario.fen)
      prioritize_eval(fen)
      prioritize_eval(@key_move_after_fen)
      prioritize_eval(fen)
      recompute_scenario_summary
      @debrief_pending = true
    end

    private def pump_eval_engine : Nil
      if active_fen = @active_eval_fen
        engine = @coach_engine || return
        begin
          if evaluation = engine.poll
            @evaluations[active_fen] = evaluation
            @active_eval_fen = nil
            recompute_scenario_summary
          end
        rescue Engine::Error
          @eval_failed << active_fen
          @active_eval_fen = nil
          release_coach_engine
        end
        return
      end

      start_next_queued_eval
    end

    private def start_next_queued_eval : Nil
      @eval_queue.reject! { |fen| @evaluations.has_key?(fen) || @eval_failed.includes?(fen) }
      fen = @eval_queue.shift? || return

      engine = @coach_engine
      unless engine
        begin
          engine = EngineBase.build(@engine_preference)
          @coach_engine = engine
        rescue Engine::Error
          @eval_failed << fen
          @eval_queue.clear
          return
        end
      end

      begin
        engine.new_game
        engine.evaluate(fen, @depth.clamp(6, engine.max_depth))
        @active_eval_fen = fen
      rescue Engine::Error
        @eval_failed << fen
        @active_eval_fen = nil
        release_coach_engine
      end
    end

    private def take_arrived_notes : Nil
      coach = @coach || return
      coach.poll_notes.each do |entry|
        key = entry[0]
        text = entry[1]
        if text && !text.empty?
          @move_notes[key] = text
        else
          @note_failed << key
        end
      end
    end

    private def drive_wanted_note : Nil
      return unless @notes_enabled
      coach = ensure_coach || return
      fen = @wanted_note_fen || return
      return if @move_notes.has_key?(fen) || @note_requested.includes?(fen) || @note_failed.includes?(fen)
      return if coach.note_busy?

      input = @note_inputs[fen]? || return
      return unless PlayThrough.note_ready?(@evaluations, fen, @wanted_note_since, Time.instant)

      context = PlayThrough.note_context(input, @evaluations, @scenario)
      if coach.request_note(fen, PlayThrough::MOVE_NOTE_QUESTION, context)
        @note_requested << fen
      end
    end

    private def debrief_note_key : String
      "scenario-debrief-#{@scenario_attempt}"
    end

    private def maybe_send_scenario_debrief : Nil
      return unless @debrief_pending && @notes_enabled
      scenario = @scenario || return
      key = debrief_note_key
      return if @note_requested.includes?(key) || @move_notes.has_key?(key)

      coach = ensure_coach || return
      return if coach.note_busy? || !end_eval_ready_or_failed?

      recompute_scenario_summary
      summary = @scenario_summary || return
      context = PlayThrough.debrief_context(scenario, summary)
      if coach.request_note(key, PlayThrough::SCENARIO_DEBRIEF_QUESTION, context, 150)
        @note_requested << key
        @debrief_pending = false
      end
    end

    # Debrief waits for the end-position eval (so quoted numbers are real),
    # or goes ahead without numbers when local eval failed and never will.
    private def end_eval_ready_or_failed? : Bool
      end_fen = @scenario_end_fen || return true
      @evaluations.has_key?(end_fen) || @eval_failed.includes?(end_fen)
    end

    private def poll_scenario_eval(screen : Cui::Frame) : Nil
      screen.request_frames if @coach_engine || !@eval_queue.empty? || @coach.try(&.note_busy?)
      poll_scenario_coach
    end

    private def release_coach_engine : Nil
      @coach_engine.try(&.close)
      @coach_engine = nil
      @active_eval_fen = nil
    end

    private def recompute_scenario_summary : Nil
      scenario = @scenario || return
      return unless scenario_finished?

      result = @scenario_end_result || PlayThrough.pgn_result_for(@game)
      baseline = player_pawns_at(scenario.fen) || scenario.baseline_pawns
      @scenario_summary = PlayThrough.evaluate(scenario, @scenario_first_move_san,
        player_pawns_at(@key_move_after_fen), result, player_pawns_at(@scenario_end_fen), baseline)
    end

    private def note_balloon_entry : CoachPanel::Entry
      if scenario_finished? && (summary = @scenario_summary)
        return {scenario_balloon_text(summary), false}
      end

      # At the live end of play (thinking about your next move), keep your
      # latest human move's note on screen even after the bot has answered.
      # While browsing earlier positions, show the note for the position
      # under the cursor if there is one.
      target_fen = cursor_note_target_fen
      if target_fen && (note = @move_notes[target_fen]?)
        return {note, false}
      end

      text = local_balloon_text_for_target(target_fen)
      if target_fen && coach_note_pending_for?(target_fen)
        text = "#{text}\n#{Lang.t("reading the game…")}"
      end
      {text, false}
    end

    private def cursor_note_target_fen : String?
      cursor_fen = board_state.position.fen
      if @game.ply < @game.size
        return cursor_fen if @note_inputs.has_key?(cursor_fen) || @move_notes.has_key?(cursor_fen)
        return
      end

      # Live end: prefer the position right after your move if it is on the
      # board, otherwise your latest human move's position.
      return cursor_fen if @note_inputs.has_key?(cursor_fen)
      @last_human_note_fen
    end

    private def local_balloon_text_for_target(target_fen : String?) : String
      unless target_fen
        if @game.ply.zero?
          if scenario = @scenario
            return scenario.goal.label(scenario.baseline_pawns)
          end
          return Lang.t("Play your move — coach notes appear here as you play.")
        end
        return Lang.t("Move %{n} of %{m}", n: board_state.move_number, m: board_state.move_total)
      end

      if input = @note_inputs[target_fen]?
        return PlayThrough.local_move_line(input.san, player_pawns_at(target_fen))
      end
      if pawns = player_pawns_at(target_fen)
        return Lang.t("Score for you: %{eval}", eval: PlayThrough.format_pawns(pawns))
      end
      Lang.t("Move %{n} of %{m}", n: board_state.move_number, m: board_state.move_total)
    end

    private def scenario_balloon_text(summary : PlayThrough::OutcomeSummary) : String
      parts = [summary.lines.join("\n")]
      key = debrief_note_key
      if debrief = @move_notes[key]?
        parts << debrief
      elsif @notes_enabled && !@note_failed.includes?(key) && @coach_config
        parts << Lang.t("reading the game…")
      end
      parts.join("\n\n")
    end

    private def coach_note_pending_for?(fen : String) : Bool
      return false unless @coach_config && @notes_enabled
      return false if @note_failed.includes?(fen) || @move_notes.has_key?(fen)

      @note_requested.includes?(fen) || @wanted_note_fen == fen
    end

    # ------------------------------------------------------------------
    # The opponent

    # What the opponent knows of the game right now: whose side is
    # whose, the moves, and which one was just played.
    def opponent_context : String
      moves = @game.moves.first(@game.ply)
      listing = moves.each_slice(2).with_index(1).map do |pair, number|
        "#{number}. #{pair.join(" ")}"
      end.join("  ")
      String.build do |io|
        io << "A practice game. "
        io << (opponent_side.white? ? "You play White" : "You play Black")
        io << " and the human #{@user} plays #{@my_side.white? ? "White" : "Black"}. "
        io << "You are speaking to them across the board.\n"
        io << "Moves so far: #{listing}\n" unless moves.empty?
        if moves.empty?
          io << "Nothing has been played yet; it is #{@my_side.white? ? "the human's" : "your"} move.\n"
        else
          io << "Just played: #{last_move_description}\n"
          io << "It is now #{@game.position.side_to_move == @my_side ? "the human's" : "your"} turn. "
          io << "Say nothing about what you are about to play, and never name a move of yours that is not in the list.\n"
        end
        if @game.start_fen != Position::START
          io << "Play-through from a custom starting position; move numbers follow its starting FEN, and only moves after that start are listed.\n"
        end
        io << "Position (FEN): #{@game.position.fen}\n"
        # The opponent's own plies: the first, third, ... when it is
        # White, the others when it is Black.
        mine = moves.each_with_index.select { |_, index| index.even? == opponent_side.white? }
        io << "Your own moves, already played: #{mine.map { |san, _| san }.join(", ")}. " unless mine.empty?
        io << "The opening you are in follows from the moves on the board, not from anything you planned.\n"
        if label = @opening_label || @game.opening_label
          io << "Opening: #{label}\n"
        end
        if over = @over
          io << "The game is over: #{Lang.outcome(over)}.\n"
        end
      end
    end

    private def opponent_side : Side
      @my_side.opposite
    end

    # The last move, as the opponent should refer to it.
    private def last_move_description : String
      san = @game.moves[@game.size - 1]?
      return "an unknown move" unless san

      number = Scoresheet.fullmove_number(@game.white_moves_first?, @game.start_fen, @game.size)
      side = @game.position.side_to_move.opposite
      whose = side == @my_side ? "the human's move" : "your move"
      "#{whose} #{number}.#{side.white? ? "" : ".."}#{san}"
    end

    # The coach's chat: only the player's own questions go here now. Move
    # notes go to the balloon through the separate stateless note channel,
    # so banter and auto-notes never block or grow chat history.
    private def drive_coach : Nil
      coach = ensure_coach || return
      if coach.poll
        @panel.follow!
      end
    end

    private def ensure_coach : Coach?
      config = @coach_config || return
      unless @coach
        system = @scenario ? SCENARIO_QA_SYSTEM : OPPONENT_SYSTEM
        created = Coach.new(config, system: system) { coach_qa_context }
        @coach = created
        @panel.coach = created
      end
      @coach
    end

    private def coach_qa_context : String
      base = @scenario ? scenario_qa_context : opponent_context
      if evaluation = @evaluations[@game.position.fen]?
        score = evaluation.score.for(@my_side).pawns
        "#{base}\nPosition score for the human now (engine): #{PlayThrough.format_pawns(score)} pawns.\n"
      else
        base
      end
    end

    private def scenario_qa_context : String
      moves = @game.moves.first(@game.ply)
      listing = moves.each_slice(2).map(&.join(" ")).join("  ")
      lines = [
        "Scenario play-through. The player (you) plays #{@my_side.white? ? "White" : "Black"} and is asking the coach.",
        "Move numbers follow the starting FEN; moves played so far after the start: #{listing}",
        "Position currently on the player's board (FEN): #{board_state.position.fen}",
      ]
      if scenario = @scenario
        lines << "Scenario goal: #{scenario.goal.label(scenario.baseline_pawns)}"
        lines << "In the original game at the start of this scenario the player played #{scenario.original_san}."
      end
      lines.join("\n")
    end

    # Everything the opponent said, for the copy dialog.
    private def copy_text : String?
      coach = @coach || return
      Coach.copy_text(coach.messages, {} of Int32 => String, @game.moves)
    end

    # ------------------------------------------------------------------
    # The drawing

    # The board and the moves share a row; the opponent's column goes
    # beside them on a wide window and under them otherwise.
    private def draw_layout(screen : Cui::Frame, viewport : LibCui::Vec2) : Nil
      # The board and the moves, on the board's own measure when there is
      # no one talking beside them.
      board = (viewport.y - 274).clamp(280, 640).to_i
      moves_h = MOVES_HEIGHT
      coach_h = 0
      wide = @coach_config && viewport.x >= WIDE_WINDOW
      if @coach_config
        available = (viewport.y - 102).to_i
        unless wide
          coach_h = {250, (available * 0.48).to_i}.max
          available -= coach_h + 16
        end
        board = (available - 58).clamp(280, 640).to_i
        moves_h = (available - 24 - 110).clamp(120, MOVES_HEIGHT).to_i
      end

      moves_h = (moves_h - 110).clamp(90, MOVES_HEIGHT) if @scenario

      screen.column(pad: 20, gap: 16) do
        screen.row(gap: 16) do
          draw_board_card(screen, board)
          screen.fixed_box(LibCui::Dir::Column, MOVES_WIDTH, gap: 12) do
            draw_status(screen)
            draw_moves(screen, moves_h)
            draw_controls(screen)
          end
          if wide
            @panel.draw(screen, COACH_WIDTH, (viewport.y - 102).to_i - 150, false)
          end
        end
        if @coach_config && !wide
          @panel.draw(screen, (viewport.x - 40).to_i, (coach_h - 160).clamp(90, coach_h), true)
        end
      end
      @panel.draw_copy_dialog(screen)
    end

    # The scoresheet keeps the move on the board in view: played moves
    # walk it along, and a jump — a clicked row or the arrow keys —
    # brings it back from wherever it was.
    private def follow_movesheet(screen : Cui::Frame, height : Int32) : Nil
      return if @followed_ply == @game.ply

      @followed_ply = @game.ply
      rows = Scoresheet.rows(@game, @game.size)
      top = Scoresheet.row_index_for_ply(rows, @game.ply) * ROW_HEIGHT
      bottom = top + ROW_HEIGHT * ROWS_IN_VIEW - height
      screen.scroll_to("practice-moves", {top, bottom, 0.0}.max)
    end

    private def draw_board_card(screen : Cui::Frame, board_size : Int32) : Nil
      update_captured
      screen.card(pad: 12) do
        screen.column(gap: 6) do
          screen.row(gap: 8) do
            @eval_bar.draw(screen, board_size) if @eval_visible
            area = draw_board(screen, board_size)
            click(area) if area
          end
          draw_captured(screen, board_size)
        end
      end
    end

    # Who has taken what, as on the review's board: the leader shows the
    # difference.
    private def draw_captured(screen : Cui::Frame, board_size : Int32) : Nil
      screen.row(gap: 8) do
        if @captured_w.kinds.present?
          @captured_w.draw(screen, CapturedRow.size_for(@captured_w.kinds.size, board_size + 12, @material_lead.positive?))
          if @material_lead.positive?
            screen.text("+#{@material_lead}", nowrap: true, font: LibCui::Font::Mono,
              color: screen.token_color(LibCui::Token::TextSecondary))
          end
        end
        screen.spacer
        if @captured_b.kinds.present?
          if @material_lead.negative?
            screen.text("+#{-@material_lead}", nowrap: true, font: LibCui::Font::Mono,
              color: screen.token_color(LibCui::Token::TextSecondary))
          end
          @captured_b.draw(screen, CapturedRow.size_for(@captured_b.kinds.size, board_size + 12, @material_lead.negative?))
        end
      end
    end

    # What has been captured by the position on the board.
    private def update_captured : Nil
      by_white = [] of Kind
      by_black = [] of Kind
      (1..@game.ply).each do |ply|
        move = @game.move_at(ply) || next
        captured = move.captured || next
        (ply.odd? == @game.white_moves_first? ? by_white : by_black) << captured
      end
      by_white.sort_by! { |kind| Review::PIECE_VALUES[kind] }
      by_black.sort_by! { |kind| Review::PIECE_VALUES[kind] }
      @captured_w.kinds = by_white
      @captured_b.kinds = by_black
      @material_lead = by_white.sum { |kind| Review::PIECE_VALUES[kind] } -
                       by_black.sum { |kind| Review::PIECE_VALUES[kind] }
    end

    # The played move glides onto its square.
    private def glide_last : Nil
      @flight = nil
      ply = @game.ply
      return unless ply > 0

      move = @game.move_at(ply) || return
      piece = @game.position.piece_on(move.to) || return
      captured = move.captured.try { |kind| Piece.new(piece.side.opposite, kind) }
      @flight = Flight.new(move, piece, captured, false, Time.instant)
    end

    # The undone move glides back to the square it came from. Undoing
    # the first pair lands on ply 0, where the move to fly is still the
    # game's first, so there is no early return for it.
    private def glide_back : Nil
      @flight = nil
      move = @game.move_at(@game.ply + 1) || return
      piece = Piece.new(@game.position.piece_on(move.from).try(&.side) || @my_side, move.piece)
      @flight = Flight.new(move, piece, nil, true, Time.instant)
    end

    # One snapshot of the practice position, rebuilt whenever the game
    # object, cursor or length changes — including mid-frame clicks,
    # undos and arrow-key browsing — so no view reads a stale position.
    private def board_state : BoardState
      key = {@game.object_id, @game.ply, @game.size}
      if cached = @board_state_cache
        return cached if @board_state_key == key
      end
      built = BoardState.of(@game)
      @board_state_key = key
      @board_state_cache = built
      built
    end

    private def draw_board(screen : Cui::Frame, size : Int32) : Square?
      state = board_state
      position = state.position
      board = Board.new(position.fen)
      board.piece_set = @pieces
      board.flipped = @my_side.black?
      board.flight = @flight
      board.last_move = state.last_move.try { |move| {move.from, move.to} }
      if from = @selected
        board.selected = from
        board.marks = position.legal_moves.select { |move| move.from == from }.map(&.to)
      end
      board.draw(screen, size)
    end

    private def draw_status(screen : Cui::Frame) : Nil
      if scenario = @scenario
        draw_scenario_panel(screen, scenario)
      end
      if over = @over
        screen.text(Lang.outcome(over), font: LibCui::Font::Mono)
        if @scenario.nil?
          @review_pgn = to_pgn if screen.button(Lang.t("Review this game"), variant: LibCui::ButtonVariant::Primary)
        end
      elsif @scenario_stopped
        screen.text(Lang.t("Play-through ended"), font: LibCui::Font::Mono)
      elsif waiting?
        screen.row(gap: 8) do
          screen.spinner(12)
          screen.text(Lang.t("The engine is thinking…"), nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
        end
      elsif @game.ply < @game.size
        screen.text(Lang.t("Move %{n} of %{m}", n: board_state.move_number, m: board_state.move_total), font: LibCui::Font::Mono)
      else
        screen.text(Lang.t("Your move"), font: LibCui::Font::Mono)
      end
      if label = @opening_label || @game.opening_label
        screen.text(label, size: 12, nowrap: true,
          color: screen.token_color(LibCui::Token::TextSecondary))
      end
    end

    # The explorer is asked once the game has enough of a shape to
    # have an opening; its answer lands here on some later frame.
    private def poll_openings : Nil
      if @opening_label.nil? && @openings.nil? && @game.ply >= 6
        @openings = Openings::Lookup.new
        @openings.try(&.start(@game))
      end
      if found = @openings.try(&.poll)
        @opening_label = found
      end
    end

    LABEL_CELL_WIDTH =  40
    MOVE_CELL_WIDTH  = 104

    private def draw_moves(screen : Cui::Frame, height : Int32 = MOVES_HEIGHT) : Nil
      screen.card(pad: 12) do
        @moves_height = height
        screen.scroll(id: "practice-moves", height: height) do
          screen.column(gap: 0) do
            screen.row(gap: 8) do
              fixed_text_cell(screen, "#", LABEL_CELL_WIDTH)
              fixed_text_cell(screen, Lang.t("White"), MOVE_CELL_WIDTH)
              fixed_text_cell(screen, Lang.t("Black"), MOVE_CELL_WIDTH)
            end
            # The whole played game, with the cursor on it: a clicked
            # move goes there — past moves are browsed, not undone.
            # Rows come from Scoresheet so custom FEN starts keep their
            # real fullmove numbers and White/Black columns.
            Scoresheet.rows(@game, @game.size).each_with_index do |row, row_index|
              screen.row(gap: 8, height: ROW_HEIGHT,
                background_color: row_index.odd? ? CLEAR : ROW_TINT) do
                screen.fixed_box(LibCui::Dir::Row, LABEL_CELL_WIDTH, gap: 0) do
                  screen.text(row.label, font: LibCui::Font::Mono, nowrap: true,
                    color: screen.token_color(LibCui::Token::TextMuted))
                end
                draw_move_cell(screen, row.white_ply)
                draw_move_cell(screen, row.black_ply)
              end
            end
          end
        end
      end
    end

    private def fixed_text_cell(screen : Cui::Frame, text : String, width : Int32) : Nil
      screen.fixed_box(LibCui::Dir::Row, width, gap: 0) do
        screen.text(text, font: LibCui::Font::Mono, size: 12, nowrap: true,
          color: screen.token_color(LibCui::Token::TextMuted))
      end
    end

    private def draw_move_cell(screen : Cui::Frame, ply : Int32?) : Nil
      screen.fixed_box(LibCui::Dir::Row, MOVE_CELL_WIDTH, gap: 0) do
        move_ply = ply || return
        san = @game.moves[move_ply - 1]? || return
        variant = move_ply == @game.ply ? LibCui::ButtonVariant::Primary : LibCui::ButtonVariant::Ghost
        # CUI knows a button by its text: the ply rides after "###".
        if screen.button("#{san}###practice-#{move_ply}", variant: variant)
          browsing = @game.ply < @game.size
          @game.goto(move_ply)
          unless browsing
            glide_last if move_ply < @game.size
            glide_back if move_ply == @game.size
          end
        end
      end
    end

    private def draw_controls(screen : Cui::Frame) : Nil
      screen.row(gap: 8) do
        if screen.icon_button(Cui::CUI_ICON_CHEVRON_LEFT, Lang.t("Previous move"), disabled: @game.ply.zero?)
          @game.back
          glide_back
        end
        if screen.icon_button(Cui::CUI_ICON_CHEVRON_RIGHT, Lang.t("Next move"), disabled: @game.ply >= @game.size)
          @game.forward
          glide_last
        end
        undo if screen.button(Lang.t("Undo"), disabled: !undo_allowed?)
        resign if screen.button(Lang.t("Resign"), disabled: !resign_allowed?)
      end
      if @scenario
        draw_scenario_rows(screen)
      else
        draw_regular_rows(screen)
      end
      draw_toggles(screen)
    end

    private def draw_scenario_rows(screen : Cui::Frame) : Nil
      screen.row(gap: 8) do
        restart_scenario if screen.button(Lang.t("Restart position"))
        pick_target_elo(screen)
      end
    end

    private def draw_regular_rows(screen : Cui::Frame) : Nil
      screen.row(gap: 8) do
        new_game if screen.button(Lang.t("New game"))
        pick_difficulty(screen)
        pick_colour(screen)
      end
    end

    private def draw_toggles(screen : Cui::Frame) : Nil
      # A checkbox node from the C layer crashes here; a state-shown
      # button says the same thing and never does.
      @eval_visible = !@eval_visible if screen.button(@eval_label,
                                          variant: @eval_visible ? LibCui::ButtonVariant::Primary : LibCui::ButtonVariant::Ghost)
      return unless @scenario

      label = @notes_enabled ? Lang.t("Coach notes: on") : Lang.t("Coach notes: off")
      if screen.button(label, variant: @notes_enabled ? LibCui::ButtonVariant::Secondary : LibCui::ButtonVariant::Ghost)
        @notes_enabled = !@notes_enabled
      end
    end

    # Undo is offered when the game is under way and the engine is not
    # holding a move that would land on the board after it.
    private def undo_allowed? : Bool
      !@thinking && @held.nil? && @over.nil? && !@scenario_stopped && @game.size >= 2
    end

    # Resigning is offered once the game has begun: with White there is
    # nothing to resign to before the first move.
    private def resign_allowed? : Bool
      @over.nil? && !@scenario_stopped && !(@game.ply.zero? && @my_side.white?)
    end

    private def pick_difficulty(screen : Cui::Frame) : Nil
      title = if @elo_mode && (elo = @target_elo)
                "~#{elo} Elo "
              else
                "#{Lang.t("Full strength")} "
              end
      screen.menu(title) do
        PlayThrough::PRACTICE_ELO_MENU.each do |target|
          self.target_elo = target if screen.menu_item("~#{target} Elo", checked: @elo_mode && @target_elo == target)
        end
        if screen.menu_item(Lang.t("Full strength"), checked: @elo_mode && @target_elo.nil?)
          self.target_elo = nil
        end
      end
    end

    private def pick_colour(screen : Cui::Frame) : Nil
      name = @my_side.white? ? Lang.t("White") : Lang.t("Black")
      screen.menu("#{name} ") do
        {% for side in %w[White Black] %}
          chosen = {{ side }} == "White" ? Side::White : Side::Black
          if screen.menu_item(Lang.t({{ side }}), checked: @my_side == chosen) && @my_side != chosen
            @my_side = chosen
            new_game
          end
        {% end %}
      end
    end

    private def pick_target_elo(screen : Cui::Frame) : Nil
      current = @target_elo ? "~#{@target_elo}" : Lang.t("Full strength")
      screen.menu("#{current} ") do
        PlayThrough::PRACTICE_ELO_MENU.each do |elo|
          if screen.menu_item("~#{elo}", checked: @elo_mode && @target_elo == elo)
            self.target_elo = elo
          end
        end
        if screen.menu_item(Lang.t("Full strength"), checked: @elo_mode && @target_elo.nil?)
          self.target_elo = nil
        end
      end
    end

    private def draw_scenario_panel(screen : Cui::Frame, scenario : PlayThrough::Scenario) : Nil
      screen.card(pad: 10, gap: 6) do
        screen.text(scenario.goal.label(scenario.baseline_pawns), size: 12)
        strength = scenario.target_elo ? "~#{scenario.target_elo}" : Lang.t("Full strength")
        screen.text(Lang.t("Opponent target: %{strength}", strength: strength), size: 12,
          color: screen.token_color(LibCui::Token::TextSecondary))
        screen.text(Lang.t("In the game you played %{san}.", san: scenario.original_san), size: 12,
          color: screen.token_color(LibCui::Token::TextSecondary))
        screen.row(gap: 6, wrap: true) do
          unless scenario_finished?
            if screen.button(Lang.t("End & score"), disabled: @scenario_first_move_san.nil?)
              finish_scenario
            end
          end
          if @game.moves.present?
            if screen.button(Lang.t("Review this game"), variant: LibCui::ButtonVariant::Primary)
              @review_pgn = to_pgn
            end
          end
        end
        if PlayThrough.conversion_offer?(scenario, @game.size, player_pawns_at(@game.position.fen))
          screen.text(Lang.t("Comfortably ahead — you can end and score this now."), size: 12,
            color: screen.token_color(LibCui::Token::TextSecondary))
        end
      end
    end

    # ------------------------------------------------------------------
    # The game as PGN, for the review that follows it

    def to_pgn : String
      PlayThrough.pgn(@game)
    end
  end
end

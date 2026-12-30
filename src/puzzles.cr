require "./cui"
require "./board"
require "./board_state"
require "./game"
require "./engine"
require "./cache"
require "./trends"
require "./llm"
require "./coach_panel"
require "./play_through"
require "./puzzle_progress"
require "./lang"
require "./fonts"

module Chessclub
  # Revenge Mode: the player's own blunders, out of the verdicts cache,
  # as puzzles — find the better move you missed.
  module Puzzles
    # One puzzle: a position where the player's move cost them, the
    # engine's answer, and everything the coach needs to talk about it.
    record Puzzle, game : Game, ply : Int32, fen : String, played_san : String,
      best : Move?, best_san : String?, label : Label, loss : Float64,
      verdicts : Hash(Int32, Verdict), judgements : Hash(Int32, Judgement),
      opponent : String, played_at : String, side : Side

    # The engines whose verdicts may be in the cache: the one asked
    # for, then the built-in faile and Stockfish when it can be found.
    # No engine is started to know them.
    def self.fingerprints_known(engine_preference : String) : Array(String)
      wanted = Trends::Identity.of(engine_preference).try(&.fingerprint)
      stockfish = Trends::Identity.of("stockfish").try(&.fingerprint)
      ([wanted, FaileEngine::FINGERPRINT, stockfish].compact).uniq
    end

    # The puzzles in the given games: every own-move blunder or mistake
    # whose verdicts are cached, worst first. Games without cached
    # verdicts cost nothing and are skipped silently.
    def self.of(summaries : Array(Summary), user : String, engine_preference : String,
                depth : Int32) : Array(Puzzle)
      fingerprints = fingerprints_known(engine_preference)
      return [] of Puzzle if fingerprints.empty?

      puzzles = [] of Puzzle
      summaries.each do |summary|
        game = Game.load(summary.pgn)
        # The engine on duty first, then the others: a puzzle is the
        # position and the move an engine preferred, as good whoever
        # judged the game — a cache warmed with one engine must not
        # come to nothing because the app is running another.
        verdicts = nil
        fingerprints.each do |fingerprint|
          verdicts = VerdictsCache.load(VerdictsCache.key(fingerprint, depth, game), game)
          break if verdicts
        end
        verdicts || next
        side = summary.side_of(user) == :white ? Side::White : Side::Black
        white_first = game.white_moves_first?
        judgements = Review.of(game, verdicts)
        opponent = summary.opponent_of(user)

        (1..game.size).each do |ply|
          next unless Review.mover_of(ply, white_first) == side
          judgement = judgements[ply]? || next
          next unless judgement.label.in?(Label::Mistake, Label::Blunder)
          next unless judgement.best && judgement.best_san

          game.goto(ply - 1)
          puzzles << Puzzle.new(game, ply, game.position.fen,
            game.moves[ply - 1], judgement.best, judgement.best_san, judgement.label,
            judgement.loss, verdicts, judgements, opponent, summary.played_at, side)
        end
      rescue
        # A game that will not load is as good as absent.
        next
      end
      puzzles.sort_by! { |puzzle| -puzzle.loss }
    end
  end

  # Responsive geometry for the puzzle screen: board plus explained side
  # cards side by side when wide enough, or board over a scrollable card
  # column when narrow. Pure model so narrow/wide constraints are spec'd.
  record PuzzlesLayout, narrow : Bool, board : Int32, card_w : Int32, side_height : Int32 do
    NARROW_BELOW = 920

    def narrow? : Bool
      narrow
    end

    def self.of(vw : Int32, vh : Int32) : PuzzlesLayout
      if vw < NARROW_BELOW
        board = {vw - 64, (vh * 0.46).to_i, 560}.min.clamp(180, 560)
        card_w = (vw - 64).clamp(200, 640)
        side_height = (vh - 108).clamp(200, 2400)
        PuzzlesLayout.new(true, board, card_w, side_height)
      else
        board = {vh - 240, vw - 396}.min.clamp(220, 640)
        card_w = (vw - board - 92).clamp(280, 360)
        side_height = (vh - 120).clamp(240, 1600)
        PuzzlesLayout.new(false, board, card_w, side_height)
      end
    end
  end

  # The puzzle screen: the position on the review's own board, the
  # player's attempt checked against what the best kept, hints from a
  # mark to the coach's word.
  class PuzzlesScreen
    # A solve: the attempt keeps within half a pawn of what the best
    # move kept. Mates weigh ~20 pawns, so mating solves and being
    # mated never does.
    SOLVE_MARGIN = 0.5

    TITLE = "Puzzles"

    COLUMN_WIDTH = 320
    COACH_HEIGHT = 280

    @panel : CoachPanel
    @puzzles : Array(Puzzles::Puzzle)
    @index : Int32 = 0
    @solved : Array(Bool) = [] of Bool
    @puzzle_game : Game
    @selected : Square? = nil
    @board_state_cache : BoardState? = nil
    @board_state_key : {UInt64, Int32, Int32}? = nil
    @engine : EngineBase? = nil
    @thinking : Bool = false
    @attempt_move : Move? = nil
    @hint_stage : Int32 = 0
    @coach : Coach? = nil
    @flight : Flight? = nil
    @review_game : Game? = nil
    @mark : PieceMark
    @last_note : String? = nil
    # Play-through launcher (options dialog, one-shot scenario handoff, and
    # the result note shown back on the puzzle once it returns).
    @play_through_open : Bool = false
    @play_through_starts : Array(PlayThrough::StartPoint) = [PlayThrough::StartPoint::Before]
    @play_through_starts_labels : Array(String) = [] of String
    @play_through_start_index : Int32 = 0
    @play_through_strengths : Array(PlayThrough::StrengthOption) = [] of PlayThrough::StrengthOption
    @play_through_strength_index : Int32 = 0
    @scenario_request : PlayThrough::Scenario? = nil
    @play_through_index : Int32 = -1
    @play_through_note : String? = nil
    @play_through_note_index : Int32 = -1

    # While there is nothing to solve, the cache is looked at again this
    # often: the background warm-up may still be judging the games.
    RECHECK = 2.seconds

    @summaries : Array(Summary)
    @checked_at : Time::Instant = Time.instant

    def initialize(@summaries : Array(Summary), @pieces : PieceSet, @depth : Int32,
                   @engine_preference : String, @user : String, @coach_config : Coach::Config?)
      @mark = PieceMark.new(pieces, Piece.from_fen('N'))
      @puzzles = Puzzles.of(summaries, @user, @engine_preference, @depth)
      refresh_solved
      @panel = CoachPanel.new(nil, Lang.t("no endpoint configured"))
      @puzzle_game = fresh_game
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
      drive_attempt(screen)
      # Nothing found yet: keep looking, and keep the frames coming that
      # would do the looking.
      screen.request_wakeup(0.25_f32) if @puzzles.empty?
      recheck
      # A hint's mark and the coach's answer both need frames the idle
      # screen would never ask for.
      screen.request_frames if @thinking || @flight || (!solved? && @hint_stage >= 1) ||
                               @coach.try(&.thinking?)

      back = draw_header(screen)
      viewport = screen.viewport_size
      layout = PuzzlesLayout.of(viewport.x.to_i, viewport.y.to_i)
      layout.narrow? ? draw_narrow_body(screen, layout) : draw_wide_body(screen, layout)
      draw_play_through_dialog(screen)
      @panel.draw_copy_dialog(screen)

      escape = screen.key_pressed?(LibCui::Key::Escape) && !@play_through_open
      (back || escape) ? :back : :stay
    end

    private def draw_narrow_body(screen : Cui::Frame, layout : PuzzlesLayout) : Nil
      # Narrow: board centered above the cards in one outer vertical scroll
      # so every action stays reachable at any height.
      screen.scroll(id: "puzzles-narrow-scroll", height: layout.side_height) do
        screen.column(pad: 16, gap: 14) do
          screen.row do
            screen.spacer
            draw_board_card(screen, layout.board)
            screen.spacer
          end
          screen.row do
            screen.spacer
            screen.fixed_box(LibCui::Dir::Column, layout.card_w, gap: 0) do
              draw_cards_column(screen, layout.card_w)
            end
            screen.spacer
          end
        end
      end
    end

    private def draw_wide_body(screen : Cui::Frame, layout : PuzzlesLayout) : Nil
      screen.row(pad: 20, gap: 16) do
        draw_board_card(screen, layout.board)
        screen.fixed_box(LibCui::Dir::Column, layout.card_w, gap: 0) do
          screen.scroll(id: "puzzle-side-cards", height: layout.side_height) do
            draw_cards_column(screen, layout.card_w)
          end
        end
      end
    end

    private def draw_cards_column(screen : Cui::Frame, width : Int32) : Nil
      screen.column(gap: 12) do
        draw_status(screen)
        draw_controls(screen)
        @panel.draw(screen, width - 4, COACH_HEIGHT, false) if @coach
      end
    end

    # The games' verdicts may have arrived since the screen opened — the
    # warm-up judges in the background — so an empty screen looks again.
    private def recheck : Nil
      return unless @puzzles.empty?
      return if (Time.instant - @checked_at) < RECHECK

      @checked_at = Time.instant
      found = Puzzles.of(@summaries, @user, @engine_preference, @depth)
      return if found.empty?

      @puzzles = found
      refresh_solved
      @puzzle_game = fresh_game
    end

    # For the spec: how many puzzles there are, and the next look made due.
    def puzzles_count : Int32
      @puzzles.size
    end

    def look_again : Nil
      recheck
    end

    def fast_forward : Nil
      @checked_at = Time.instant - RECHECK
    end

    def close : Nil
      @engine.try(&.close)
      @engine = nil
    end

    # The current puzzle's game, once, for its ordinary review.
    def take_review_game : Game?
      asked = @review_game
      @review_game = nil
      asked
    end

    # One-shot scenario request for Shell to launch in Practice, keeping
    # this puzzles screen underneath so Back returns here.
    def take_scenario_request : PlayThrough::Scenario?
      asked = @scenario_request
      @scenario_request = nil
      asked
    end

    def open_play_through_options : Nil
      current = puzzle || return
      real_elo = PlayThrough.opponent_elo_for(current.game.headers, current.side)
      typical_elo = PlayThrough.typical_user_elo(@summaries, @user)
      @play_through_strengths = PlayThrough.strength_options(real_elo, typical_elo)
      @play_through_strength_index = PlayThrough.default_strength_index(@play_through_strengths, real_elo, typical_elo)
      starts = [PlayThrough::StartPoint::Before] of PlayThrough::StartPoint
      starts << PlayThrough::StartPoint::After if PlayThrough.after_mistake_fen(current.fen, current.played_san)
      @play_through_starts = starts
      @play_through_starts_labels = starts.map(&.label)
      @play_through_start_index = 0
      @play_through_open = true
    end

    # Build the scenario for the current puzzle from chosen options
    # (headless-friendly so specs exercise the exact dialog bridge).
    def build_scenario_for(start_point : PlayThrough::StartPoint, strength : PlayThrough::StrengthOption) : PlayThrough::Scenario?
      current = puzzle || return
      after_fen = PlayThrough.after_mistake_fen(current.fen, current.played_san)
      baseline = current.verdicts[current.ply - 1]?.try(&.score.for(current.side).pawns)
      after_pawns = current.verdicts[current.ply]?.try(&.score.for(current.side).pawns)
      white_name = current.side.white? ? @user : current.opponent
      black_name = current.side.black? ? @user : current.opponent
      source = PlayThrough::Source.new(current.fen, after_fen, current.side, baseline, after_pawns,
        current.played_san, current.label.label_name, white_name, black_name,
        PlayThrough.opponent_elo_for(current.game.headers, current.side),
        PlayThrough.typical_user_elo(@summaries, @user))
      PlayThrough.build_scenario(source, start_point, strength)
    end

    def request_play_through(start_point : PlayThrough::StartPoint, strength : PlayThrough::StrengthOption) : Bool
      scenario = build_scenario_for(start_point, strength)
      return false unless scenario

      @play_through_index = @index
      @scenario_request = scenario
      @play_through_open = false
      true
    end

    # Receive how a launched play-through went (idempotent, called both
    # live while it runs and on return). Redeeming also solves the puzzle.
    def note_play_through_summary(summary : PlayThrough::OutcomeSummary?) : Nil
      return unless summary
      return unless (0...@solved.size).covers?(@play_through_index)

      @play_through_note_index = @play_through_index
      @play_through_note = if summary.redeemed
                             if solved_puzzle = @puzzles[@play_through_index]?
                               mark_solved(solved_puzzle, @play_through_index)
                             end
                             Lang.t("Play-through: redeemed!")
                           else
                             Lang.t("Play-through: tried, not redeemed yet")
                           end
    end

    private def puzzle : Puzzles::Puzzle?
      @puzzles[@index]?
    end

    private def solved? : Bool
      @index < @solved.size && @solved[@index]
    end

    # Restores solved flags from disk and opens on the first unsolved
    # puzzle (or the first one when all are solved).
    private def refresh_solved : Nil
      keys = PuzzleProgress.load
      @solved = @puzzles.map { |puzzle| keys.includes?(PuzzleProgress.key(puzzle)) }
      @index = @solved.index(false) || 0
    end

    private def mark_solved(puzzle : Puzzles::Puzzle, index : Int32) : Nil
      @solved[index] = true if (0...@solved.size).covers?(index)
      PuzzleProgress.record(puzzle)
    end

    # ------------------------------------------------------------------
    # The attempt

    private def fresh_game : Game
      game = Game.new(start_fen: puzzle.try(&.fen) || Position::START)
      if puzzle = @puzzles[@index]?
        game.headers["White"] = puzzle.side.white? ? @user : puzzle.opponent
        game.headers["Black"] = puzzle.side.black? ? @user : puzzle.opponent
      end
      game
    end

    private def click(square : Square) : Nil
      return if solved? || @thinking

      position = board_state.position
      if from = @selected
        if move = position.move(from, square)
          attempt(move)
          @selected = nil
          return
        end
      end

      piece = position.piece_on(square)
      @selected = piece && piece.side == position.side_to_move ? square : nil
    end

    private def attempt(move : Move) : Nil
      @attempt_move = move
      @puzzle_game.play(move)
      glide_last
      engine = @engine
      unless engine
        begin
          engine = EngineBase.build(@engine_preference)
        rescue ex : Engine::Error
          @attempt_move = nil
          @puzzle_game = fresh_game
          @last_note = ex.message
          return
        end
        @engine = engine
      end
      @thinking = true
      begin
        engine.evaluate(@puzzle_game.position.fen, @depth.clamp(1, engine.max_depth))
      rescue ex : Engine::Error
        fail_attempt(ex.message)
      end
    end

    private def fail_attempt(message : String?) : Nil
      @engine.try(&.close)
      @engine = nil
      @thinking = false
      @attempt_move = nil
      @puzzle_game = fresh_game
      @last_note = message
    end

    private def drive_attempt(screen : Cui::Frame) : Nil
      engine = @engine
      return unless engine && @thinking

      screen.request_frames
      begin
        if evaluation = engine.poll
          @thinking = false
          judge_attempt(evaluation)
        end
      rescue ex : Engine::Error
        fail_attempt(ex.message)
      end
    end

    private def judge_attempt(evaluation : Evaluation) : Nil
      puzzle = @puzzles[@index]?
      @attempt_move = nil
      return unless puzzle

      expected = puzzle.verdicts[puzzle.ply - 1]?.try(&.score.for(puzzle.side).pawns) || 0.0
      achieved = evaluation.score.for(puzzle.side).pawns
      if achieved + SOLVE_MARGIN >= expected
        mark_solved(puzzle, @index)
        @flight = nil
        @last_note = Lang.t("Solved! You played %{played}; the engine preferred %{best}.",
          played: puzzle.played_san, best: puzzle.best_san || "?")
      else
        # Wrong: the position comes back, the attempt's cost stays.
        @puzzle_game = fresh_game
        @selected = nil
        @flight = nil
        @last_note = Lang.t("Not yet — that loses %{loss}. Try again.",
          loss: "%.1f" % (expected - achieved))
      end
    end

    # ------------------------------------------------------------------
    # Hints and navigation

    private def hint : Nil
      return if solved?

      @hint_stage += 1 if @hint_stage < 2
      ask_coach if @hint_stage == 2
    end

    # The coach's word about the position, on the second hint.
    private def ask_coach : Nil
      puzzle = @puzzles[@index]?
      config = @coach_config
      return unless puzzle && config

      unless @coach
        @coach = Coach.new(config) { coach_context(puzzle) }
        @panel.coach = @coach
      end
      @coach.try(&.seed(Coach::HINT_QUESTION, coach_context(puzzle)))
      @panel.follow!
    end

    private def coach_context(puzzle : Puzzles::Puzzle) : String
      CoachContext.of(puzzle.game, puzzle.verdicts, puzzle.judgements, puzzle.ply,
        {} of Int32 => String, @user.presence)
    end

    private def goto_puzzle(steps : Int32) : Nil
      @index = (@index + steps).clamp(0, @puzzles.size - 1)
      @hint_stage = 0
      @selected = nil
      @flight = nil
      @puzzle_game = fresh_game
      @last_note = nil
      # A new puzzle is a new conversation.
      @coach = nil
      @panel.coach = nil
    end

    private def reveal : Nil
      puzzle = @puzzles[@index]? || return

      @hint_stage = 2
      @last_note = Lang.t("You played %{played}; the engine preferred %{best}.",
        played: puzzle.played_san, best: puzzle.best_san || "?")
      ask_coach
    end

    # ------------------------------------------------------------------
    # The drawing

    private def draw_board_card(screen : Cui::Frame, board_size : Int32) : Nil
      screen.card(pad: 12) do
        area = draw_board(screen, board_size)
        click(area) if area
      end
    end

    # One snapshot of the puzzle's position on screen, keyed to the game
    # instance, cursor and length so replacing or stepping the puzzle
    # never draws a stale board.
    private def board_state : BoardState
      key = {@puzzle_game.object_id, @puzzle_game.ply, @puzzle_game.size}
      if cached = @board_state_cache
        return cached if @board_state_key == key
      end
      built = BoardState.of(@puzzle_game)
      @board_state_key = key
      @board_state_cache = built
      built
    end

    private def draw_board(screen : Cui::Frame, size : Int32) : Square?
      state = board_state
      position = state.position
      board = Board.new(position.fen)
      board.piece_set = @pieces
      board.flipped = puzzle.try(&.side.black?) || false
      board.flight = @flight
      board.last_move = state.last_move.try { |move| {move.from, move.to} }
      apply_hint(board)
      if from = @selected
        board.selected = from
        board.marks = position.legal_moves.select { |move| move.from == from }.map(&.to)
      end
      board.draw(screen, size)
    end

    private def apply_hint(board : Board) : Nil
      mark = hint_mark_for || return
      board.hint_square = mark[0]
      board.hint = mark unless mark[0] == mark[1]
    end

    # Hint stage 1 marks the piece to move; stage 2 points at the square.
    private def hint_mark_for : Tuple(Square, Square)?
      puzzle = @puzzles[@index]?
      return if solved?

      best = puzzle.try(&.best) || return
      return unless @hint_stage >= 1

      @hint_stage == 1 ? {best.from, best.from} : {best.from, best.to}
    end

    private def draw_status(screen : Cui::Frame) : Nil
      if @puzzles.empty?
        screen.card(pad: 12, gap: 6) do
          screen.text(Lang.t("No puzzles yet in your last %{n} games. They come from games the engine has judged: review one, or let the background warm-up finish.",
            n: @summaries.size), size: 13)
        end
        return
      end

      if puzzle = @puzzles[@index]?
        screen.card(pad: 12, gap: 6) do
          screen.row(gap: 8, align: 1) do
            screen.text(Lang.t("Puzzle %{n} of %{m}", n: @index + 1, m: @puzzles.size), size: 14)
            screen.spacer
            screen.badge(Lang.t("solved %{k} of %{m}", k: @solved.count { |done| done }, m: @puzzles.size),
              tone: LibCui::Tone::Neutral, small: true)
          end
          screen.text(Lang.t("Your %{label} as %{colour} — find the better move.",
            label: puzzle.label.label_name,
            colour: puzzle.side.white? ? Lang.t("White") : Lang.t("Black")),
            size: 12, color: screen.token_color(LibCui::Token::TextSecondary))
          if note = @last_note
            screen.text(note, size: 12, color: screen.token_color(LibCui::Token::TextSecondary))
          end
          if @play_through_note_index == @index && (pt_note = @play_through_note)
            screen.text(pt_note, size: 12, color: screen.token_color(LibCui::Token::TextSecondary))
          end
        end
      end
    end

    private def draw_controls(screen : Cui::Frame) : Nil
      screen.card(pad: 12, gap: 8) do
        screen.text(Lang.t("Solve the position"), size: 12, color: screen.token_color(LibCui::Token::TextMuted))
        screen.row(gap: 8, wrap: true) do
          hint if screen.button(Lang.t("Hint"), variant: LibCui::ButtonVariant::Secondary, disabled: solved? || @puzzles.empty?)
          reveal if screen.button(Lang.t("Show solution"), disabled: @puzzles.empty?)
        end
        screen.text(Lang.t("Hints highlight the piece, then the square. Show solution reveals the answer, or skip to the next puzzle."),
          size: 12, color: screen.token_color(LibCui::Token::TextMuted))
        screen.separator
        screen.row(gap: 8, align: 1, wrap: true) do
          skip_puzzle if screen.button(Lang.t("Skip"), disabled: !can_skip_puzzle?)
          screen.spacer
          if screen.icon_button(Cui::CUI_ICON_CHEVRON_LEFT, Lang.t("Previous puzzle"), disabled: @index.zero? || @puzzles.empty?)
            goto_puzzle(-1)
          end
          if screen.icon_button(Cui::CUI_ICON_CHEVRON_RIGHT, Lang.t("Next puzzle"), disabled: @index >= @puzzles.size - 1 || @puzzles.empty?)
            goto_puzzle(1)
          end
        end
      end

      screen.card(pad: 12, gap: 8) do
        screen.text(Lang.t("Go deeper"), size: 12, color: screen.token_color(LibCui::Token::TextMuted))
        open_play_through_options if screen.button(Lang.t("Play through…"), variant: LibCui::ButtonVariant::Primary, disabled: @puzzles.empty?, full_width: true)
        screen.text(Lang.t("Practise this position against an opponent at your level. Convert the advantage or fight back, with coach notes as you play."),
          size: 12, color: screen.token_color(LibCui::Token::TextMuted))
        screen.separator
        @review_game = puzzle.try(&.game) if screen.button(Lang.t("Review this game"), variant: LibCui::ButtonVariant::Outline, disabled: @puzzles.empty?, full_width: true)
        screen.text(Lang.t("Open the full game review to see what happened next and how the whole game was graded."),
          size: 12, color: screen.token_color(LibCui::Token::TextMuted))
      end
    end

    private def can_skip_puzzle? : Bool
      @index < @puzzles.size - 1
    end

    private def skip_puzzle : Nil
      return unless can_skip_puzzle?

      goto_puzzle(1)
    end

    private def draw_play_through_dialog(screen : Cui::Frame) : Nil
      return unless @play_through_open

      current = puzzle
      unless current
        @play_through_open = false
        return
      end
      real_elo = PlayThrough.opponent_elo_for(current.game.headers, current.side)
      typical_elo = PlayThrough.typical_user_elo(@summaries, @user)
      screen.dialog(Lang.t("Play through this position"), pointerof(@play_through_open),
        Lang.t("Play out from this position against an opponent of the chosen level. It answers fresh, not with the game's script.")) do
        screen.text(Lang.t("In the game you played %{san}.", san: current.played_san), size: 12)
        screen.segmented("play-through-start", @play_through_starts_labels,
          pointerof(@play_through_start_index), full_width: true)
        screen.text(Lang.t("Opponent strength"), size: 12, color: screen.token_color(LibCui::Token::TextSecondary))
        screen.row(gap: 6, wrap: true) do
          @play_through_strengths.each_with_index do |option, option_index|
            variant = option_index == @play_through_strength_index ? LibCui::ButtonVariant::Primary : LibCui::ButtonVariant::Secondary
            if screen.button(option.label(real_elo, typical_elo), variant: variant)
              @play_through_strength_index = option_index
            end
          end
        end
        if selected = @play_through_strengths[@play_through_strength_index]?
          screen.text(selected.full_label(real_elo, typical_elo), size: 12,
            color: screen.token_color(LibCui::Token::TextSecondary))
        end
        screen.dialog_footer do
          screen.spacer
          if screen.button(Lang.t("Start play-through"), variant: LibCui::ButtonVariant::Primary)
            start_point = @play_through_starts[@play_through_start_index]? || PlayThrough::StartPoint::Before
            if strength = @play_through_strengths[@play_through_strength_index]?
              request_play_through(start_point, strength)
            end
          end
        end
      end
    end

    # The played move glides onto its square.
    private def glide_last : Nil
      @flight = nil
      ply = @puzzle_game.ply
      return unless ply > 0

      move = @puzzle_game.move_at(ply) || return
      piece = @puzzle_game.position.piece_on(move.to) || return
      captured = move.captured.try { |kind| Piece.new(piece.side.opposite, kind) }
      @flight = Flight.new(move, piece, captured, false, Time.instant)
    end
  end
end

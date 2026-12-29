require "./cui"
require "./board"
require "./board_state"
require "./game"
require "./engine"
require "./cache"
require "./trends"
require "./llm"
require "./coach_panel"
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
    @solved : Array(Bool)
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

    # While there is nothing to solve, the cache is looked at again this
    # often: the background warm-up may still be judging the games.
    RECHECK = 2.seconds

    @summaries : Array(Summary)
    @checked_at : Time::Instant = Time.instant

    def initialize(@summaries : Array(Summary), @pieces : PieceSet, @depth : Int32,
                   @engine_preference : String, @user : String, @coach_config : Coach::Config?)
      @mark = PieceMark.new(pieces, Piece.from_fen('N'))
      @puzzles = Puzzles.of(summaries, @user, @engine_preference, @depth)
      @solved = Array.new(@puzzles.size, false)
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
      screen.request_frames if @puzzles.empty?
      recheck
      # A hint's mark and the coach's answer both need frames the idle
      # screen would never ask for.
      screen.request_frames if @thinking || @flight || (!solved? && @hint_stage >= 1) ||
                               @coach.try(&.thinking?)

      back = draw_header(screen)
      viewport = screen.viewport_size
      board = (viewport.y - 240).clamp(280, 640).to_i
      screen.row(pad: 20, gap: 16) do
        draw_board_card(screen, board)
        screen.fixed_box(LibCui::Dir::Column, COLUMN_WIDTH, gap: 12) do
          draw_status(screen)
          draw_controls(screen)
          @panel.draw(screen, COLUMN_WIDTH, COACH_HEIGHT, false) if @coach
        end
      end
      @panel.draw_copy_dialog(screen)

      back || screen.key_pressed?(LibCui::Key::Escape) ? :back : :stay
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
      @solved = Array.new(found.size, false)
      @index = 0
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

    private def puzzle : Puzzles::Puzzle?
      @puzzles[@index]?
    end

    private def solved? : Bool
      @index < @solved.size && @solved[@index]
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
        @solved[@index] = true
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
      if hint_mark = hint_mark_for
        board.hint = hint_mark
      end
      if from = @selected
        board.selected = from
        board.marks = position.legal_moves.select { |move| move.from == from }.map(&.to)
      end
      board.draw(screen, size)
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
        screen.text(Lang.t("No puzzles yet in your last %{n} games. They come from games the engine has judged: review one, or let the background warm-up finish.",
          n: @summaries.size))
        return
      end
      if puzzle = @puzzles[@index]?
        screen.text(Lang.t("Puzzle %{n} of %{m}", n: @index + 1, m: @puzzles.size),
          font: LibCui::Font::Mono)
        screen.text(Lang.t("Your %{label} as %{colour} — find the better move.",
          label: puzzle.label.label_name,
          colour: puzzle.side.white? ? Lang.t("White") : Lang.t("Black")),
          color: screen.token_color(LibCui::Token::TextSecondary))
      end
      if note = @last_note
        screen.text(note, color: screen.token_color(LibCui::Token::TextSecondary))
      end
      screen.text(Lang.t("solved %{k} of %{m}", k: @solved.count { |done| done }, m: @puzzles.size),
        size: 12, color: screen.token_color(LibCui::Token::TextMuted))
    end

    private def draw_controls(screen : Cui::Frame) : Nil
      screen.row(gap: 8) do
        if screen.icon_button(Cui::CUI_ICON_CHEVRON_LEFT, Lang.t("Previous puzzle"), disabled: @index.zero?)
          goto_puzzle(-1)
        end
        if screen.icon_button(Cui::CUI_ICON_CHEVRON_RIGHT, Lang.t("Next puzzle"), disabled: @index >= @puzzles.size - 1)
          goto_puzzle(1)
        end
        hint if screen.button(Lang.t("Hint"), disabled: solved? || @puzzles.empty?)
        reveal if screen.button(Lang.t("Show solution"), disabled: @puzzles.empty?)
      end
      screen.row(gap: 8) do
        reveal if screen.button(Lang.t("Skip"), disabled: @puzzles.empty?)
        @review_game = puzzle.try(&.game) if screen.button(Lang.t("Review this game"), disabled: @puzzles.empty?)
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

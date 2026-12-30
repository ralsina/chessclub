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

    # Root candidates the opponent engine rates so lower-Elo policies have
    # weaker moves available to choose; analysis still uses MultiPV 3.
    CANDIDATE_LINES = 6
    TARGET_ELO_MENU = [500, 800, 1100, 1400, 1700, 2000]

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
    @target_elo : Int32? = 1400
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

    def initialize(@pieces : PieceSet, @depth : Int32, @engine_preference : String, @user : String,
                   @coach_config : Coach::Config? = nil, seed : UInt64? = nil)
      @random = seed ? Random.new(seed) : Random.new
      @mark = PieceMark.new(pieces, Piece.from_fen('N'))
      @game = fresh_game
      @panel = CoachPanel.new(nil)
      @captured_w = CapturedRow.new(pieces, Side::White)
      @captured_b = CapturedRow.new(pieces, Side::Black)
      if @coach_config
        @panel.placeholder_title = Lang.t("Your opponent is waiting to speak.")
        @panel.placeholder_body = Lang.t("It plays the other side — ask why it played what it did, or what it thinks of your position.")
        @panel.input_hint = Lang.t("Talk to your opponent…")
        @panel.note_line = -> { Lang.t("The opponent sees the board and the moves.") }
        @panel.copy_source = -> { copy_text }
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
      # Delays and glides need frames even when nothing else asks.
      update_bar
      screen.request_frames if @thinking || @held || @flight || @bar_pending || @remark_prompt ||
                               @coach.try(&.thinking?)

      back = draw_header(screen)
      viewport = screen.viewport_size
      draw_layout(screen, viewport)
      follow_movesheet(screen, @moves_height)

      browse_keys(screen)

      back || screen.key_pressed?(LibCui::Key::Escape) ? :back : :stay
    end

    # The arrow keys step back and forth through the played game.
    private def browse_keys(screen : Cui::Frame) : Nil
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
    # Default target Elo for a new practice game from the player's own
    # recent rated-game headers (median rounded to nearest 50, clamped
    # 500..2000), or nil when no Elo headers are known.
    def self.typical_user_elo(summaries : Array(Summary), user : String) : Int32?
      elos = [] of Int32
      summaries.each do |summary|
        elo = summary.side_of(user) == :white ? summary.white_elo : summary.black_elo
        elos << elo if elo && elo >= 100
      end
      return if elos.empty?

      elos.sort!
      median = elos[elos.size // 2]
      ((median.to_f / 50.0).round.to_i * 50).clamp(500, 2000)
    end

    getter target_elo : Int32? = 1400

    def target_elo=(@target_elo : Int32?) : Nil
    end

    def difficulty=(@difficulty : Difficulty) : Nil
      @target_elo = case @difficulty
                    in .easy? then 800
                    in .club? then 1400
                    in .full? then nil
                    end
    end

    # Take the given colour and start over.
    def play_as(side : Side) : Nil
      @my_side = side
      new_game
    end

    # ------------------------------------------------------------------
    # The game

    private def fresh_game : Game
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
      @game = fresh_game
      @openings.try(&.close)
      @openings = nil
      @opening_label = nil
      @eval_bar.show(nil)
      start_engine_turn if @my_side.black?
    end

    # Whose turn it is to move with the mouse.
    private def my_turn? : Bool
      !@over && !@held && !@thinking && @game.ply == @game.size &&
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
      return if @thinking || @held || @over || @game.size < 2

      # The moves come off for real, from the live end. The undone pair
      # flies back before the game forgets it: afterwards there is no
      # move left to fly.
      @game.goto(@game.size)
      2.times { @game.back }
      glide_back
      @game.truncate(@game.ply)
      @selected = nil
      # Any unspoken remark was about a move that just left the board.
      @remark_prompt = nil
    end

    def resign : Nil
      return if @over || (@game.ply.zero? && @my_side.white?)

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
    end

    # The board's own verdict, at the last move played.
    private def check_over : Nil
      @over = @game.outcome if @game.ply == @game.size
    end

    # ------------------------------------------------------------------
    # The engine's turns

    private def depth_for(engine : EngineBase) : Int32
      wanted = if elo = @target_elo
                 OpponentPolicy.profile_for(elo).depth
               else
                 @depth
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
    private def choose_move(lines : Array(Line)) : Move?
      if elo = @target_elo
        return OpponentPolicy.choose(@game.position, lines, OpponentPolicy.profile_for(elo), @random)
      end

      lines.each do |line|
        if move = @game.position.from_uci(line.move)
          return move
        end
      end
      nil
    end

    # ------------------------------------------------------------------
    # The opponent

    # What the opponent knows of the game right now: whose side is
    # whose, the moves, and which one was just played.
    def opponent_context : String
      moves = @game.moves.first(@game.size)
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

      number = (@game.size + 1) // 2
      side = @game.position.side_to_move.opposite
      whose = side == @my_side ? "the human's move" : "your move"
      "#{whose} #{number}.#{side.white? ? "" : ".."}#{san}"
    end

    # The opponent's word on the game, and the player's questions.
    private def drive_coach : Nil
      config = @coach_config
      return unless config

      unless @coach
        @coach = Coach.new(config, system: OPPONENT_SYSTEM) { opponent_context }
        @panel.coach = @coach
      end
      coach = @coach || return
      if coach.poll
        @panel.follow!
      end
      # One voice: while it is still talking, later moves queue up by
      # replacing the unspoken remark (the latest prompt is exact).
      if prompt = @remark_prompt
        unless coach.thinking?
          @remark_prompt = nil
          coach.seed(prompt, opponent_context)
        end
      end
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
      top = (@game.ply // 2) * ROW_HEIGHT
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
      if over = @over
        screen.text(Lang.outcome(over), font: LibCui::Font::Mono)
        @review_pgn = to_pgn if screen.button(Lang.t("Review this game"), variant: LibCui::ButtonVariant::Primary)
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

    private def draw_moves(screen : Cui::Frame, height : Int32 = MOVES_HEIGHT) : Nil
      screen.card(pad: 12) do
        @moves_height = height
        screen.scroll(id: "practice-moves", height: height) do
          screen.column(gap: 0) do
            # The whole played game, with the cursor on it: a clicked
            # move goes there — past moves are browsed, not undone.
            @game.moves.each_slice(2).with_index(1) do |pair, number|
              screen.row(gap: 8, height: ROW_HEIGHT,
                background_color: number.odd? ? CLEAR : ROW_TINT) do
                screen.text("#{number}.", font: LibCui::Font::Mono, nowrap: true,
                  color: screen.token_color(LibCui::Token::TextMuted))
                {% for offset in [0, 1] %}
                  ply = (number - 1) * 2 + {{ offset }} + 1
                  if ply <= @game.size
                    variant = ply == @game.ply ? LibCui::ButtonVariant::Primary : LibCui::ButtonVariant::Ghost
                    # CUI knows a button by its text: the ply rides after "###".
                    if screen.button("#{pair[{{ offset }}]?}###practice-#{ply}", variant: variant)
                      browsing = @game.ply < @game.size
                      @game.goto(ply)
                      unless browsing
                        glide_last if ply < @game.size
                        glide_back if ply == @game.size
                      end
                    end
                  end
                {% end %}
              end
            end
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
      screen.row(gap: 8) do
        new_game if screen.button(Lang.t("New game"))
        pick_difficulty(screen)
        pick_colour(screen)
      end
      # A checkbox node from the C layer crashes here; a state-shown
      # button says the same thing and never does.
      @eval_visible = !@eval_visible if screen.button(@eval_label,
                                          variant: @eval_visible ? LibCui::ButtonVariant::Primary : LibCui::ButtonVariant::Ghost)
    end

    # Undo is offered when the game is under way and the engine is not
    # holding a move that would land on the board after it.
    private def undo_allowed? : Bool
      !@thinking && @held.nil? && @over.nil? && @game.size >= 2
    end

    # Resigning is offered once the game has begun: with White there is
    # nothing to resign to before the first move.
    private def resign_allowed? : Bool
      @over.nil? && !(@game.ply.zero? && @my_side.white?)
    end

    private def pick_difficulty(screen : Cui::Frame) : Nil
      title = (elo = @target_elo) ? "~#{elo} Elo " : "#{Lang.t("Full strength")} "
      screen.menu(title) do
        TARGET_ELO_MENU.each do |target|
          self.target_elo = target if screen.menu_item("~#{target} Elo", checked: @target_elo == target)
        end
        if screen.menu_item(Lang.t("Full strength"), checked: @target_elo.nil?)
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

    # ------------------------------------------------------------------
    # The game as PGN, for the review that follows it

    # The result the board's verdict implies, when the headers never
    # recorded one.
    private def derived_result : String
      outcome = @over || @game.outcome || return "*"

      if outcome.downcase.starts_with?("white")
        "1-0"
      elsif outcome.downcase.starts_with?("black")
        "0-1"
      else
        "1/2-1/2"
      end
    end

    def to_pgn : String
      String.build do |io|
        {"White", "Black", "Result", "Termination"}.each do |key|
          next unless value = @game.headers[key]?

          io << %([#{key} "#{value}"]\n)
        end
        io << %([TimeControl "-"]\n)
        io << "\n"
        @game.moves.first(@game.ply).each_slice(2).with_index(1) do |pair, number|
          io << "#{number}. #{pair[0]}"
          io << " #{pair[1]}" if pair.size > 1
          io << ' '
        end
        io << (@game.headers["Result"]? || derived_result)
      end
    end
  end
end

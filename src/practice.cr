require "./cui"
require "./board"
require "./game"
require "./engine"
require "./trends"
require "./lang"
require "./fonts"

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

    # The engine's answer never lands faster than this, so its move
    # reads as a move and not as a flicker.
    MOVE_DELAY = 0.5.seconds

    TITLE = "Practice"

    MOVES_WIDTH  = 320
    MOVES_HEIGHT = 380
    # Every second row of the scoresheet, barely tinted.
    ROW_TINT = LibCui::Color.new(r: 255_u8, g: 255_u8, b: 255_u8, a: 12_u8)
    CLEAR    = LibCui::Color.new(r: 0_u8, g: 0_u8, b: 0_u8, a: 0_u8)

    @game : Game
    @my_side : Side = Side::White
    @difficulty : Difficulty = Difficulty::Club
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
    # The opening's name, asked of the explorer once the game has
    # enough of a shape to have one.
    @openings : Openings::Lookup? = nil
    @opening_label : String? = nil

    def initialize(@pieces : PieceSet, @depth : Int32, @engine_preference : String, @user : String)
      @mark = PieceMark.new(pieces, Piece.from_fen('N'))
      @game = fresh_game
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
      # Delays and glides need frames even when nothing else asks.
      update_bar
      screen.request_frames if @thinking || @held || @flight || @bar_pending

      back = draw_header(screen)
      viewport = screen.viewport_size
      board = (viewport.y - 240).clamp(280, 640).to_i
      screen.row(pad: 20, gap: 16) do
        draw_board_card(screen, board)
        screen.fixed_box(LibCui::Dir::Column, MOVES_WIDTH, gap: 12) do
          draw_status(screen)
          draw_moves(screen)
          draw_controls(screen)
        end
      end

      if screen.key_pressed?(LibCui::Key::Left) && @game.ply > 0
        @game.back
        glide_back
      elsif screen.key_pressed?(LibCui::Key::Right) && @game.ply < @game.size
        @game.forward
        glide_last
      end

      back || screen.key_pressed?(LibCui::Key::Escape) ? :back : :stay
    end

    # Stops the engine, for when the view is left.
    def close : Nil
      @engine.try(&.close)
      @engine = nil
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

    # The engine owes a move: thinking, or holding one for the delay.
    def waiting? : Bool
      @thinking || !@held.nil?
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

      position = @game.position
      if from = @selected
        if move = position.move(from, square)
          @game.play(move)
          glide_last
          @selected = nil
          check_over
          start_engine_turn unless @over
          return
        end
      end

      piece = position.piece_on(square)
      @selected = piece && piece.side == @my_side ? square : nil
    end

    def undo : Nil
      return if @thinking || @held || @over || @game.size < 2

      # The moves come off for real, from the live end.
      @game.goto(@game.size)
      2.times { @game.back }
      @game.truncate(@game.ply)
      glide_back
      @selected = nil
    end

    def resign : Nil
      return if @over || (@game.ply.zero? && @my_side.white?)

      @over = Lang.t("You resigned")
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
          engine = EngineBase.build(@engine_preference)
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

      if evaluation = engine.poll
        @bar_pending = false
        @bar_scores[@bar_ply] = evaluation.score
        @eval_bar.show(evaluation.score) if @bar_ply == @game.ply
      end
    end

    # The bar for the position under the cursor: remembered when the
    # engine's own searches have scored it, asked for when not — but
    # never while the engine is busy with a real move.
    private def update_bar : Nil
      return unless @eval_visible

      ply = @game.ply
      if score = @bar_scores[ply]?
        @eval_bar.show(score)
      elsif !@bar_pending && !@thinking && !@held && (engine = @engine)
        @bar_pending = true
        @bar_ply = ply
        engine.evaluate(@game.position.fen, 8)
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
    end

    # Plays a held answer, once the delay has let it read as a move.
    private def apply_held_answer : Nil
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
      line = evaluation.lines.find { |candidate| @game.position.from_uci(candidate.move) }
      if move = line.try { |playable| @game.position.from_uci(playable.move) }
        browsing = @game.ply < @game.size
        @game.goto(@game.size)
        @game.play(move)
        glide_last unless browsing
        check_over
        @game.goto(browsing ? @game.ply : @game.size)
      elsif move2 = @game.position.legal_moves.first?
        # A stub engine can name a move for the wrong side; keep the
        # game alive with whatever is legal rather than stopping it.
        @game.play(move2)
        check_over
      end
      start_engine_turn unless @over || @game.position.side_to_move == @my_side
    end

    # ------------------------------------------------------------------
    # The drawing

    private def draw_board_card(screen : Cui::Frame, board_size : Int32) : Nil
      screen.card(pad: 12) do
        screen.row(gap: 8) do
          @eval_bar.draw(screen, board_size) if @eval_visible
          area = draw_board(screen, board_size)
          click(area) if area
        end
      end
    end

    # The played move glides onto its square; backwards for an undo.
    private def glide_last(backwards : Bool = false) : Nil
      @flight = nil
      ply = @game.ply
      return unless ply > 0

      move = @game.move_at(backwards ? ply + 1 : ply) || return
      piece = @game.position.piece_on(move.to) || return
      captured = move.captured.try { |kind| Piece.new(piece.side.opposite, kind) }
      @flight = Flight.new(move, piece, backwards ? nil : captured, backwards, Time.instant)
    end

    private def glide_back : Nil
      return if @game.ply.zero?

      @flight = nil
      move = @game.move_at(@game.ply + 1) || return
      piece = Piece.new(@game.position.piece_on(move.from).try(&.side) || @my_side, move.piece)
      @flight = Flight.new(move, piece, nil, true, Time.instant)
    end

    private def draw_board(screen : Cui::Frame, size : Int32) : Square?
      position = @game.position
      board = Board.new(position.fen)
      board.piece_set = @pieces
      board.flipped = @my_side.black?
      board.flight = @flight
      board.last_move = @game.last_move.try { |move| {move.from, move.to} }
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
      elsif @thinking
        screen.row(gap: 8) do
          screen.spinner(12)
          screen.text(Lang.t("The engine is thinking…"), nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
        end
      elsif @game.ply < @game.size
        screen.text(Lang.t("Move %{n} of %{m}", n: @game.ply, m: @game.size), font: LibCui::Font::Mono)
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

    private def draw_moves(screen : Cui::Frame) : Nil
      screen.card(pad: 12) do
        screen.scroll(id: "practice-moves", height: MOVES_HEIGHT) do
          screen.column(gap: 0) do
            # The whole played game, with the cursor on it: a clicked
            # move goes there — past moves are browsed, not undone.
            @game.moves.each_slice(2).with_index(1) do |pair, number|
              screen.row(gap: 8, background_color: number.odd? ? CLEAR : ROW_TINT) do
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
        undo if screen.button(Lang.t("Undo"), disabled: @thinking || !@held.nil? || !@over.nil? || @game.size < 2)
        resign if screen.button(Lang.t("Resign"), disabled: !@over.nil?)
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

    private def pick_difficulty(screen : Cui::Frame) : Nil
      screen.menu("#{@difficulty.label} ") do
        Difficulty.values.each do |difficulty|
          @difficulty = difficulty if screen.menu_item(difficulty.label, checked: difficulty == @difficulty)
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

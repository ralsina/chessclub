require "./chesscom"
require "./lichess"
require "./board"
require "./cache"
require "./trends"
require "./puzzles"
require "./fonts"

module Chessclub
  # What the games list knows about one game beyond its row: how it
  # ended on the board, what was played, and the engine's grades when
  # it has judged it.
  record Facts, fen : String, plies : Int32, opening : String?,
    accuracy : Float64?, blunders : Int32? do
    # Nothing known yet, for a game still being looked at.
    NONE = new(Position::START, 0, nil, nil, nil)

    # Reads the game itself, and its cached verdicts when there are
    # any, under whichever engine judged it.
    def self.of(summary : Summary, user : String, fingerprints : Array(String), depth : Int32) : Facts
      game = Game.load(summary.pgn)
      game.to_end
      # The opening as the headers name it; else the first moves.
      opening = game.opening_label || game.moves.first(6).each_slice(2).with_index(1)
        .map { |pair, number| "#{number}. #{pair.join(" ")}" }.join("  ")

      verdicts = nil
      fingerprints.each do |fingerprint|
        verdicts = VerdictsCache.load(VerdictsCache.key(fingerprint, depth, game), game)
        break if verdicts
      end
      return new(game.position.fen, game.size, opening, nil, nil) unless verdicts

      judgements = Review.of(game, verdicts)
      white = summary.side_of(user) == :white
      totals = Accuracy.game(judgements, game.size, game.white_moves_first?)
      accuracy = totals ? (white ? totals.white : totals.black) : nil
      side = white ? Side::White : Side::Black
      blunders = judgements.count do |ply, judgement|
        judgement.label == Label::Blunder && Review.mover_of(ply, game.white_moves_first?) == side
      end
      new(game.position.fen, game.size, opening, accuracy, blunders)
    rescue Exception
      NONE
    end
  end
end

module Chessclub
  # The screen that opens a game: the player's latest games on one of
  # the chess sites, fetched while the user watches, with an import for
  # everything else.
  class Picker
    @games : Array(Summary)? = nil
    @failed : String? = nil
    # The fetch runs in its own execution context; its answer waits here.
    @loaded : Array(Summary)? = nil
    @loaded_facts : Array(Facts) = [] of Facts
    @failed_pending : String? = nil
    @lock = Mutex.new
    # Background jobs run one per Isolated context, whose pooled thread
    # returns to the shared pool when the job finishes.
    # The game picked this frame, as PGN text.
    @picked : String? = nil
    # The import window, its PGN buffer, and what went wrong in it.
    @import_open : Bool = false
    @import_buffer : Bytes
    @import_error : String? = nil
    @mark : PieceMark
    @pieces : PieceSet
    @depth : Int32
    # What is known about each game, in the list's own order.
    @facts : Array(Facts) = [] of Facts
    # Depth the displayed facts were computed at (-1 until computed).
    @facts_depth : Int32 = -1
    # Computed facts carry the depth and game list they were built from,
    # so take_in never applies facts from an older depth or game list.
    @loaded_facts_depth : Int32 = -1
    @computed_facts : Array(Facts)? = nil
    @computed_depth : Int32 = -1
    @computed_for : Array(Summary)? = nil
    @computing_job : Int32? = nil
    @computing_depth : Int32 = -1
    @computing_for : Array(Summary)? = nil
    @job_seq : Int32 = 0
    @fetch_seq : Int32 = 0
    # Where the list starts, as laid out last frame.
    @list_top : Int32 = FIRST_TOP
    # Each game's end-position board, by its canvas id.
    @boards : Hash(String, Board) = {} of String => Board
    # The engines whose verdicts may be cached.
    @fingerprints : Array(String)
    # How wide a game's card is, and the gap between cards.
    CARD_WIDTH = 264
    CARD_GAP   =  12
    BOARD_SIZE = 104
    # The list's first frame guesses where it starts, before the row
    # above it has been laid out at all.
    FIRST_TOP = 210
    # Below this width, in the window's own points, the title and the
    # buttons cannot share a row: the title breaks into two lines and
    # the buttons crowd it.
    NARROW_ACTIONS = 640
    # The settings gear in the header was clicked this frame.
    @settings_requested : Bool = false
    # The Trends button was clicked this frame.
    @trends_requested : Bool = false
    # The Practice button was clicked this frame.
    @practice_requested : Bool = false
    # The Puzzles button was clicked this frame.
    @puzzles_requested : Bool = false

    def initialize(@user : String, @source : String = "chesscom", @pieces : PieceSet = PieceSet.open(PieceSet::BUNDLED),
                   @depth : Int32 = 10, engine_preference : String = "auto")
      @import_buffer = Bytes.new(16384)
      @mark = PieceMark.new(pieces, Piece.from_fen('N'))
      @fingerprints = Puzzles.fingerprints_known(engine_preference)
      fetch unless @user.empty?
    end

    def user : String
      @user
    end

    # Applies a settings change to piece set and depth without re-fetching
    # games from the site; take_in recomputes card facts at the new depth
    # from cached verdicts and never displays facts computed at an old depth.
    def update_context(pieces : PieceSet, depth : Int32) : Nil
      depth_changed = depth != @depth
      @pieces = pieces
      @depth = depth
      @mark = PieceMark.new(pieces, Piece.from_fen('N'))
      if depth_changed
        @lock.synchronize { @facts = [] of Facts }
      end
    end

    # The games the list shows, newest first; empty until they arrive.
    def games : Array(Summary)
      @games || [] of Summary
    end

    def trends_requested? : Bool
      asked = @trends_requested
      @trends_requested = false
      asked
    end

    def practice_requested? : Bool
      asked = @practice_requested
      @practice_requested = false
      asked
    end

    def puzzles_requested? : Bool
      asked = @puzzles_requested
      @puzzles_requested = false
      asked
    end

    def settings_requested? : Bool
      asked = @settings_requested
      @settings_requested = false
      asked
    end

    # The site the picker is shopping at, for the messages.
    private def site : String
      @source == "lichess" ? "lichess" : "chess.com"
    end

    # Asks for the player's latest games; nothing waits for it. Nobody
    # to ask for yet: the empty state below stands in.
    private def fetch : Nil
      return if @user.empty?

      @games = nil
      @failed = nil
      user = @user
      source = @source
      fetch_seq = @lock.synchronize do
        @fetch_seq += 1
        @loaded = nil
        @computed_facts = nil
        @computing_job = nil
        @failed_pending = nil
        @fetch_seq
      end
      Fiber::ExecutionContext::Isolated.new("picker") do
        games = source == "lichess" ? Lichess.latest(user) : Chesscom.latest(user)
        # Snapshot the depth once so a settings save mid-map can never
        # produce a card list mixing two depths.
        fetch_depth = @depth
        facts = games.map { |game| Facts.of(game, user, @fingerprints, fetch_depth) }
        @lock.synchronize do
          if @fetch_seq == fetch_seq
            @loaded = games
            @loaded_facts = facts
            @loaded_facts_depth = fetch_depth
          end
        end
      rescue ex : Exception
        @lock.synchronize { @failed_pending = ex.message if @fetch_seq == fetch_seq }
      end
    end

    # Draws the screen; returns the PGN of the game the player picked this
    # frame, if any.
    def frame(screen : Cui::Frame) : String?
      Fonts.install_once(screen)
      take_in
      # Both: the spinner wants every frame, and the timer brings the
      # loop back for the finished games even if a resize in the middle
      # of the loading cost it the animation.
      if loading?
        screen.request_frames
        screen.request_wakeup(0.1_f32)
      end

      @picked = nil
      draw_header(screen)
      screen.separator
      screen.column(pad: 20, gap: 12) do
        draw_actions(screen)
        draw_games(screen)
      end
      draw_import(screen)
      @picked
    end

    private def loading? : Bool
      !@user.empty? && @games.nil? && @failed.nil?
    end

    # Takes in whatever the fetch finished with, and keeps card facts at
    # the current @depth: facts computed at another depth are never shown.
    private def take_in : Nil
      @lock.synchronize do
        if games = @loaded
          @games = games
          if @loaded_facts_depth == @depth
            @facts = @loaded_facts
            @facts_depth = @loaded_facts_depth
          else
            @facts = [] of Facts
            @facts_depth = -1
          end
          @loaded = nil
        end
        if (computed = @computed_facts) && @computed_depth == @depth && @computed_for == @games
          @facts = computed
          @facts_depth = @computed_depth
          @computed_facts = nil
        end
        if failed = @failed_pending
          @failed = failed
          @failed_pending = nil
        end
      end
      if (known = @games) && !known.empty? && @facts_depth != @depth
        ensure_facts(known)
      end
    end

    # Computes card facts on the worker for `games` at one captured depth,
    # deduplicating an in-flight job for the same (games, depth). Only the
    # latest job for the latest settings may store its result.
    private def ensure_facts(games : Array(Summary)) : Nil
      depth = @depth
      user = @user
      job_id = @lock.synchronize do
        next if @computing_job && @computing_depth == depth && @computing_for == games

        @job_seq += 1
        @computing_job = @job_seq
        @computing_depth = depth
        @computing_for = games
        @job_seq
      end
      return unless job_id

      Fiber::ExecutionContext::Isolated.new("picker") do
        facts = games.map { |game| Facts.of(game, user, @fingerprints, depth) }
        @lock.synchronize do
          if @computing_job == job_id
            @computed_facts = facts
            @computed_depth = depth
            @computed_for = games
            @computing_job = nil
          end
        end
      end
    end

    private def draw_header(screen : Cui::Frame) : Nil
      screen.row(pad_left: 24, pad_right: 24, pad_top: 12, pad_bottom: 12, gap: 12) do
        @mark.draw(screen)
        Fonts.title(screen, "Chessclub")
        screen.spacer
        screen.spinner(16) if loading?
        screen.badge("@#{@user.downcase}", tone: LibCui::Tone::Info) unless @user.empty?
        @settings_requested = true if screen.icon_button(Cui::CUI_ICON_SETTINGS, Lang.t("Settings"))
        screen.badge("v#{VERSION}", tone: LibCui::Tone::Neutral)
      end
    end

    private def draw_actions(screen : Cui::Frame) : Nil
      # On a narrow window the title takes a line of its own: beside it
      # the buttons clip to "Tre…" and "Impo…".
      if screen.viewport_size.x < NARROW_ACTIONS
        screen.heading(Lang.t("Latest games"), 3)
        screen.row(gap: 8) do
          draw_buttons(screen)
        end
      else
        screen.row(gap: 8) do
          screen.heading(Lang.t("Latest games"), 3)
          screen.spacer
          draw_buttons(screen)
        end
      end
    end

    # Where the list can be opened from, and where a failed fetch is
    # tried again.
    private def draw_buttons(screen : Cui::Frame) : Nil
      @trends_requested = true if games_shown? && screen.button(Lang.t("Trends"))
      @practice_requested = true if screen.button(Lang.t("Practice"))
      @puzzles_requested = true if screen.button(Lang.t("Puzzles"))
      @import_open = true if screen.button(Lang.t("Import…"))
      fetch if @failed && screen.button(Lang.t("Try again"))
    end

    # Whether the list has games to look at: the Trends button and
    # the background warmer both ask.
    def games_shown? : Array(Summary)?
      games = @games
      games if games && !games.empty?
    end

    private def draw_games(screen : Cui::Frame) : Nil
      if @user.empty?
        # The first run, before anyone has been named: say what is
        # missing and offer the way to fix it.
        screen.column(gap: 8, height: 120) do
          screen.spacer
          screen.text(Lang.t("No username yet."), size: 14)
          screen.row(gap: 10, align: 1) do
            @settings_requested = true if screen.button(Lang.t("Open settings"), variant: LibCui::ButtonVariant::Primary)
            screen.text(Lang.t("Your games come from chess.com or lichess, whichever the settings say."),
              color: screen.token_color(LibCui::Token::TextMuted))
          end
          screen.spacer
        end
      elsif failed = @failed
        screen.alert(Lang.t("Could not fetch the games"), failed, tone: LibCui::Tone::Warning)
      elsif loading?
        screen.row(gap: 8) do
          screen.spinner(14)
          screen.text(Lang.t("Fetching @%{user}'s latest games on %{site}…", user: @user.downcase, site: site),
            nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
        end
      elsif (games = @games) && games.empty?
        screen.text(Lang.t("No games in the last two months."))
      elsif games
        # The cards fill the window: as many columns as fit, each as
        # wide as the window divided between them, and the list as tall
        # as what is left below the buttons.
        viewport = screen.viewport_size
        inner = viewport.x.to_i - 40
        columns = ((inner + CARD_GAP) // (CARD_WIDTH + CARD_GAP)).clamp(1, 8)
        card_w = (inner - (columns - 1) * CARD_GAP) // columns
        # Where the list starts is what the row above it ended at, as the
        # toolkit laid it out: the first frame guesses, and asks again.
        above = screen.last_rect
        top = above.h > 0 ? (above.y + above.h).to_i : FIRST_TOP
        if top != @list_top
          @list_top = top
          screen.request_frames
        end
        height = (viewport.y.to_i - top - 16).clamp(160, 2000)
        screen.scroll(id: "games", height: height) do
          screen.column(gap: CARD_GAP) do
            first_in_row = 0
            games.each_slice(columns) do |slice|
              screen.row(gap: CARD_GAP) do
                slice.each_with_index do |game, column|
                  index = first_in_row + column
                  # One size per cell, whatever its text asks for: the
                  # cards then line up in columns down the rows.
                  # One width per cell, so the cards line up in columns;
                  # their height is what they hold, so the gaps show.
                  screen.fixed_box(LibCui::Dir::Column, card_w, 0) do
                    draw_card(screen, game, @facts[index]? || Facts::NONE, card_w)
                  end
                end
              end
              first_in_row += slice.size
            end
          end
        end
      end
    end

    # One game as a card: how it ended on the board, who it was against
    # and how it went, what was played, and the grades when there are
    # any. A click anywhere on it opens the review.
    private def draw_card(screen : Cui::Frame, game : Summary, facts : Facts, width : Int32) : Nil
      from_board = nil
      # The text lines clip to what the card has left; they must not
      # decide how wide it is.
      text_w = width - 20 - BOARD_SIZE - 10
      lines_w = width - 20
      clicked = screen.card(clickable: true, pad: 10) do
        screen.row(gap: 10) do
          from_board = draw_end_board(screen, game, facts)
          screen.fixed_box(LibCui::Dir::Column, CARD_WIDTH - 20 - BOARD_SIZE - 10, gap: 5) do
            screen.fixed_box(LibCui::Dir::Row, text_w, gap: 0) do
              screen.text(game.opponent_of(@user), nowrap: true, size: 14)
            end
            screen.row(gap: 6) do
              outcome = game.outcome_of(@user)
              tone = case outcome
                     when :win  then LibCui::Tone::Success
                     when :loss then LibCui::Tone::Danger
                     else            LibCui::Tone::Neutral
                     end
              screen.badge(Lang.t(outcome.to_s), tone: tone)
              screen.text(game.side_of(@user) == :white ? Lang.t("as White") : Lang.t("as Black"),
                nowrap: true, size: 12, color: screen.token_color(LibCui::Token::TextMuted))
            end
          end
        end
        # Date and time class get the card's full width: they are what
        # a narrow column clips first.
        screen.fixed_box(LibCui::Dir::Row, lines_w, gap: 0) do
          screen.text("#{Lang.t(game.time_class)} · #{game.played_at}", nowrap: true, size: 12,
            font: LibCui::Font::Mono, color: screen.token_color(LibCui::Token::TextSecondary))
        end
        if opening = facts.opening
          screen.fixed_box(LibCui::Dir::Row, lines_w, gap: 0) do
            screen.text(opening, nowrap: true, size: 12,
              color: screen.token_color(LibCui::Token::TextSecondary))
          end
        else
          screen.spacer
        end
        screen.fixed_box(LibCui::Dir::Row, lines_w, gap: 0) do
          screen.text(card_grades(facts), nowrap: true, size: 12,
            font: LibCui::Font::Mono, color: screen.token_color(LibCui::Token::TextMuted))
        end
      end
      @picked = game.pgn if clicked || from_board
    end

    # The line under the opening: the engine's grades when it has
    # judged the game, and until then how long the game was.
    private def card_grades(facts : Facts) : String
      if accuracy = facts.accuracy
        blunders = facts.blunders || 0
        words = blunders == 1 ? Lang.t("1 blunder") : Lang.t("%{n} blunders", n: blunders)
        "#{accuracy.round(1)}% · #{words}"
      else
        Lang.t("%{n} moves", n: (facts.plies + 1) // 2)
      end
    end

    # The board as the game left it, the player's side at the bottom.
    # Returns true when the board itself was clicked. Each game's board
    # is made once and kept: the board is painted after this frame's
    # code is gone, and one made per frame would be reclaimed under it.
    private def draw_end_board(screen : Cui::Frame, game : Summary, facts : Facts) : Bool
      id = "picker-board-#{game.url.hash}"
      board = @boards[id] ||= begin
        made = Board.new(facts.fen)
        made.piece_set = @pieces
        made.flipped = game.side_of(@user) == :black
        made
      end
      !board.draw(screen, BOARD_SIZE, id: id).nil?
    end

    private def draw_import(screen : Cui::Frame) : Nil
      return unless @import_open

      screen.dialog(Lang.t("Import a game"), pointerof(@import_open), Lang.t("Paste the PGN of a game, headers and all")) do
        screen.text_area("import-pgn", @import_buffer, "1. e4 e5 2. Nf3 …")
        if error = @import_error
          screen.text(error, color: screen.token_color(LibCui::Token::Warning))
        end
        screen.dialog_footer do
          screen.spacer
          if screen.button(Lang.t("Import"), variant: LibCui::ButtonVariant::Primary)
            length = @import_buffer.index(0_u8) || @import_buffer.size
            text = String.new(@import_buffer[0, length])
            begin
              Game.load(text)
              @import_error = nil
              @picked = text
            rescue error : Pgn::Error
              @import_error = error.message
            end
          end
        end
      end
    end
  end
end

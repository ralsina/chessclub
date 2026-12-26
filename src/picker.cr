require "./chesscom"
require "./lichess"

module Chessclub
  # The screen that opens a game: the player's latest games on one of
  # the chess sites, fetched while the user watches, with an import for
  # everything else.
  class Picker
    @games : Array(Summary)? = nil
    @failed : String? = nil
    # The fetch runs in its own execution context; its answer waits here.
    @loaded : Array(Summary)? = nil
    @failed_pending : String? = nil
    @lock = Mutex.new
    @worker : Fiber::ExecutionContext::Parallel
    # The game picked this frame, as PGN text.
    @picked : String? = nil
    # The import window, its PGN buffer, and what went wrong in it.
    @import_open : Bool = false
    @import_buffer : Bytes
    @import_error : String? = nil
    @mark : PieceMark
    # The settings gear in the header was clicked this frame.
    @settings_requested : Bool = false
    # The Trends button was clicked this frame.
    @trends_requested : Bool = false
    # The Practice button was clicked this frame.
    @practice_requested : Bool = false
    # The Puzzles button was clicked this frame.
    @puzzles_requested : Bool = false

    def initialize(@user : String, @source : String = "chesscom")
      @worker = Fiber::ExecutionContext::Parallel.new("picker", 1)
      @import_buffer = Bytes.new(16384)
      @mark = PieceMark.new(PieceSet.open(PieceSet::BUNDLED), Piece.from_fen('N'))
      fetch unless @user.empty?
    end

    def user : String
      @user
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
      @lock.synchronize do
        @loaded = nil
        @failed_pending = nil
      end
      @worker.spawn do
        games = @source == "lichess" ? Lichess.latest(@user) : Chesscom.latest(@user)
        @lock.synchronize { @loaded = games }
      rescue ex : Exception
        @lock.synchronize { @failed_pending = ex.message }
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

    # Takes in whatever the fetch finished with.
    private def take_in : Nil
      @lock.synchronize do
        if games = @loaded
          @games = games
          @loaded = nil
        end
        if failed = @failed_pending
          @failed = failed
          @failed_pending = nil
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
      screen.row(gap: 8) do
        screen.heading(Lang.t("Latest games"), 3)
        screen.spacer
        @trends_requested = true if games_shown? && screen.button(Lang.t("Trends"))
        @practice_requested = true if screen.button(Lang.t("Practice"))
        @puzzles_requested = true if screen.button(Lang.t("Puzzles"))
        @import_open = true if screen.button(Lang.t("Import…"))
        fetch if @failed && screen.button(Lang.t("Try again"))
      end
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
        # The list fills whatever the window offers below its header.
        viewport = screen.viewport_size
        height = (viewport.y.to_i - 210).clamp(180, 720)
        screen.scroll(id: "games", height: height) do
          screen.column(gap: 4) do
            games.each do |game|
              draw_game(screen, game)
            end
          end
        end
      end
    end

    private def draw_game(screen : Cui::Frame, game : Summary) : Nil
      clicked = screen.card(clickable: true, pad_x: 10, pad_y: 6) do
        screen.row(gap: 10) do
          screen.text(game.played_at, nowrap: true, font: LibCui::Font::Mono,
            color: screen.token_color(LibCui::Token::TextMuted))
          screen.text(game.opponent_of(@user), grow: true)

          # Fixed slots, so every row's badges and side sit in the same
          # columns whatever their text widths are.
          outcome = game.outcome_of(@user)
          tone = case outcome
                 when :win  then LibCui::Tone::Success
                 when :loss then LibCui::Tone::Danger
                 else            LibCui::Tone::Neutral
                 end
          screen.fixed_box(LibCui::Dir::Row, 82, gap: 0) do
            screen.badge(Lang.t(outcome.to_s), tone: tone)
          end
          screen.fixed_box(LibCui::Dir::Row, 62, gap: 0) do
            screen.text(Lang.t(game.time_class), nowrap: true, size: 12,
              font: LibCui::Font::Mono,
              color: screen.token_color(LibCui::Token::TextSecondary))
          end
          screen.fixed_box(LibCui::Dir::Row, 86, gap: 0) do
            screen.text(game.side_of(@user) == :white ? Lang.t("as White") : Lang.t("as Black"), nowrap: true,
              color: screen.token_color(LibCui::Token::TextMuted))
          end
        end
      end
      @picked = game.pgn if clicked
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

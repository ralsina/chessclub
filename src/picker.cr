require "./chesscom"
require "./archive_cache"
require "./chesscom_sync"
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
  # A filter over the games list: opponent name, result (from the user's
  # side), colour played, and opening or defence. Text matches ignore
  # case; all set conditions must hold at once.
  class GameFilter
    getter opponent : String
    getter opening : String
    getter result : Symbol
    getter side : Symbol

    def initialize(@opponent : String = "", @opening : String = "",
                   @result : Symbol = :all, @side : Symbol = :all)
    end

    def active? : Bool
      !@opponent.strip.empty? || !@opening.strip.empty? || @result != :all || @side != :all
    end

    def matches?(game : Summary, opening_text : String?, user : String) : Bool
      return false unless @side == :all || game.side_of(user) == @side
      return false unless @result == :all || game.outcome_of(user) == @result

      opponent_q = @opponent.strip
      unless opponent_q.empty?
        return false unless game.opponent_of(user).downcase.includes?(opponent_q.downcase)
      end

      opening_q = @opening.strip
      unless opening_q.empty?
        label = opening_text || header_opening(game.pgn)
        return false unless label.try(&.downcase.includes?(opening_q.downcase))
      end

      true
    end

    # Filters (game, facts) pairs together so a card never shows another
    # game's facts. Opening text falls back to the PGN Opening header
    # while facts are still being computed.
    def select(games : Array(Summary), facts : Array(Facts), user : String) : Array(Tuple(Summary, Facts))
      pairs = [] of Tuple(Summary, Facts)
      games.each_with_index do |game, index|
        fact = facts[index]? || Facts::NONE
        next unless matches?(game, fact.opening, user)

        pairs << {game, fact}
      end
      pairs
    end

    private def header_opening(pgn : String) : String?
      name : String? = nil
      variation : String? = nil
      pgn.each_line do |line|
        stripped = line.strip
        next if stripped.empty?
        break unless stripped.starts_with?("[")

        if match = stripped.match(/\A\[Opening\s+"([^"]*)"\]/)
          name = match[1]
        elsif match = stripped.match(/\A\[Variation\s+"([^"]*)"\]/)
          variation = match[1]
        end
      end
      return unless name
      return if name.empty?

      variation && !variation.empty? ? "#{name}, #{variation}" : name
    end
  end

  # The screen that opens a game: the player's latest games on one of
  # the chess sites, fetched while the user watches, with an import for
  # everything else.
  class Picker
    @games : Array(Summary)? = nil
    @failed : String? = nil
    # Filter controls: two text buffers and two dropdown indices.
    @opponent_filter_buf : Bytes
    @opening_filter_buf : Bytes
    @filter_result_index : Int32 = 0
    @filter_side_index : Int32 = 0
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
    PAGE_SIZE  =  60
    CARD_WIDTH = 264
    CARD_GAP   =  12
    BOARD_SIZE = 104
    # The list's first frame guesses where it starts, before the row
    # above it has been laid out at all.
    FIRST_TOP = 210
    # Below this width, in the window's own points, the title and the
    # buttons cannot share a row: the title breaks into two lines and
    # the buttons crowd it.
    NARROW_ACTIONS  = 640
    FILTER_BUF_SIZE = 256
    RESULT_CHOICES  = [:all, :win, :loss, :draw]
    SIDE_CHOICES    = [:all, :white, :black]
    # The settings gear in the header was clicked this frame.
    @settings_requested : Bool = false
    # The Trends button was clicked this frame.
    @trends_requested : Bool = false
    # The Practice button was clicked this frame.
    @practice_requested : Bool = false
    # The Puzzles button was clicked this frame.
    @puzzles_requested : Bool = false
    # Full-archive sync in flight (or last result shown below the buttons).
    @sync_job : ChesscomSync::Job? = nil
    @sync_status : ChesscomSync::Status? = nil
    @display_limit : Int32 = PAGE_SIZE
    @filter_key : String = ""

    def initialize(@user : String, @source : String = "chesscom", @pieces : PieceSet = PieceSet.open(PieceSet::BUNDLED),
                   @depth : Int32 = 10, engine_preference : String = "auto")
      @import_buffer = Bytes.new(16384)
      @opponent_filter_buf = Bytes.new(FILTER_BUF_SIZE)
      @opening_filter_buf = Bytes.new(FILTER_BUF_SIZE)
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
        local = source == "lichess" ? [] of Summary : ArchiveCache.load_all(user)
        games = begin
          fresh = source == "lichess" ? Lichess.latest(user) : Chesscom.latest(user)
          self.class.merge_newest(local, fresh)
        rescue ex : Exception
          raise ex if local.empty?

          local
        end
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
      poll_sync(screen)
      # Both: the spinner wants every frame, and the timer brings the
      # loop back for the finished games even if a resize in the middle
      # of the loading cost it the animation.
      if loading? || !@sync_job.nil?
        screen.request_frames
        screen.request_wakeup(0.1_f32)
      end

      @picked = nil
      draw_header(screen)
      screen.separator
      screen.column(pad: 20, gap: 12) do
        draw_actions(screen)
        draw_sync_status(screen)
        draw_filters(screen) if @games.try(&.present?)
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
      start_sync if @source == "chesscom" && screen.button(Lang.t("Sync all"), disabled: !@sync_job.nil?)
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
        entries = filtered_entries
        if entries.empty?
          screen.column(gap: 10, pad: 12) do
            screen.text(Lang.t("No games match the filters."), size: 14,
              color: screen.token_color(LibCui::Token::TextSecondary))
            clear_filters if screen.button(Lang.t("Clear filters"), variant: LibCui::ButtonVariant::Primary)
          end
        else
          draw_paged_grid(screen, entries)
        end
      end
    end

    private def draw_paged_grid(screen : Cui::Frame, entries : Array(Tuple(Summary, Facts))) : Nil
      draw_game_grid(screen, entries.first(@display_limit), entries.size)
    end

    # Merges two game lists newest first, keeping one copy per game URL
    # (or PGN when a URL is absent); entries in `first` win on ties.
    def self.merge_newest(first : Array(Summary), second : Array(Summary)) : Array(Summary)
      seen = {} of String => Bool
      merged = [] of Summary
      (first + second).each do |game|
        key = game.url.empty? ? game.pgn : game.url
        next if seen[key]?

        seen[key] = true
        merged << game
      end
      merged.sort_by { |game| -game.end_time }
    end

    private def start_sync : Nil
      return unless @sync_job.nil?

      @sync_status = nil
      @sync_job = ChesscomSync::Job.start(@user)
    end

    # Polls the background download on the main thread, where the game
    # list and its facts are safe to replace.
    private def poll_sync(screen : Cui::Frame) : Nil
      job = @sync_job || return
      st = job.status
      if st.running
        screen.request_frames
        screen.request_wakeup(0.2_f32)
        return
      end

      @sync_job = nil
      @sync_status = st
      @display_limit = PAGE_SIZE
      screen.request_frames
      return if st.error

      result = job.take_result || return
      @games = self.class.merge_newest(result, @games || [] of Summary)
      @facts_depth = -1
    end

    private def draw_sync_status(screen : Cui::Frame) : Nil
      if job = @sync_job
        st = job.status
        label = st.total_months > 0 ? Lang.t("Month %{done} of %{total} · %{n} games",
          done: st.done_months, total: st.total_months, n: st.games) : Lang.t("Checking monthly archives…")
        screen.column(gap: 4) do
          screen.progress(st.fraction, label, tone: LibCui::Tone::Info)
          screen.text(Lang.t("Downloading in the background — you can keep browsing."),
            size: 12, color: screen.token_color(LibCui::Token::TextMuted))
        end
        return
      end

      st = @sync_status
      return unless st
      if err = st.error
        @sync_status = nil if screen.alert(Lang.t("Could not sync all games"), err, tone: LibCui::Tone::Warning, dismissible: true)
      else
        screen.text(Lang.t("Archive synced: %{n} games on disk. Use filters to search all of them.", n: st.games),
          size: 12, color: screen.token_color(LibCui::Token::TextMuted))
      end
    end

    # Filter bar above the cards: free-text opponent and opening searches
    # plus result and colour dropdowns, and a way back to all games.
    private def draw_filters(screen : Cui::Frame) : Nil
      key = "#{filter_buffer_text(@opponent_filter_buf)}|#{filter_buffer_text(@opening_filter_buf)}|#{@filter_result_index}|#{@filter_side_index}"
      if key != @filter_key
        @filter_key = key
        @display_limit = PAGE_SIZE
      end

      screen.row(gap: 12, align: 1) do
        screen.search_input("picker-filter-opponent", @opponent_filter_buf, Lang.t("Opponent…"), grow: true)
        screen.search_input("picker-filter-opening", @opening_filter_buf, Lang.t("Opening or defense…"), grow: true)
        clear_filters if current_filter.active? && screen.button(Lang.t("Clear filters"))
      end
      screen.row(gap: 12, align: 1) do
        screen.select("picker-filter-result",
          [Lang.t("Any result"), Lang.t("Win"), Lang.t("Loss"), Lang.t("Draw")],
          pointerof(@filter_result_index), width: 180)
        screen.select("picker-filter-side",
          [Lang.t("Both colours"), Lang.t("White"), Lang.t("Black")],
          pointerof(@filter_side_index), width: 170)
        if current_filter.active? && (games = @games)
          screen.text(Lang.t("%{n} of %{m} games", n: filtered_entries.size, m: games.size), size: 12,
            color: screen.token_color(LibCui::Token::TextMuted))
        end
      end
    end

    def clear_filters : Nil
      @display_limit = PAGE_SIZE
      @opponent_filter_buf.fill(0_u8)
      @opening_filter_buf.fill(0_u8)
      @filter_result_index = 0
      @filter_side_index = 0
    end

    private def current_filter : GameFilter
      GameFilter.new(
        opponent: filter_buffer_text(@opponent_filter_buf),
        opening: filter_buffer_text(@opening_filter_buf),
        result: RESULT_CHOICES[@filter_result_index]? || :all,
        side: SIDE_CHOICES[@filter_side_index]? || :all)
    end

    private def filtered_entries : Array(Tuple(Summary, Facts))
      current_filter.select(@games || [] of Summary, @facts, @user)
    end

    private def filter_buffer_text(buf : Bytes) : String
      length = buf.index(0_u8) || buf.size
      String.new(buf[0, length])
    end

    private def draw_game_grid(screen : Cui::Frame, entries : Array(Tuple(Summary, Facts)), total_entries : Int32 = -1) : Nil
      # The cards fill the window: as many columns as fit, each as
      # wide as the window divided between them, and the list as tall
      # as what is left below the filters.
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
          entries.each_slice(columns) do |slice|
            screen.row(gap: CARD_GAP) do
              slice.each do |game, facts|
                # One size per cell, whatever its text asks for: the
                # cards then line up in columns down the rows.
                screen.fixed_box(LibCui::Dir::Column, card_w, 0) do
                  draw_card(screen, game, facts, card_w)
                end
              end
            end
          end
          draw_show_more(screen, entries.size, total_entries)
        end
      end
    end

    private def draw_show_more(screen : Cui::Frame, shown : Int32, total_entries : Int32) : Nil
      return if total_entries <= shown

      screen.row(gap: 12, align: 1, pad_top: 4, pad_bottom: 12) do
        screen.text(Lang.t("Showing %{shown} of %{total} games", shown: shown, total: total_entries),
          size: 12, color: screen.token_color(LibCui::Token::TextMuted))
        if screen.button(Lang.t("Show more"), variant: LibCui::ButtonVariant::Secondary)
          @display_limit += PAGE_SIZE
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
              screen.text(game.opponent_with_elo(@user), nowrap: true, size: 14)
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

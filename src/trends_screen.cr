require "./trends"
require "./coach_panel"
require "./fonts"

module Chessclub
  # The trends view: what the player's last games say about how they
  # play, in numbers the engine computed, with the coach's reading of
  # them beside. Every worst moment opens its game on that move.
  class TrendsScreen
    COUNTS = [5, 10, 20]

    # The stacked band: the chat's share of the window, before its bounds.
    STACKED_CHAT_SHARE = 0.38
    # What the coach panel says while the batch is still judging.
    LOCKED_TEXT = "Judging your %{n} games first — this can take a few minutes. The coach reads the numbers when they are all in."
    # What the coach column spends on its face, its input and its padding,
    # above and below the messages.
    PANEL_CHROME = 126
    # Below this width the coach goes under the numbers, not beside.
    WIDE_FROM = 900

    getter user : String

    @count : Int32 = 10
    @filter : String = ""
    @selected : Array(Summary) = [] of Summary
    @batch : Trends::Batch?
    @report : Trends::Report?
    @note : String?
    @coach : Coach?
    @coach_config : Coach::Config?
    @coach_note : String? = nil
    @panel : CoachPanel
    @mark : PieceMark
    # The coach's word: the digest it reads, the narrative it wrote, and
    # where that narrative is cached.
    @digest : String? = nil
    @narrative : String? = nil
    @narrative_key : String? = nil
    @narrative_saved : Bool = false
    # The moment whose game the player asked to see: its game and ply.
    @open_ply : Tuple(Int32, Int32)? = nil

    def initialize(@summaries : Array(Summary), @user : String, @pieces : PieceSet,
                   @depth : Int32, coach : Coach::Config?, @engine : String = "auto")
      @mark = PieceMark.new(@pieces, Piece.from_fen('N'))
      @coach_note = "no endpoint configured" unless coach
      @panel = CoachPanel.new(nil)
      build_panel
      @coach_config = coach
      restart(coach)
    end

    # Draws the screen; :back when the player leaves it.
    def frame(screen : Cui::Frame) : Symbol
      Fonts.install_once(screen)
      drive(screen)
      @open_ply = nil

      back = false
      screen.row(pad_left: 24, pad_right: 24, pad_top: 12, pad_bottom: 12, gap: 12) do
        back = true if screen.icon_button(Cui::CUI_ICON_CHEVRON_LEFT, Lang.t("Back to the games"))
        @mark.draw(screen)
        Fonts.title(screen, Lang.t("Trends"))
        screen.badge("@#{@user.downcase}", tone: LibCui::Tone::Info)
        screen.spacer
        draw_choices(screen)
        if (batch = @batch) && (name = batch.engine_name)
          screen.badge(Lang.t("%{engine} · depth %{n}", engine: name, n: batch.depth), tone: LibCui::Tone::Neutral)
        end
      end
      screen.separator

      viewport = screen.viewport_size
      if viewport.x >= WIDE_FROM
        chat_w = (viewport.x / 5).to_i.clamp(240, 300)
        screen.row(pad: 20, gap: 16) do
          main_h = main_height(viewport.y)
          draw_main(screen, main_h, narrow: false)
          @panel.draw(screen, chat_w, main_h - PANEL_CHROME, false)
        end
      else
        # Stacked, the chat gets its share of the window and the main
        # column scrolls in what is left, so asking stays in reach. With
        # the coach off there is only the face and its balloon to keep.
        chat_h = if @coach
                   (viewport.y * STACKED_CHAT_SHARE).clamp(300, 460)
                 else
                   150.0
                 end
        screen.column(pad: 20, gap: 16) do
          draw_main(screen, stacked_main_height(viewport.y, chat_h), narrow: true)
          @panel.draw(screen, viewport.x.to_i - 72, chat_h - PANEL_CHROME, true)
        end
      end
      @panel.draw_copy_dialog(screen)

      back || screen.key_pressed?(LibCui::Key::Escape) ? :back : :stay
    end

    # Stops the engine, for when the view is left.
    def close : Nil
      @batch.try(&.cancel)
    end

    # The game and ply of the worst moment the player clicked, once.
    def take_open_ply : Tuple(Summary, Int32)?
      asked = @open_ply
      return unless asked

      index, ply = asked
      summary = @selected[index]?
      summary ? {summary, ply} : nil
    end

    # ------------------------------------------------------------------
    # The batch and the coach

    # Judges the chosen games: the last @count, in the chosen class.
    private def restart(coach : Coach::Config?) : Nil
      @batch.try(&.cancel)
      @selected = @summaries.select { |summary| @filter.empty? || summary.time_class == @filter }.first(@count)
      @batch = Trends::Batch.new(@selected, @user, @engine, @depth)
      @report = nil
      @note = nil
      @digest = nil
      @narrative = nil
      @narrative_key = nil
      @narrative_saved = false
      # A new batch is a new conversation.
      @coach = coach ? Coach.new(coach, Coach::TRENDS_SYSTEM) { @digest || "" } : nil
      @panel.coach = @coach
      # Until the numbers are in the coach has nothing to work with: the
      # panel says so and takes no questions.
      batch = @batch
      @panel.locked = coach && batch && batch.running? ? Lang.t(LOCKED_TEXT, n: @selected.size) : nil
    end

    # Takes the batch and the coach one step further, and asks the coach
    # for its reading once the numbers are in.
    # The batch's share of the frame: poll it, keep the coach panel
    # locked while it runs, and open the conversation when it is done.
    private def drive_batch(screen : Cui::Frame) : Nil
      batch = @batch || return
      batch.poll
      screen.request_frames if batch.running?
      @panel.locked = nil if batch.done?
      if batch.done? && @report.nil?
        @report = batch.report
        @note = batch.note
        open_the_conversation(batch)
      end
    end

    private def drive(screen : Cui::Frame) : Nil
      drive_batch(screen)

      coach = @coach
      return unless coach

      screen.request_frames if coach.thinking?
      while message = coach.poll
        @panel.follow!
        screen.request_frames
        next unless message.role == "assistant"

        @narrative ||= message.content
        key = @narrative_key
        if key && !@narrative_saved
          VerdictsCache::TrendsCache.save(key, @narrative || "")
          @narrative_saved = true
        end
      end
    end

    # The coach reads the batch: its earlier word when it has one cached,
    # the digest otherwise.
    private def open_the_conversation(batch : Trends::Batch) : Nil
      coach = @coach || return
      report = @report
      identity = batch.identity
      return unless report && identity

      @digest = Trends::Digest.of(report, identity.name, batch.depth)
      key = VerdictsCache::TrendsCache.key(coach.config.model, coach.config.base_url || "", Lang.code,
        identity.fingerprint, batch.depth, batch.cache_keys, @user)
      @narrative_key = key
      if cached = VerdictsCache::TrendsCache.load(key)
        @narrative = cached
        @narrative_saved = true
        coach.replay(cached, Coach::TRENDS_QUESTION)
        return
      end
      coach.seed(Coach::TRENDS_QUESTION, @digest || "")
    end

    private def build_panel : Nil
      @panel.balloon = -> { balloon_text }
      @panel.copy_source = -> { copy_text }
      @panel.note_line = -> { Lang.t("The coach sees your last %{n} games", n: @selected.size) }
      @panel.placeholder_title = Lang.t("Ask the coach about these games.")
      @panel.placeholder_body = Lang.t("It has the numbers of your last games — ask why an opening scores badly, or what to drill next.")
      @panel.input_hint = Lang.t("Ask about your games…")
    end

    # The balloon carries the report in one line; the coach's reading
    # lives in the conversation below, once it has written it.
    private def balloon_text : CoachPanel::Entry?
      if report = @report
        blunders = report.labels.fetch(Label::Blunder, 0)
        return {Lang.t("%{games} games · %{w}W %{d}D %{l}L · %{blunders} blunders", games: report.games,
          w: report.wins, d: report.draws, l: report.losses, blunders: blunders), false}
      end

      @coach ? nil : {Lang.t("Turn the coach on to get its reading of these games."), false}
    end

    private def copy_text : String?
      coach = @coach || return

      Coach.copy_text(coach.messages, {} of Int32 => String, [] of String)
    end

    # ------------------------------------------------------------------
    # The header's choices

    private def draw_choices(screen : Cui::Frame) : Nil
      screen.menu(count_label(@count)) do
        COUNTS.each do |count|
          next unless screen.menu_item(count_label(count), checked: count == @count)

          @count = count
          restart(@coach_config)
        end
      end
      classes = @summaries.map(&.time_class).uniq!.sort!
      if classes.size > 1
        screen.menu(@filter.empty? ? Lang.t("All classes") : Lang.t(@filter)) do
          if screen.menu_item(Lang.t("All classes"), checked: @filter.empty?)
            @filter = ""
            restart(@coach_config)
          end
          classes.each do |time_class|
            next unless screen.menu_item(Lang.t(time_class), checked: time_class == @filter)

            @filter = time_class
            restart(@coach_config)
          end
        end
      end
    end

    private def count_label(count : Int32) : String
      Lang.t("last %{n} games", n: count)
    end

    # ------------------------------------------------------------------
    # The numbers

    private def main_height(viewport_h : Number) : Number
      (viewport_h.to_i - 110).clamp(200, 4000)
    end

    # The main column's height when stacked under a chat `chat_h` tall.
    private def stacked_main_height(viewport_h : Number, chat_h : Number) : Number
      (viewport_h.to_i - 110 - chat_h.to_i - 16).clamp(200, 4000)
    end

    private def draw_main(screen : Cui::Frame, height : Number, narrow : Bool) : Nil
      screen.column(gap: 0, grow: true) do
        screen.scroll(id: "trends-main", height: height) do
          screen.column(gap: 12) do
            draw_progress(screen)
            if note = @note
              screen.alert(Lang.t("No trends to show"), note, tone: LibCui::Tone::Warning)
            end
            if report = @report
              draw_score(screen, report)
              draw_phases(screen, report)
              draw_pressure(screen, report, narrow)
              draw_openings(screen, report)
              draw_moments(screen, report)
            end
          end
        end
      end
    end

    private def draw_progress(screen : Cui::Frame) : Nil
      batch = @batch
      return unless batch && batch.running?

      screen.row(gap: 10) do
        screen.spinner(14)
        if progress = batch.progress
          screen.text(Lang.t("Judging game %{game} of %{games} — move %{ply} of %{plies} (%{cached} already in the cache)",
            game: progress.game, games: progress.games, ply: progress.plies.zero? ? "…" : progress.ply,
            plies: progress.plies.zero? ? "…" : progress.plies, cached: progress.cached),
            nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
        else
          screen.text(Lang.t("Reading the games…"), nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
        end
        screen.spacer
        batch.cancel if screen.button(Lang.t("Cancel"))
      end
    end

    # The score, and the two accuracies.
    private def draw_score(screen : Cui::Frame, report : Trends::Report) : Nil
      screen.card(pad: 12) do
        screen.row(gap: 10) do
          stat(screen, Lang.t("W / D / L"), "#{report.wins} / #{report.draws} / #{report.losses}")
          stat(screen, Lang.t("accuracy"), percent(report.accuracy))
          stat(screen, Lang.t("White"), percent(report.white_accuracy))
          stat(screen, Lang.t("Black"), percent(report.black_accuracy))
          screen.spacer
          screen.text(Lang.t("%{n} games", n: report.games), size: 12, font: LibCui::Font::Mono,
            color: screen.token_color(LibCui::Token::TextMuted))
        end
      end
    end

    # One number with its name under it.
    private def stat(screen : Cui::Frame, name : String, value : String) : Nil
      screen.column(gap: 2) do
        screen.text(value, size: 20, nowrap: true, font: LibCui::Font::Mono)
        screen.text(name, size: 12, nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
      end
    end

    private def draw_phases(screen : Cui::Frame, report : Trends::Report) : Nil
      names = {Trends::Phase::Opening => Lang.t("Opening"), Trends::Phase::Middlegame => Lang.t("Middlegame"),
               Trends::Phase::Endgame => Lang.t("Endgame")}
      screen.row(gap: 12) do
        names.each do |phase, name|
          stats = report.phases[phase]
          screen.card(pad: 12) do
            screen.column(gap: 6) do
              screen.text(name, size: 12, nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
              screen.text(percent(stats.accuracy), size: 22, nowrap: true, font: LibCui::Font::Mono)
              screen.text(Lang.t("%{n} moves", n: stats.moves), size: 12, nowrap: true, font: LibCui::Font::Mono,
                color: screen.token_color(LibCui::Token::TextSecondary))
              screen.text(Lang.t("%{blunders} blunders · %{mistakes} mistakes", blunders: stats.blunders, mistakes: stats.mistakes),
                size: 12, nowrap: true,
                color: stats.blunders.zero? ? screen.token_color(LibCui::Token::TextMuted) : screen.token_color(LibCui::Token::Danger))
            end
          end
        end
      end
    end

    # Errors with the clock against the player, and with time to spare.
    private def draw_pressure(screen : Cui::Frame, report : Trends::Report, narrow : Bool) : Nil
      pressure = report.pressure || return

      screen.card(pad: 12) do
        trouble = Lang.t("%{errors} errors in %{moves} moves in time trouble (%{rate})", errors: pressure.trouble_errors,
          moves: pressure.trouble_moves, rate: rate(pressure.trouble_rate))
        calm = Lang.t("%{errors} in %{moves} with time to spare (%{rate})", errors: pressure.calm_errors,
          moves: pressure.calm_moves, rate: rate(pressure.calm_rate))
        if narrow
          # A row would not fit both rates: one line each.
          screen.column(gap: 6) do
            screen.text(Lang.t("Time pressure"), size: 12, nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
            screen.text(trouble, font: LibCui::Font::Mono)
            screen.text(calm, font: LibCui::Font::Mono, color: screen.token_color(LibCui::Token::TextSecondary))
          end
        else
          screen.row(gap: 10) do
            screen.text(Lang.t("Time pressure"), size: 12, nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
            screen.spacer
            screen.text(trouble, nowrap: true, font: LibCui::Font::Mono)
            screen.text(calm, nowrap: true, font: LibCui::Font::Mono,
              color: screen.token_color(LibCui::Token::TextSecondary))
          end
        end
        if report.uncastled_of > 0
          screen.text(Lang.t("Never castled in %{n} of %{total} losses (games longer than 12 moves).",
            n: report.uncastled_losses, total: report.uncastled_of), size: 12,
            color: screen.token_color(LibCui::Token::TextMuted))
        end
      end
    end

    private def draw_openings(screen : Cui::Frame, report : Trends::Report) : Nil
      screen.card(pad: 12) do
        screen.column(gap: 8) do
          screen.text(Lang.t("Openings"), size: 12, nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
          report.openings.each do |bucket|
            screen.row(gap: 10) do
              screen.text(bucket.label, grow: true, nowrap: true)
              screen.fixed_box(LibCui::Dir::Row, 96, gap: 0) do
                screen.text("#{bucket.wins}W #{bucket.draws}D #{bucket.losses}L", nowrap: true, font: LibCui::Font::Mono)
              end
              screen.fixed_box(LibCui::Dir::Row, 64, gap: 0) do
                screen.text(percent(bucket.accuracy), nowrap: true, font: LibCui::Font::Mono,
                  color: screen.token_color(LibCui::Token::TextSecondary))
              end
              screen.fixed_box(LibCui::Dir::Row, 104, gap: 0) do
                blunder_text = Lang.t("%{n} blunders", n: bucket.blunders)
                screen.text(blunder_text, nowrap: true, size: 12, font: LibCui::Font::Mono,
                  color: bucket.blunders.zero? ? screen.token_color(LibCui::Token::TextMuted) : screen.token_color(LibCui::Token::Danger))
              end
            end
          end
        end
      end
    end

    # The player's worst moves across the batch; a click opens the game
    # on that move.
    private def draw_moments(screen : Cui::Frame, report : Trends::Report) : Nil
      return if report.worst.empty?

      screen.card(pad: 12) do
        screen.column(gap: 6) do
          screen.text(Lang.t("Worst moments"), size: 12, nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
          report.worst.each do |moment|
            clicked = screen.card(clickable: true, pad_x: 10, pad_y: 6) do
              screen.row(gap: 10) do
                screen.fixed_box(LibCui::Dir::Row, 150, gap: 0) do
                  screen.text(moment.played_at, nowrap: true, size: 12, font: LibCui::Font::Mono,
                    color: screen.token_color(LibCui::Token::TextMuted))
                end
                screen.text(Lang.t("vs %{opponent} (%{side})", opponent: moment.opponent,
                  side: moment.side.white? ? Lang.t("White") : Lang.t("Black")), grow: true, nowrap: true)
                screen.fixed_box(LibCui::Dir::Row, 200, gap: 0) do
                  screen.text(Lang.t("move %{n}: %{san}", n: (moment.ply + 1) // 2, san: moment.san), nowrap: true,
                    font: LibCui::Font::Mono)
                end
                screen.fixed_box(LibCui::Dir::Row, 86, gap: 0) do
                  screen.badge(moment.label.label_name, tone: LibCui::Tone::Danger)
                end
                screen.fixed_box(LibCui::Dir::Row, 56, gap: 0) do
                  screen.text("-#{"%.1f" % moment.loss}", nowrap: true, font: LibCui::Font::Mono,
                    color: screen.token_color(LibCui::Token::TextSecondary))
                end
              end
            end
            @open_ply = {moment.game, moment.ply} if clicked
          end
        end
      end
    end

    # An accuracy as the player reads it: the scores are already on a
    # scale of a hundred.
    private def percent(value : Float64?) : String
      value ? "#{"%.1f" % value}%" : "—"
    end

    # An error rate as the player reads it: the rates are fractions of
    # one, unlike the accuracies.
    private def rate(value : Float64?) : String
      value ? "#{"%.1f" % (value * 100)}%" : "—"
    end
  end
end

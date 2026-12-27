require "yaml"
require "./cui"
require "./llm"
require "./lang"
require "./piece_set"

module Chessclub
  # The settings screen: who the player is, which site their games come
  # from, and where the coach lives. Saves into the same config file the
  # command line flags read, merging with whatever else is in there.
  class SettingsScreen
    BUF = 384

    @user_buf : Bytes
    @base_buf : Bytes
    @model_buf : Bytes
    @key_buf : Bytes
    @depth_buf : Bytes
    @pieces_name : String
    @source : String
    @provider : String
    @language : String
    @warmup : String
    @mark : PieceMark
    @depth : Int32
    @note : String? = nil
    @saved : Bool = false
    @on_save : Values -> Nil
    # The first run calls the screen a welcome; the hint line above the
    # fields says what to do with it.
    property title : String = Lang.t("Settings")
    property hint : String? = nil

    def initialize(user : String, source : String, depth : Int32, pieces_name : String,
                   language : String, warmup : String, coach : Coach::Config?, &on_save : Values -> Nil)
      @on_save = on_save
      @user_buf = buffer_of(user)
      @source = source
      @language = Lang::NAMES.has_key?(language) ? language : "en"
      @warmup = warmup
      @mark = PieceMark.new(PieceSet.open(PieceSet::BUNDLED), Piece.from_fen('N'))
      @depth_buf = buffer_of(depth.to_s)
      @depth = depth
      @pieces_name = pieces_name
      if coach
        @base_buf = buffer_of(coach.base_url)
        @model_buf = buffer_of(coach.model)
        @key_buf = buffer_of(coach.api_key || "")
        @provider = coach.provider
      else
        @base_buf = Bytes.new(BUF)
        @model_buf = Bytes.new(BUF)
        @key_buf = Bytes.new(BUF)
        @provider = "openai"
      end
    end

    # The values as the fields currently hold them.
    record Values, user : String, source : String, depth : Int32,
      pieces_name : String, provider : String, base_url : String,
      model : String, api_key : String, language : String,
      warmup : String

    def values : Values
      Values.new(
        user: buffer_text(@user_buf),
        source: @source,
        depth: @depth,
        pieces_name: @pieces_name,
        provider: @provider,
        base_url: buffer_text(@base_buf),
        model: buffer_text(@model_buf),
        api_key: buffer_text(@key_buf),
        language: @language,
        warmup: @warmup,
      )
    end

    # Draws the screen. :back when the player asked to leave.
    def frame(screen : Cui::Frame) : Symbol
      back = false
      viewport = screen.viewport_size
      # The bar every screen wears: the way out, the mark and the title —
      # the welcome screen says its own thing in the same Fraunces.
      screen.row(pad_left: 24, pad_right: 24, pad_top: 12, pad_bottom: 12, gap: 12) do
        back = true if screen.icon_button(Cui::CUI_ICON_CHEVRON_LEFT, Lang.t("Back to the games"))
        @mark.draw(screen)
        Fonts.title(screen, title)
        screen.spacer
      end
      screen.separator
      screen.column(pad: 20, gap: 14) do
        if text = hint
          screen.text(text, color: screen.token_color(LibCui::Token::TextSecondary))
        end

        # The fields go in a scroll: on a short window the Save button is
        # otherwise below the fold, which a first run cannot afford.
        screen.scroll(id: "settings", height: viewport.y - 150) do
          screen.column(gap: 14) do
            screen.row(gap: 12, align: 1) do
              screen.text(Lang.t("Games"), size: 12, nowrap: true,
                color: screen.token_color(LibCui::Token::TextMuted))
            end
            screen.row(gap: 12, align: 1) do
              label(screen, Lang.t("username"))
              screen.text_input("settings-user", @user_buf, "ralsina", grow: true)
            end
            screen.row(gap: 12, align: 1) do
              label(screen, Lang.t("site"))
              pick_site(screen)
            end

            screen.row(gap: 12, align: 1) do
              screen.text(Lang.t("Coach"), size: 12, nowrap: true,
                color: screen.token_color(LibCui::Token::TextMuted))
            end
            screen.row(gap: 12, align: 1) do
              label(screen, Lang.t("provider"))
              pick_provider(screen)
            end
            screen.text(Lang.t("jimmy is free and needs no key; the proxy is a relay you run yourself."),
              size: 12, nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
            screen.row(gap: 12, align: 1) do
              label(screen, "endpoint")
              screen.text_input("settings-base", @base_buf, "https://api.z.ai/api/coding/paas/v4", grow: true)
            end
            screen.row(gap: 12, align: 1) do
              label(screen, Lang.t("model"))
              screen.text_input("settings-model", @model_buf, "glm-5.3-flash", grow: true)
            end
            screen.row(gap: 12, align: 1) do
              label(screen, Lang.t("api key"))
              screen.text_input("settings-key", @key_buf, "the endpoint's key", grow: true)
            end

            screen.row(gap: 12, align: 1) do
              screen.text(Lang.t("Engine & pieces"), size: 12, nowrap: true,
                color: screen.token_color(LibCui::Token::TextMuted))
            end
            screen.row(gap: 12, align: 1) do
              label(screen, Lang.t("depth"))
              screen.text_input("settings-depth", @depth_buf, "12", grow: true)
            end
            screen.row(gap: 12, align: 1) do
              label(screen, Lang.t("pieces"))
              pick_pieces(screen)
            end
            screen.row(gap: 12, align: 1) do
              label(screen, Lang.t("language"))
              pick_language(screen)
            end
            screen.row(gap: 12, align: 1) do
              label(screen, Lang.t("background warm-up"))
              pick_warmup(screen)
            end

            screen.spacer
            screen.row(gap: 12, align: 1) do
              screen.spacer
              if screen.button(Lang.t("Save"), variant: LibCui::ButtonVariant::Primary)
                apply_depth
                SettingsScreen.save_config(values)
                @on_save.call(values)
                @note = Lang.t("saved ✓")
                @saved = true
              end
              if note = @note
                screen.text(note, size: 12,
                  color: screen.token_color(LibCui::Token::TextSecondary))
              end
            end
          end
        end
      end

      back || screen.key_pressed?(LibCui::Key::Escape) ? :back : :stay
    end

    def saved? : Bool
      @saved
    end

    private def pick_site(screen : Cui::Frame) : Nil
      {% for site in ["chesscom", "lichess"] %}
        if screen.button({{ site }}, variant: @source == {{ site }} ? LibCui::ButtonVariant::Primary : LibCui::ButtonVariant::Ghost)
          @source = {{ site }}
        end
      {% end %}
    end

    private def pick_provider(screen : Cui::Frame) : Nil
      {% for provider in ["openai", "proxy", "jimmy"] %}
        if screen.button({{ provider }}, variant: @provider == {{ provider }} ? LibCui::ButtonVariant::Primary : LibCui::ButtonVariant::Ghost)
          @provider = {{ provider }}
        end
      {% end %}
    end

    # Judge the latest games in the background, or not.
    private def pick_warmup(screen : Cui::Frame) : Nil
      {% for choice in ["on", "off"] %}
        if screen.button(Lang.t({{ choice }}), variant: @warmup == {{ choice }} ? LibCui::ButtonVariant::Primary : LibCui::ButtonVariant::Ghost)
          @warmup = {{ choice }}
        end
      {% end %}
    end

    private def pick_language(screen : Cui::Frame) : Nil
      name = Lang::NAMES.fetch(@language, @language)
      screen.menu("#{name} ") do
        Lang::NAMES.each do |code, spoken|
          @language = code if screen.menu_item(spoken, checked: code == @language)
        end
      end
    end

    private def pick_pieces(screen : Cui::Frame) : Nil
      names = PieceSet.available
      current = names.includes?(@pieces_name) ? @pieces_name : PieceSet::BUNDLED
      screen.menu("#{current} ") do
        names.each do |name|
          @pieces_name = name if screen.menu_item(name, checked: name == current)
        end
      end
    end

    private def apply_depth : Nil
      parsed = buffer_text(@depth_buf).to_i?
      @depth = parsed.nil? ? @depth : parsed.clamp(0, 20)
      @depth_buf = buffer_of(@depth.to_s)
    end

    # Saves into the config file the flags read, merging with whatever
    # else the file holds. Known keys are replaced; the rest survives.
    def self.save_config(values : Values) : Nil
      path = File.join(Coach.config_dir, "config.yml")
      data = if File.file?(path)
               YAML.parse(File.read(path)).as_h? || {} of YAML::Any => YAML::Any
             else
               {} of YAML::Any => YAML::Any
             end
      # The file's own values stay as they are, a number or a boolean
      # included: only what this screen owns is rewritten, as text.
      merged = {} of String => YAML::Any
      data.each do |key, value|
        merged[key.as_s] = value
      end
      {
        "user"         => values.user,
        "source"       => values.source,
        "depth"        => values.depth.to_s,
        "pieces"       => values.pieces_name,
        "llm-provider" => values.provider,
        "llm-base-url" => values.base_url,
        "llm-model"    => values.model,
        "llm-api-key"  => values.api_key,
        "lang"         => values.language,
        "warmup"       => values.warmup,
      }.each do |key, text|
        merged[key] = YAML::Any.new(text)
      end

      Dir.mkdir_p(File.dirname(path))
      File.write(path, merged.to_yaml)
    end

    # The label of one settings row, in a fixed slot: natural-width
    # labels made every input start at a different x.
    private def label(screen : Cui::Frame, text : String) : Nil
      screen.fixed_box(LibCui::Dir::Row, 140, gap: 0) do
        screen.text(text, size: 12, nowrap: true,
          color: screen.token_color(LibCui::Token::TextMuted))
      end
    end

    private def buffer_of(text : String) : Bytes
      bytes = Bytes.new(BUF)
      # More text than the field holds is cut off, on a character's edge.
      size = {text.bytesize, BUF - 1}.min
      while size < text.bytesize && (text.byte_at(size) & 0xC0) == 0x80
        size -= 1
      end
      text.to_slice[0, size].copy_to(bytes)
      bytes
    end

    private def buffer_text(buffer : Bytes) : String
      length = buffer.index(0_u8) || buffer.size
      String.new(buffer[0, length]).strip
    end
  end
end

require "./cui"
require "./llm"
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
    @depth : Int32
    @note : String? = nil
    @saved : Bool = false
    @on_save : Values -> Nil

    def initialize(user : String, source : String, depth : Int32, pieces_name : String,
                   coach : Coach::Config?, &on_save : Values -> Nil)
      @on_save = on_save
      @user_buf = buffer_of(user)
      @source = source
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
      model : String, api_key : String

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
      )
    end

    # Draws the screen. :back when the player asked to leave.
    def frame(screen : Cui::Frame) : Symbol
      screen.column(pad: 20, gap: 14) do
        screen.row(gap: 12, align: 1) do
          screen.heading("Settings", 3)
          screen.spacer
        end

        screen.row(gap: 12, align: 1) do
          screen.text("Games", size: 12, nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
        end
        screen.row(gap: 12, align: 1) do
          screen.text("username", size: 12, nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
          screen.text_input("settings-user", @user_buf, "ralsina", grow: true)
        end
        screen.row(gap: 12, align: 1) do
          screen.text("site", size: 12, nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
          pick_site(screen)
        end

        screen.row(gap: 12, align: 1) do
          screen.text("Coach", size: 12, nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
        end
        screen.row(gap: 12, align: 1) do
          screen.text("provider", size: 12, nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
          pick_provider(screen)
        end
        screen.row(gap: 12, align: 1) do
          screen.text("endpoint", size: 12, nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
          screen.text_input("settings-base", @base_buf, "https://api.z.ai/api/coding/paas/v4", grow: true)
        end
        screen.row(gap: 12, align: 1) do
          screen.text("model", size: 12, nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
          screen.text_input("settings-model", @model_buf, "glm-5.3-flash", grow: true)
        end
        screen.row(gap: 12, align: 1) do
          screen.text("api key", size: 12, nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
          screen.text_input("settings-key", @key_buf, "the endpoint's key", grow: true)
        end

        screen.row(gap: 12, align: 1) do
          screen.text("Engine & pieces", size: 12, nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
        end
        screen.row(gap: 12, align: 1) do
          screen.text("depth", size: 12, nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
          screen.text_input("settings-depth", @depth_buf, "12", grow: true)
        end
        screen.row(gap: 12, align: 1) do
          screen.text("pieces", size: 12, nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
          pick_pieces(screen)
        end

        screen.spacer
        screen.row(gap: 12, align: 1) do
          screen.spacer
          if screen.button("Save", variant: LibCui::ButtonVariant::Primary)
            apply_depth
            SettingsScreen.save_config(values)
            @on_save.call(values)
            @note = "saved ✓"
            @saved = true
          end
          if note = @note
            screen.text(note, size: 12,
              color: screen.token_color(LibCui::Token::TextSecondary))
          end
        end
        screen.row(gap: 12, align: 1) do
          screen.spacer
          screen.text("back to the games without saving:", size: 12,
            color: screen.token_color(LibCui::Token::TextMuted))
          screen.button("back")
        end
      end

      screen.key_pressed?(LibCui::Key::Escape) ? :back : :stay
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
      {% for provider in ["openai", "jimmy"] %}
        if screen.button({{ provider }}, variant: @provider == {{ provider }} ? LibCui::ButtonVariant::Primary : LibCui::ButtonVariant::Ghost)
          @provider = {{ provider }}
        end
      {% end %}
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
      merged = {} of String => String
      data.each do |key, value|
        merged[key.as_s] = value.as_s
      end
      merged["user"] = values.user
      merged["source"] = values.source
      merged["depth"] = values.depth.to_s
      merged["pieces"] = values.pieces_name
      merged["llm-provider"] = values.provider
      merged["llm-base-url"] = values.base_url
      merged["llm-model"] = values.model
      merged["llm-api-key"] = values.api_key

      Dir.mkdir_p(File.dirname(path))
      File.write(path, merged.to_yaml)
    end

    private def buffer_of(text : String) : Bytes
      bytes = Bytes.new(BUF)
      text.to_slice.copy_to(bytes)
      bytes
    end

    private def buffer_text(buffer : Bytes) : String
      length = buffer.index(0_u8) || buffer.size
      String.new(buffer[0, length]).strip
    end
  end
end

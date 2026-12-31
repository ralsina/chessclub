require "docopt"
require "docopt/config"
require "./board"
require "./board_state"
require "./scoresheet"
require "./game"
require "./openings"
require "./cache"
require "./settings"
require "./version"
require "./lang"
require "./demo"
require "./piece_set"
require "./engine"
require "./faile"
require "./fonts"
require "./llm"
require "./proxy"
require "./coach_panel"
require "./trends_screen"
require "./preheat"
require "./practice"
require "./puzzles"
require "./threats"
require "./picker"
require "./eval_graph"
require "./key_moments"
require "./move_links"

# Chessclub: a chess board with your games on it, to step through them.
module Chessclub
  USAGE = <<-DOCOPT
    Chessclub: a chess board with your games on it.

    Usage:
      chessclub (--demo | --trends-demo) [--pieces=<set>] [--depth=<plies>] [--engine=<which>] [--width=<points>] [--height=<points>] [--llm-provider=<p>] [--llm-base-url=<url>] [--llm-model=<model>] [--llm-api-key=<key>] [--lang=<code>] [--no-coach] [--warmup=<on|off>] [--print-config]
      chessclub <pgn> [--pieces=<set>] [--depth=<plies>] [--engine=<which>] [--width=<points>] [--height=<points>] [--llm-provider=<p>] [--llm-base-url=<url>] [--llm-model=<model>] [--llm-api-key=<key>] [--lang=<code>] [--no-coach] [--warmup=<on|off>] [--print-config]
      chessclub [--user=<name>] [--source=<site>] [--pieces=<set>] [--depth=<plies>] [--engine=<which>] [--width=<points>] [--height=<points>] [--llm-provider=<p>] [--llm-base-url=<url>] [--llm-model=<model>] [--llm-api-key=<key>] [--lang=<code>] [--no-coach] [--warmup=<on|off>] [--print-config]
      chessclub --preheat [--user=<name>] [--source=<site>] [--depth=<plies>] [--engine=<which>] [--lang=<code>] [--no-coach] [--warmup=<on|off>] [--llm-provider=<p>] [--llm-base-url=<url>] [--llm-model=<model>] [--llm-api-key=<key>] [--print-config]
      chessclub --list-pieces
      chessclub [--lang=<code>] [--engine=<which>] [--print-config]
      chessclub -h | --help
      chessclub --version

    Options:
      -h --help        Show this screen.
      --version        Show version.
      --demo           Open with a sample game.
      --trends-demo    Open the trends view on a sample of games.
      --preheat        No window: fetch the latest 10 games and judge
                       them with the engine, unattended, so reviews and
                       the trends view later open from the cache. Exits
                       0 when they are all judged, 1 when they could not
                       be.
      --pieces=<set>   The piece set to draw with: one of your own sets,
                       or the bundled one (default: staunty).
      --list-pieces    Name the piece sets that can be drawn, and exit.
      --depth=<plies>  How deep Stockfish looks into each position; deeper
                       is truer and slower (a 45-move game takes about 6
                       seconds at 12 and 15 at 14). 0 turns the engine off
                       [default: 12].
      --lang=<code>    The interface's language: en, es, pt, fr or de
                       [default: en].
      --engine=<which>  Which engine to analyze with: auto, stockfish or
                        faile. auto prefers stockfish when it can be
                        found and falls back to the built-in faile
                        [default: auto].
      --no-coach    Run without the coach, even when configured: no
                    endpoint is asked and the readiness gate skips it.
      --llm-provider=<p>  Which kind of coach to ask: openai, an
                          OpenAI-compatible chat API (needs --llm-base-url
                          and --llm-model); proxy, a chessclub-proxy
                          relay (--llm-base-url is its address, no key,
                          it picks the model); or jimmy, chatjimmy.ai's
                          free unofficial chat — no key, no promises
                          [default: openai].
      --llm-base-url=<url>  The coach's endpoint: an OpenAI-compatible
                            chat API, e.g. https://api.z.ai/api/paas/v4.
      --llm-model=<model>   The model to ask, e.g. glm-5.3-flash.
      --llm-api-key=<key>   The endpoint's key, when it asks for one.
      --user=<name>    Open the latest games of this player to pick
                       from. Defaults to the `user` setting.
      --source=<site>  Which site to open the latest games of: chesscom
                       or lichess [default: chesscom].
      --width=<points>   How wide to open the window [default: 1480].
      --height=<points>  How tall to open the window [default: 840]. The
                         layout follows the window, however it is resized.
      --warmup=<on|off>  While the games list is open, judge the latest
                         10 games in the background so reviews and the
                         trends view open from the cache [default: on].
      --print-config   Print every setting as YAML, as the settings file
                       reads, and exit.

    Settings come from the command line, then CHESSCLUB_* environment
    variables (CHESSCLUB_LLM_BASE_URL, CHESSCLUB_LLM_MODEL,
    CHESSCLUB_LLM_API_KEY, CHESSCLUB_DEPTH), then the YAML file at
    ~/.config/chessclub/config.yml, then the defaults above. The coach
    chat only works once --llm-base-url and --llm-model say where to ask.
    With no game given, a `user` setting opens their latest games.
    DOCOPT

  WINDOW_WIDTH  = 1480
  WINDOW_HEIGHT =  840
  BOARD_SIZE    =  640
  # The columns beside the board: the game, and the coach's place.
  GAME_COLUMN_WIDTH = 380
  CHAT_COLUMN_WIDTH = 310
  MOVE_LIST_HEIGHT  = 460
  CHAT_HEIGHT       = 460
  # How far down a scroll area a move the list jumps to is put, in points,
  # and how tall one of its rows is.
  MOVE_IN_VIEW = 180
  # Frames the scoresheet's follow keeps asking after a jump.
  SCROLL_TRIES    = 20
  MOVE_ROW_HEIGHT = 36
  # A timed row also carries the clock text and its draining bar under
  # the move: a 36pt button, a line of text, the 5pt bar and their gaps.
  TIMED_MOVE_ROW_HEIGHT = 64
  # Room for a move, its mark and its evaluation, at the widest.
  MOVE_CELL_WIDTH = 150

  # What fits the window right now: how big the board may be, how wide
  # the side columns are, and how tall the scroll areas are. Recomputed
  # on every frame, since the window can be resized at any moment.
  record Layout, board : Int32, game_w : Int32, chat_w : Int32, cell_w : Int32,
    san_w : Int32, moves_h : Int32, chat_h : Int32, narrow : Bool, stacked : Bool = false do
    # The window's chrome around the content: header, separator, padding,
    # and the gaps between columns.
    CHROME_W = 124
    CHROME_H =  98

    # The side columns give back width they cannot use: the game column
    # stays between 280 and 520, the coach's between 240 and 300, and the
    # board takes the rest, between 256 and 780. Their smallest sum is
    # 900 — under it the coach moves to a compact full-width strip below
    # the board; under 576 even board and game no longer fit side by
    # side, so the board centers on top and the game card takes the full
    # width under it.
    def self.of(vw : Int32, vh : Int32) : Layout
      content_h = vh - CHROME_H

      # The board card also carries the captured-material rows: give them
      # their room.
      captured_room = 58

      if vw >= 900
        chat_w = (vw / 5).to_i.clamp(240, 300)
        board = {content_h - captured_room, vw - CHROME_W - 380 - chat_w}.min.clamp(256, 780)
        game_w = (vw - CHROME_W - chat_w - board).clamp(280, 520)
        cell_w = ((game_w - 52) / 2).to_i.clamp(108, 150)
        san_w = cell_w >= 132 ? 64 : 54
        Layout.new(board, game_w, chat_w, cell_w, san_w,
          (content_h - 240 - EvalGraph::ROOM).clamp(140, 620), (content_h - 178).clamp(100, 2000), false)
      elsif vw >= 576
        # Board and game on top, the coach in a compact strip below with
        # what is left of the window. The game column keeps its chrome
        # spare: no engine line, the coach's note as one quiet line.
        game_w = (vw - 176 - 320).clamp(280, 460)
        board = {content_h - captured_room - 430, vw - 176 - game_w}.min.clamp(240, 720)
        row_h = {board + 24, 300}.max
        # The cell fits inside the move card: number, two cells and the
        # card's own padding have to add up.
        cell_w = ((game_w - 62) / 2).to_i.clamp(96, 150)
        san_w = cell_w >= 118 ? 64 : 48
        Layout.new(board, game_w, vw - 72, cell_w, san_w,
          (row_h - 210).clamp(110, 560), (content_h - row_h - 144).clamp(60, 2000), true)
      else
        # Stacked: a centered board over a full-width game card, the
        # coach's strip below. The card adds padding, the eval bar and
        # their gap to the board's width — 92 points here. The height
        # budget has to fit board, game card and coach strip with their
        # chrome, or the column squeezes the game card away entirely:
        # board takes the width and the spare height, the move list goes
        # compact (it scrolls), the coach strip gets what is left.
        game_w = vw - 40
        board = {vw - 92, content_h - 660}.min.clamp(240, 720)
        row_h = {board + 24, 300}.max
        cell_w = ((game_w - 62) / 2).to_i.clamp(96, 150)
        san_w = cell_w >= 118 ? 64 : 48
        Layout.new(board, game_w, vw - 72, cell_w, san_w,
          140, (content_h - row_h - 520).clamp(120, 2000), true, true)
      end
    end
  end
  # The coach's opening question, asked behind the scenes once the game
  # has been judged.
  SUMMARY_QUESTION = "Summarize this game for the player described in the context (or for the spectator, if the context says spectator): how it went, which moments — and whose moves, yours or your opponent's — decided it, and one concrete thing to practise next time — named as a habit, not a platitude. A few sentences. Never attribute an opponent's move to the player. Never call a move a blunder unless it is on the Blunders line in the context, and do not start with a greeting or preamble — write the summary itself directly."
  # The depths the engine menu offers.
  DEPTHS = [8, 10, 12, 14, 16, 18, 20]

  def self.run(argv : Array(String)) : Nil
    options = Docopt.docopt_config(USAGE, argv,
      config_file_path: File.join(Coach.config_dir, "config.yml"),
      env_prefix: "CHESSCLUB",
      version: "chessclub #{VERSION}",
      exit: false,
      print_config_option: "--print-config")
  rescue Docopt::ConfigExit
    # --help, --version and --print-config have already printed.
    return
  rescue error : Docopt::DocoptExit
    abort "#{error.message}\n\n#{USAGE}"
  rescue error : Docopt::DocoptLanguageError
    abort "chessclub: #{error.message}"
  else
    run_with(options)
  end

  # A numeric setting: the command line gives it as text, the settings
  # file and the environment may give it as a number.
  def self.int_setting(options : Docopt::ConfigOptions, key : String) : Int32
    case value = options[key]?
    when Int32   then value
    when Int64   then value.to_i32
    when Float64 then value.to_i32
    when String  then value.to_i? || 0
    else              0
    end
  end

  # The coach to ask, as the options say: chatjimmy.ai's free chat when
  # picked by name, a chessclub-proxy relay, or an OpenAI-compatible
  # endpoint otherwise.
  private def self.coach_config_of(options : Docopt::ConfigOptions) : Coach::Config?
    coach_from((options.string?("--llm-provider") || "openai"),
      options.string?("--llm-base-url"),
      options.string?("--llm-model"),
      options.string?("--llm-api-key"))
  end

  # The coach config for a set of settings: the coach_from rules are the
  # settings window's too.
  def self.coach_from(provider : String, base_url : String?, model : String?,
                      api_key : String?) : Coach::Config?
    case provider.downcase
    when "jimmy", "chatjimmy"
      jimmy_coach(model)
    when "proxy"
      # The relay chooses the model and holds the key: its address is
      # all it takes. No address means there is no coach.
      proxy_coach(base_url)
    else
      openai_coach(base_url, model, api_key)
    end
  end

  # The coach that needs no key at all.
  private def self.jimmy_coach(model : String?) : Coach::Config
    # The model field holds the z.ai model by default, and jimmy has its
    # own: sending it a model it does not know would fail every time. A
    # model named for jimmy is left alone.
    chosen = model
    chosen = "llama3.1-8B" if chosen.nil? || chosen.empty? || chosen == "glm-5.3-flash"
    Coach::Config.new("https://chatjimmy.ai/api/chat", chosen, nil, provider: "jimmy")
  end

  # The coach through the user's own relay.
  private def self.proxy_coach(base_url : String?) : Coach::Config?
    return if base_url.nil? || base_url.empty?

    Coach::Config.new(base_url, Proxy::DEFAULT_MODEL, nil, provider: "proxy")
  end

  # The coach at an endpoint of the user's own.
  private def self.openai_coach(base_url : String?, model : String?, api_key : String?) : Coach::Config?
    return if base_url.nil? || model.nil? || base_url.empty? || model.empty?

    # No key means the other end will refuse every request. Rather than
    # send them, the coach talks to jimmy, which needs no key at all: the
    # user is not left with a coach that cannot answer.
    if keyless?(api_key, base_url)
      return jimmy_coach(model)
    end

    Coach::Config.new(base_url, model, api_key)
  end

  # Whether the endpoint they named needs no key of their own: the
  # default one does, and their own server may not.
  private def self.keyless?(api_key : String?, base_url : String) : Bool
    (api_key.nil? || api_key.empty?) && base_url == Proxy::DEFAULT_UPSTREAM
  end

  # Which site the games are fetched from, as the options say.
  private def self.source_of(options : Docopt::ConfigOptions) : String
    options.string?("--source") || "chesscom"
  end

  # Which engine the flags ask for: auto, stockfish or faile.
  private def self.engine_of(options : Docopt::ConfigOptions) : String
    options.string?("--engine") || "auto"
  end

  # The review of one game, opened with whatever the player is known as.
  private def self.review_window(game : Game, pieces : PieceSet, depth : Int32,
                                 coach : Coach::Config?, user : String?,
                                 engine : String = "auto") : Window
    Window.new(game, pieces, depth, coach, user: user || "", engine: engine)
  end

  # The trends view over the sample games: the same walk the games list
  # offers, where a clicked moment opens its game on that move and
  # leaving the game comes back here.
  private def self.run_trends_demo(app : Cui::App, pieces : PieceSet, depth : Int32,
                                   coach : Coach::Config?, user : String?, engine : String) : Nil
    trends = TrendsScreen.new(Chessclub.demo_trends, "ralsina", pieces, depth, coach, engine)
    review = nil
    app.run do |screen|
      if window = review
        if window.frame(screen) == :back
          window.close
          review = nil
        end
      elsif trends.frame(screen) == :stay && (asked = trends.take_open_ply)
        summary, ply = asked
        review = Window.new(Game.load(summary.pgn), pieces, depth, coach, backable: true,
          user: user || "", engine: engine, ply: ply, time_class: summary.time_class)
      end
    end
  end

  # One game's review: the demo game, or the PGN file given.
  private def self.run_one_review(app : Cui::App, options : Docopt::ConfigOptions, pieces : PieceSet,
                                  depth : Int32, coach : Coach::Config?, user : String?) : Nil
    game_text = options.bool?("--demo") ? DEMO_PGN : File.read(options.string("<pgn>"))
    window = review_window(Game.load(game_text), pieces, depth, coach, user,
      engine_of(options))
    app.run { |screen| window.frame(screen) }
  end

  # Whether the background warm-up is wanted. The config file may hold
  # the word or YAML's own boolean (`warmup: off` parses as false).
  private def self.warmup_of(options : Docopt::ConfigOptions) : Bool
    value = options["--warmup"]?
    return false if value == false

    text = value.try(&.to_s.downcase)
    !(text.nil? || text.in?("off", "false", "no"))
  end

  # The unattended pre-heat: judge the latest games now so opening them
  # later costs nothing. Headless: no window is ever built.
  private def self.run_preheat(options : Docopt::ConfigOptions) : Int32
    user = options.string?("--user") || ""
    if user.empty?
      STDERR.puts Lang.t("no user to preheat: give --user=<name>, or set user in the config")
      return 1
    end

    source = source_of(options)
    begin
      summaries = source == "lichess" ? Lichess.latest(user, limit: 10) : Chesscom.latest(user)
    rescue error
      STDERR.puts "chessclub: #{error.message}"
      return 1
    end
    Preheat.run(summaries.first(10), user, engine_of(options), int_setting(options, "--depth"))
  end

  private def self.run_with(options : Docopt::ConfigOptions) : Nil
    if options.bool?("--list-pieces")
      puts PieceSet.available.join("\n")
      return
    end

    if options.bool?("--preheat")
      exit run_preheat(options)
    end

    # Background tasks run on Isolated contexts that return their thread
    # to the shared pool when done. Expire idle pooled threads after 30s
    # rather than the default 5 minutes so bursts don't keep a pool warm
    # long after the user navigated away from a view.
    Fiber::ExecutionContext.thread_keepalive = 30.seconds

    Lang.code = options.string?("--lang")

    coach = coach_config_of(options)
    coach = nil if options.bool?("--no-coach")

    pieces = PieceSet.open(options.string?("--pieces") || PieceSet::BUNDLED)
    depth = int_setting(options, "--depth")
    user = options.string?("--user")
    app = Cui::App.new(title: "Chessclub",
      width: int_setting(options, "--width"), height: int_setting(options, "--height"),
      min_width: 400, min_height: 480,
      theme: LibCui::ThemeMode::Dark, accent: LibCui::Accent::Amber)
    begin
      if options.bool?("--trends-demo")
        run_trends_demo(app, pieces, depth, coach, user, engine_of(options))
      elsif options.bool?("--demo") || options.string?("<pgn>")
        run_one_review(app, options, pieces, depth, coach, user)
      else
        # Nobody named yet: the shell opens on the welcome screen instead
        # of exiting, and the games list waits for a name.
        shell = Shell.new(user || "", pieces, depth, coach, source_of(options),
          engine_preference: engine_of(options), warmup: warmup_of(options))
        app.run { |screen| shell.frame(screen) }
        shell.close
      end
    ensure
      app.close
    end
  rescue error : Pgn::Error
    abort "chessclub: #{error.message}"
  rescue error : ArgumentError
    abort "chessclub: #{error.message}"
  rescue error : File::NotFoundError
    abort "chessclub: #{error.message}"
  end

  # The bar beside the board: how good the position is for white, as the
  # part of it that is light, growing from below.
  class EvalBar
    WIDTH = 18
    LIGHT = LibCui::Color.new(r: 245_u8, g: 245_u8, b: 240_u8, a: 255_u8)
    DARK  = LibCui::Color.new(r: 70_u8, g: 68_u8, b: 64_u8, a: 255_u8)
    LINE  = LibCui::Color.new(r: 255_u8, g: 255_u8, b: 255_u8, a: 255_u8)

    PAINT = ->(ui : Pointer(Void), rect : LibCui::Rect, user : Void*) {
      bar = Box(EvalBar).unbox(user)
      bar.paint(ui, rect)
    }

    # How much of the bar is light: half an even game, all of it a win.
    @share : Float32 = 0.5_f32
    property share
    # The bar itself, as the paint callback gets it back.
    @box : Void* = Pointer(Void).null

    def box : Void*
      @box
    end

    def initialize
      @box = Box.box(self)
    end

    # Sets the bar from an evaluation, or to even without one.
    def show(score : Score?) : Nil
      self.share = score ? EvalBar.share_of(score) : 0.5_f32
    end

    def draw(screen : Cui::Frame, height : Number) : Nil
      screen.canvas("eval-bar", WIDTH, height, PAINT, box)
    end

    # The share as lichess draws it: an eval in centipawns becomes odds
    # through a sigmoid, so +1.00 is about 73% and +3.00 about 95%; a mate
    # is all but won.
    def self.share_of(score : Score) : Float32
      if score.mate_in
        return score.centipawns >= 0 ? 0.98_f32 : 0.02_f32
      end

      odds = 1.0_f64 / (1.0_f64 + 10.0_f64 ** (-score.centipawns / 400.0_f64))
      odds.clamp(0.03, 0.97).to_f32
    end

    protected def paint(ui : Pointer(Void), rect : LibCui::Rect) : Nil
      rounded = LibCui::Corners.new(tl: 6, tr: 6, br: 6, bl: 6)
      LibCui.draw_rect(ui, rect, rounded, DARK)
      light = LibCui::Rect.new(x: rect.x, y: rect.y + rect.h * (1.0_f32 - share), w: rect.w, h: rect.h * share)
      LibCui.draw_rect_border(ui, light, rounded, LIGHT, LINE, 1.0_f32)
    end
  end

  # One piece of the set, drawn on its own: the app's mark in the header.
  class PieceMark
    SIZE  = 30
    PLAIN = LibCui::Color.new(r: 255_u8, g: 255_u8, b: 255_u8, a: 255_u8)

    PAINT = ->(ui : Pointer(Void), rect : LibCui::Rect, user : Void*) {
      mark = Box(PieceMark).unbox(user)
      mark.paint(ui, rect)
    }

    # The mark itself, as the paint callback gets it back.
    @box : Void* = Pointer(Void).null

    def box : Void*
      @box
    end

    def initialize(@pieces : PieceSet, @piece : Piece)
      @box = Box.box(self)
    end

    def draw(screen : Cui::Frame, size : Number = SIZE) : Nil
      screen.canvas("piece-mark", size, size, PAINT, box)
    end

    protected def paint(ui : Pointer(Void), rect : LibCui::Rect) : Nil
      texture = @pieces.image(@piece, ui, rect.w)
      return if texture.nil? || texture.zero?

      whole = LibCui::Rect.new(x: 0, y: 0, w: 1, h: 1)
      LibCui.draw_image(ui, texture, rect, whole, LibCui::Corners.new, PLAIN)
    end
  end

  # What is on screen: the games to pick from, and the one being
  # reviewed, until the player goes back to the list.
  class Shell
    @settings : SettingsScreen? = nil
    @pieces_name : String
    # A first launch with nobody named: the settings screen stands in
    # for the games list until a name is saved.
    @onboarding : Bool
    # The quiet cache warmer: the latest games' verdicts, judged while
    # the games list is on screen and nothing else needs the engine.
    @preheat : Trends::Batch? = nil
    # A game of their own against the engine.
    @practice : PracticeScreen? = nil
    # The window's size as last drawn, and the frames still owed after
    # it changed.
    @viewport : LibCui::Vec2? = nil
    @settle : Int32 = 0
    SETTLE_FRAMES = 4
    # Their own blunders, as puzzles.
    @puzzles : PuzzlesScreen? = nil

    @piece_sets : Hash(String, PieceSet)

    def initialize(@user : String, @pieces : PieceSet, @depth : Int32, @coach : Coach::Config?,
                   @source : String = "chesscom", @pieces_name : String = PieceSet::BUNDLED,
                   @engine_preference : String = "auto", @warmup : Bool = true)
      @piece_sets = {@pieces_name => @pieces}
      @onboarding = @user.empty?
      @picker = Picker.new(@user, @source, @pieces, @depth, @engine_preference)
      @settings = welcome_settings if @onboarding
    end

    def frame(screen : Cui::Frame) : Nil
      Fonts.install_once(screen)
      if review = @review
        if review.frame(screen) == :back
          review.close
          @review = nil
        end
      elsif settings = @settings
        # Left without saving: the list stands as it was.
        @settings = nil if settings.frame(screen) == :back
      elsif trends = @trends
        if trends.frame(screen) == :back
          trends.close
          @trends = nil
        end
        if asked = trends.take_open_ply
          summary, ply = asked
          # The review sits over the trends view; leaving it comes back
          # here.
          @review = Window.new(Game.load(summary.pgn), @pieces, @depth, @coach, backable: true, user: @user,
            engine: @engine_preference, ply: ply, time_class: summary.time_class)
        end
      elsif practice = @practice
        drive_practice(screen, practice)
      elsif puzzles = @puzzles
        drive_puzzles(screen, puzzles)
      elsif picker = @picker
        drive_picker(screen, picker)
      end

      # Branch-independent: keep frames coming while the warmer has work,
      # or the frame that leaves a review for the list (which runs the
      # review branch) would be the last one ever.
      screen.request_wakeup(0.1_f32) if @preheat.try(&.running?)
      settle_after_resize(screen)
      # And keep waking: a window dragged to a new size while nothing
      # animates would otherwise go on showing the layout of the old one
      # until some other event asks for a frame.
    end

    # A window dragged to a new size gets its frames from the toolkit's
    # own resize handling; the last of those can be laid out for a size
    # the window no longer has, and nothing asks for another. So a change
    # of size is followed by a few frames of the ordinary loop, whatever
    # is on screen.
    private def settle_after_resize(screen : Cui::Frame) : Nil
      viewport = screen.viewport_size
      if viewport != @viewport
        @viewport = viewport
        @settle = SETTLE_FRAMES
      elsif @settle > 0
        @settle -= 1
      end
      return unless @settle > 0

      # A few frames of the ordinary loop, with a timer to be sure they
      # come: a compositor that delivers its last size change quietly
      # would otherwise leave the old size's layout on screen.
      screen.request_wakeup(0.05_f32)
    end

    # The practice game's share of the frame: leaving it, or handing the
    # finished game to the ordinary review.
    private def drive_practice(screen : Cui::Frame, practice : PracticeScreen) : Nil
      if practice.frame(screen) == :back
        practice_exited(practice)
      elsif pgn = practice.take_review_pgn
        # Hand the finished game to the review without two engines on it.
        practice.release_engine
        # The practice headers name the player; the review is told the
        # same name, or with an empty one it loses the label.
        @review = Window.new(Game.load(pgn), @pieces, @depth, @coach, backable: true,
          user: @user.presence || "you", engine: @engine_preference)
      end
      # Keep the puzzles underneath informed while a play-through runs.
      if practice.scenario? && (summary = practice.scenario_summary)
        @puzzles.try(&.note_play_through_summary(summary))
      end
    end

    # Leaving a practice screen: back to whatever sits underneath — the
    # puzzles list when it launched a play-through, else the games list.
    private def practice_exited(practice : PracticeScreen) : Nil
      summary = practice.scenario_summary
      was_scenario = practice.scenario?
      practice.close
      @practice = nil if @practice.same?(practice)
      @puzzles.try(&.note_play_through_summary(summary)) if was_scenario
    end

    # The puzzles' share of the frame: leaving, or handing a puzzle's
    # game to the ordinary review or play-through practice.
    private def drive_puzzles(screen : Cui::Frame, puzzles : PuzzlesScreen) : Nil
      if puzzles.frame(screen) == :back
        puzzles.close
        @puzzles = nil
      elsif game = puzzles.take_review_game
        @review = Window.new(game, @pieces, @depth, @coach, backable: true, user: @user,
          engine: @engine_preference)
      else
        launch_requested_scenario
      end
    end

    # Launch a scenario requested by PuzzlesScreen on top of it (Practice
    # precedes Puzzles in frame's priority order), keeping the puzzles
    # screen alive and its index/solved state intact underneath.
    private def launch_requested_scenario : Bool
      puzzles = @puzzles || return false
      scenario = puzzles.take_scenario_request || return false

      @practice.try(&.close)
      @practice = PracticeScreen.new(@pieces, @depth, @engine_preference, @user.presence || "you", @coach,
        scenario: scenario)
      true
    end

    # The games list's share of the frame: a picked game, the trends, the
    # settings, and the quiet cache warmer underneath it all.
    private def drive_picker(screen : Cui::Frame, picker : Picker) : Nil
      if text = picker.frame(screen)
        summary = picker.games.find { |item| item.pgn == text }
        @review = Window.new(Game.load(text), @pieces, @depth, @coach, backable: true, user: @user,
          engine: @engine_preference, time_class: summary.try(&.time_class))
      elsif picker.trends_requested?
        @trends = TrendsScreen.new(picker.games, @user, @pieces, @depth, @coach, @engine_preference)
      elsif picker.practice_requested?
        practice = PracticeScreen.new(@pieces, @depth, @engine_preference, @user.presence || "you", @coach)
        practice.target_elo = PlayThrough.typical_user_elo(picker.games, @user) || 1400
        @practice = practice
      elsif picker.puzzles_requested?
        @puzzles = PuzzlesScreen.new(picker.games, @pieces, @depth, @engine_preference,
          @user.presence || "you", @coach)
      elsif picker.settings_requested?
        open_settings
      end
      drive_preheat(screen)
    end

    def close : Nil
      @puzzles.try(&.close)
      @puzzles = nil
      @review.try(&.close)
      @review = nil
      @trends.try(&.close)
      @trends = nil
      @preheat.try(&.cancel)
      @preheat = nil
      @practice.try(&.close)
      @practice = nil
    end

    # The quiet cache warmer, driven only while the games list is on
    # screen: any other view — a review, the trends, the settings —
    # leaves it unpolled, its engine idling, and it resumes when the
    # player comes back. Done, it frees the engine and goes away.
    private def drive_preheat(screen : Cui::Frame) : Nil
      batch = @preheat
      if batch.nil?
        # Started the frame the games arrive on, which is also the last
        # frame the loading spinner asks for: fall through and poll, or
        # no further frame would ever come.
        if @warmup && !@user.empty? && (games = @picker.try(&.games_shown?))
          batch = Trends::Batch.new(games.first(10), @user, @engine_preference, @depth)
          @preheat = batch
        else
          return
        end
      end

      batch.poll
      # The idle list asks for no frames of its own: keep the pump
      # running while the warmer has work.
      screen.request_wakeup(0.1_f32) if batch.running?
      if batch.done?
        batch.cancel
        @preheat = nil
      end
    end

    # A settings screen with the welcome title on the first run; the
    # block lands on the games list once a name is saved.
    private def welcome_settings : SettingsScreen
      SettingsScreen.new(@user, @source, @depth, @pieces_name, Lang.code, @warmup ? "on" : "off", @coach) do |values|
        apply_settings(values)
        # On the first run a saved name is the whole point of the screen:
        # land on the games list instead of asking to leave it.
        if @onboarding
          @onboarding = false
          @settings = nil
        end
      end.tap do |settings|
        if @onboarding
          settings.title = Lang.t("Welcome to Chessclub")
          settings.hint = Lang.t("Who are you on chess.com or lichess? Name yourself, tune the rest, and Save — your games list opens.")
        end
      end
    end

    private def open_settings : Nil
      @settings = welcome_settings
    end

    # What the settings screen saved: the in-memory values move over so
    # the next game and the games list use them, and the file gains the
    # same values merged into whatever else it holds.
    def apply_settings(values : SettingsScreen::Values) : Nil
      Lang.code = values.language
      # The games list only depends on who and where: it is fetched
      # again only when one of those moved.
      list_moved = values.user != @user || values.source != @source
      depth_changed = values.depth != @depth
      pieces_changed = PieceSet.available.includes?(values.pieces_name) && values.pieces_name != @pieces_name
      @user = values.user
      @source = values.source
      @depth = values.depth
      if pieces_changed
        @pieces_name = values.pieces_name
        @pieces = (@piece_sets[@pieces_name] ||= PieceSet.open(values.pieces_name))
      end
      @coach = Chessclub.coach_from(values.provider, values.base_url.presence,
        values.model.presence, values.api_key.presence)
      @warmup = values.warmup != "off"
      if list_moved
        @preheat.try(&.cancel)
        @preheat = nil
        @practice.try(&.close)
        @practice = nil
        @trends.try(&.close)
        @trends = nil
        @picker = Picker.new(@user, @source, @pieces, @depth, @engine_preference)
      else
        if pieces_changed || depth_changed
          @picker.try(&.update_context(@pieces, @depth))
        end
        if depth_changed
          @preheat.try(&.cancel)
          @preheat = nil
        end
      end
    end
  end

  # The coach's face, an image riding in the binary like the fonts do
  # and unpacked to the cache on first use, because the texture loader
  # reads paths.
  class CoachFace
    SIZE  = 44
    IMAGE = {{ read_file("#{__DIR__}/../assets/coach/face.png") }}

    PAINT = ->(ui : Pointer(Void), rect : LibCui::Rect, user : Void*) {
      face = Box(CoachFace).unbox(user)
      face.paint(ui, rect)
    }

    @box : Void* = Pointer(Void).null
    @texture : LibCui::Texture? = nil

    def initialize
      @box = Box.box(self)
    end

    def box : Void*
      @box
    end

    def draw(screen : Cui::Frame) : Nil
      screen.canvas("coach-face", SIZE, SIZE, PAINT, box)
    end

    # The image's file, written next to the piece images once.
    def self.path : String
      dir = File.join(ENV["XDG_CACHE_HOME"]? || File.join(ENV["HOME"], ".cache"), "chessclub", "coach")
      file = File.join(dir, "face.png")
      unless File.exists?(file)
        Dir.mkdir_p(dir)
        File.write(file, IMAGE)
      end
      file
    end

    protected def paint(ui : Pointer(Void), rect : LibCui::Rect) : Nil
      texture = @texture ||= LibCui.image_load_scaled(ui, CoachFace.path, 96, 96)
      return if texture.nil? || texture.zero?

      whole = LibCui::Rect.new(x: 0, y: 0, w: 1, h: 1)
      plain = LibCui::Color.new(r: 255_u8, g: 255_u8, b: 255_u8, a: 255_u8)
      LibCui.draw_image(ui, texture, rect, whole, LibCui::Corners.new, plain)
    end
  end

  # The pieces one side has captured, drawn from the piece set.
  class CapturedRow
    SIZE = 22

    # The size the row is currently drawn at: the caller may shrink it
    # when a massacre does not fit the board's width.
    @draw_size : Int32 = SIZE

    # The piece size for `count` captured pieces within `available`
    # points (a side's half of the board card), leaving room for the
    # material-lead text when `lead`: full size while it fits, then
    # shrinking, never below 12.
    def self.size_for(count : Int32, available : Int32, lead : Bool) : Int32
      return SIZE if count.zero?

      budget = available // 2 - (lead ? 30 : 0) - count * 2
      {SIZE, budget // count}.min.clamp(12, SIZE)
    end

    PAINT = ->(ui : Pointer(Void), rect : LibCui::Rect, user : Void*) {
      row = Box(CapturedRow).unbox(user)
      row.paint(ui, rect)
    }

    @box : Void* = Pointer(Void).null

    # The pieces this row's side took from the opponent.
    property kinds : Array(Kind) = [] of Kind

    def box : Void*
      @box
    end

    def initialize(@pieces : PieceSet, @side : Side)
      @box = Box.box(self)
    end

    # Draws the row with pieces `size` points tall; the caller computes
    # the size so the whole row stays inside the board's width.
    def draw(screen : Cui::Frame, size : Int32) : Nil
      @draw_size = size
      count = @kinds.size
      width = count.zero? ? 1 : count * (size + 2) - 2
      screen.canvas("captured-#{@side == Side::White ? "w" : "b"}", width, size, PAINT, @box)
    end

    protected def paint(ui : Pointer(Void), rect : LibCui::Rect) : Nil
      whole = LibCui::Rect.new(x: 0, y: 0, w: 1, h: 1)
      plain = LibCui::Color.new(r: 255_u8, g: 255_u8, b: 255_u8, a: 255_u8)
      size = @draw_size
      @kinds.each_with_index do |kind, index|
        piece = Piece.new(@side, kind)
        texture = @pieces.image(piece, ui, size.to_f32)
        next if texture.nil? || texture.zero?

        LibCui.draw_image(ui, texture, LibCui::Rect.new(
          x: rect.x + index * (size + 2), y: rect.y, w: size, h: size,
        ), whole, LibCui::Corners.new, plain)
      end
    end
  end

  # One frame of the window: the evaluation bar and the board on the left,
  # the game, as the engine judged it, in the middle, and the coach's
  # place on the right.
  class Window
    @selected : Square? = nil
    @shown_ply : Int32 = -1
    # A jump — a moment clicked in the trends view — lands on the first
    # frame, before the scoresheet's scroll exists to receive the
    # scroll; the follow keeps asking until it sticks.
    @scroll_retry : Int32 = 0
    @flight : Flight? = nil
    # The evaluation picture under the moves, on a wide window.
    @graph = EvalGraph.new
    # The hint arrows' texture cache outlives the per-frame Board.
    @arrow_cache = Hash(Tuple(Square, Square, Int32, UInt32), LibCui::Texture).new
    @threat_cache : Hash(String, Array(Tuple(Square, Square))) = {} of String => Array(Tuple(Square, Square))
    # The opening, when the headers are silent and the explorer knows.
    @openings : Openings::Lookup
    @opening_label : String? = nil
    # The analysis cache: the key this review's answers go under, and
    # the summary text once the coach's first reply has landed.
    # The moves that decided the game, as chips.
    @moments : Array(KeyMoments::Moment) = [] of KeyMoments::Moment
    @cache_key : String? = nil
    @summary_text : String? = nil
    # The what-if line: a game cloned at the ply where the player went
    # off the script, their tried moves on it, and the engine's word on
    # the position they reached. Its engine is its own, closed on exit.
    @branch : Game? = nil
    @time_class_hint : String? = nil
    @branch_at : Int32 = 0
    @branch_engine : EngineBase? = nil
    # Which engine the player asked for: auto, stockfish or faile.
    @engine_preference : String = "auto"
    @branch_eval : Evaluation? = nil
    # Position key (first four FEN fields) the branch evaluation belongs
    # to: an evaluation from another position is never shown or arrowed.
    @branch_eval_key : String? = nil
    @branch_eval_requested_key : String? = nil
    # One BoardState per frame, shared by board, bars, badges and arrows.
    @board_state_cache : BoardState? = nil
    # Where the what-if board was last drawn, for its glide.
    @shown_branch_ply : Int32 = -1
    @engine : EngineBase? = nil
    @analyst : Analyst? = nil
    # Every verdict the window knows, from the analyst or the cache —
    # the one hash the review reads.
    @verdicts : Hash(Int32, Verdict) = {} of Int32 => Verdict
    @verdicts_key : String? = nil
    @verdicts_saved : Bool = false
    @judgements : Hash(Int32, Judgement) = {} of Int32 => Judgement
    @judged : Int32 = 0
    # Why there is no main analysis, when there is none.
    @engine_note : String? = nil
    # A what-if branch engine failure — separate from @engine_note so a
    # failed branch search never disables the main depth menu or claims
    # the main engine is off.
    @branch_note : String? = nil
    # The coach's column: the face, the conversation, the input.
    @panel : CoachPanel
    @eval_bar = EvalBar.new
    @mark : PieceMark
    @captured_w : CapturedRow
    @captured_b : CapturedRow
    @material_lead : Int32 = 0
    @initial_time : Float64? = nil
    # The chat with the coach, when an endpoint for one is configured.
    @coach : Coach?
    # Why there is no coach, when there is none.
    @coach_note : String? = nil
    # The coach opened the conversation itself once.
    @coach_seeded : Bool = false
    # Whether a games list to go back to exists.
    @backable : Bool = false
    # The coach's one-line comment per move, asked for once the whole
    # game has been judged, so stepping shows them without waiting.
    @coach_comments : Hash(Int32, String) = {} of Int32 => String
    # The review stays behind a spinner until the engine and the coach
    # have both finished reading, so the feedback is complete.
    @ready : Bool = false
    # What fits the window right now.
    @layout : Layout

    def initialize(@game : Game, @pieces : PieceSet, @depth : Int32, coach : Coach::Config?,
                   backable : Bool = false, @user : String = "", engine : String = "auto", ply : Int32? = nil,
                   time_class : String? = nil)
      @engine_preference = engine
      @time_class_hint = time_class
      # Opened on a move, as from the trends view's worst moments.
      @game.goto(ply) if ply && ply >= 0 && ply <= @game.size
      @openings = Openings::Lookup.new
      @openings.start(@game)
      @layout = Layout.of(WINDOW_WIDTH, WINDOW_HEIGHT)
      @mark = PieceMark.new(@pieces, Piece.from_fen('N'))
      @captured_w = CapturedRow.new(@pieces, Side::White)
      @captured_b = CapturedRow.new(@pieces, Side::Black)
      start_analysis(depth) if depth > 0
      if coach
        @coach = Coach.new(coach) { CoachContext.of(@game, @verdicts, @judgements, @game.ply, @coach_comments, @user.empty? ? nil : @user, what_if_text) }
      else
        @coach_note = "no endpoint configured"
        @ready = true
      end
      @panel = CoachPanel.new(@coach, @coach_note)
      # The coach's words link the moves it names: a click goes to the
      # move, off any what-if line.
      @panel.moves = @game.moves
      @panel.on_move = ->(move_ply : Int32) do
        end_what_if
        @game.goto(move_ply)
      end
      @panel.balloon = -> { balloon_text }
      @panel.note_line = -> { chat_note }
      @panel.copy_source = -> { coach_copy_text }
      @backable = backable
      open_the_conversation if @analyst.nil?
    end

    # Stops the engines, for when the game is left.
    def close : Nil
      @analyst = nil
      @engine.try(&.close)
      @engine = nil
      @openings.close
      end_what_if
    end

    private def start_analysis(depth : Int32) : Nil
      # Check the cache from the engine's identity before starting any
      # process: a cached review opens with zero engines spawned.
      if identity = Trends::Identity.of(@engine_preference)
        @engine_name = identity.name
        limit = identity.max_depth
        depth_now = depth > limit ? limit : depth
        key = VerdictsCache.key(identity.fingerprint, depth_now, @game)
        @verdicts_key = key
        @verdicts_saved = false
        if cached = VerdictsCache.load(key, @game)
          apply_verdicts(cached)
          @analyst = nil
          @engine = nil
          return
        end
      end

      engine = EngineBase.build(@engine_preference)
      @engine = engine
      @engine_name = engine.name
      depth_now = effective_depth(depth)
      key = VerdictsCache.key(engine.fingerprint, depth_now, @game)
      @verdicts_key = key
      @verdicts_saved = false

      analyst = Analyst.new(@game, engine, depth_now)
      @analyst = analyst
      # The analyst fills its own hash in; the window reads it live.
      @verdicts = analyst.verdicts
      analyst.start
      if err = analyst.error
        fail_analysis(err)
      end
    rescue ex : Engine::Error
      @engine_note = ex.message
    end

    # Replaces the analysis wholesale, as the cache does.
    private def apply_verdicts(verdicts : Hash(Int32, Verdict)) : Nil
      @verdicts = verdicts
      @judged = verdicts.size
      @judgements = Review.of(@game, verdicts)
      @moments = compute_moments
    end

    # The moments of this game, from the engine's grades.
    private def compute_moments : Array(KeyMoments::Moment)
      KeyMoments.of(@judgements, @game.moves)
    end

    # The depth the engine will actually search: a deeper setting than
    # the engine can be trusted with is clamped to its limit.
    private def effective_depth(depth : Int32) : Int32
      limit = @engine.try(&.max_depth)
      limit && depth > limit ? limit : depth
    end

    # The engine's name, for the depth menu and the readiness line. On
    # a cached run there is no engine: the name outlives it.
    @engine_name : String? = nil

    private def engine_name : String
      @engine.try(&.name) || @engine_name || "stockfish"
    end

    # Where the scoresheet's scroll puts a move in view. Timed rows are
    # taller, and the rows are butted together with no gap, so the pitch
    # is just the row height. The move lands a screenful down, but in a
    # short list that would push it below the fold, so it is never
    # scrolled past the bottom of view.
    WHAT_IF_MOVES_RESERVE = 170

    # Scoresheet scroll height, giving back room to the what-if strip when
    # a line is open so the column below the card stays inside the window.
    private def moves_height_for(moves_h : Int32) : Int32
      {moves_h - (@branch ? WHAT_IF_MOVES_RESERVE : 0), 110}.max
    end

    private def moves_offset_for(ply : Int32) : Float64
      pitch = @game.clocks.present? ? TIMED_MOVE_ROW_HEIGHT : MOVE_ROW_HEIGHT
      limit = @branch ? @branch_at : @game.size
      row_index = Scoresheet.row_index_for_ply(Scoresheet.rows(@game, limit), ply)
      top = (row_index * pitch).to_f32
      {top - MOVE_IN_VIEW, top + pitch - moves_height_for(@layout.moves_h), 0.0}.max.to_f64
    end

    def frame(screen : Cui::Frame) : Symbol
      @board_state_cache = nil
      Fonts.install_once(screen)
      viewport = screen.viewport_size
      @layout = Layout.of(viewport.x.to_i, viewport.y.to_i)
      poll_analysis(screen)
      poll_coach(screen)
      poll_branch(screen)
      unless @ready
        draw_blocked(screen)
        return :stay
      end
      # A what-if line shows its own moves; the coach's links are the
      # game's.
      @panel.moves = @game.moves
      @panel.current_ply = @game.ply

      clicked : Square? = nil
      back = false

      # The list follows the game: whenever the move on the board changes,
      # the list is scrolled so that move is in view.
      if @shown_ply != @game.ply
        glide(@game, @shown_ply, @game.ply)
        @scroll_retry = @shown_ply < 0 ? SCROLL_TRIES : 1
        @shown_ply = @game.ply
      end
      if (left = @scroll_retry) > 0
        @scroll_retry = left - 1
        screen.scroll_to("moves", moves_offset_for(@game.ply))
      end

      # The what-if line follows its own ply the same way: its move
      # glides in, and the engine is asked about the position reached.
      if branch = @branch
        if @shown_branch_ply != branch.ply
          glide(branch, @shown_branch_ply, branch.ply)
          @shown_branch_ply = branch.ply
          start_branch_eval
          # The scoresheet follows the line: past the game's drawn rows and
          # the 36pt marker, the line's rows are MOVE_ROW_HEIGHT each.
          pitch = @game.clocks.present? ? TIMED_MOVE_ROW_HEIGHT : MOVE_ROW_HEIGHT
          above = Scoresheet.rows(@game, @branch_at).size * pitch + 36
          branch_row = Scoresheet.row_index_for_ply(Scoresheet.rows(branch), branch.ply)
          offset = {above + branch_row * MOVE_ROW_HEIGHT - MOVE_IN_VIEW, 0.0}.max
          screen.scroll_to("moves", offset)
        end
      else
        @shown_branch_ply = -1
      end
      @eval_bar.show(active_score(board_state))

      screen.column(pad: 0, gap: 0) do
        back = draw_header(screen)
        screen.separator
        if @layout.narrow
          screen.column(pad: 20, gap: 16) do
            if @layout.stacked
              # Too narrow for the game beside the board: the board
              # centers over the full-width game card.
              screen.row(gap: 0, align: 1) do
                screen.spacer
                draw_board_card(screen) { clicked = draw_board(screen) }
                screen.spacer
              end
              draw_game_column(screen)
            else
              screen.row(gap: 16, align: 1) do
                draw_board_card(screen) { clicked = draw_board(screen) }
                draw_game_column(screen)
              end
            end
            draw_chat(screen)
          end
        else
          screen.row(pad: 20, gap: 16, align: 1) do
            draw_board_card(screen) { clicked = draw_board(screen) }
            draw_game_column(screen)
            draw_chat(screen)
          end
        end
      end

      react_to_input(screen, clicked)
      @panel.draw_copy_dialog(screen)

      back ? :back : :stay
    end

    # What a click on the board or an arrow key does to the game.
    # Whether the screen's keys are the user's: the chat box takes them
    # while it has the keyboard.
    private def keys_active? : Bool
      !@panel.input_focused?
    end

    private def react_to_input(screen : Cui::Frame, clicked : Square?) : Nil
      if clicked
        click(clicked)
      elsif keys_active?
        react_to_keys(screen)
      end
    end

    # The keys of the review: stepping through the game and walking
    # between the key moments. They stand down while the chat box has
    # the keyboard.
    private def react_to_keys(screen : Cui::Frame) : Nil
      if screen.key_pressed?(LibCui::Key::Left)
        step_back
      elsif screen.key_pressed?(LibCui::Key::Right)
        step_forward
      elsif screen.key_pressed?(LibCui::Key::N)
        jump_moment(1)
      elsif screen.key_pressed?(LibCui::Key::P)
        jump_moment(-1)
      elsif screen.key_pressed?(LibCui::Key::Home)
        to_the_game(:start)
      elsif screen.key_pressed?(LibCui::Key::KeyEnd)
        to_the_game(:end)
      end
    end

    # One move back. On a what-if line it steps the line, and stepping
    # off its start hands control back to the game.
    private def step_back : Nil
      if branch = @branch
        if branch.ply.zero?
          end_what_if
        else
          branch.back
        end
      else
        @game.back
      end
    end

    # One move forward; on a what-if line, along the line.
    private def step_forward : Nil
      if branch = @branch
        branch.forward
      else
        @game.forward
      end
    end

    # To an end of the active line: the what-if line's ends while a line
    # is open, the game's ends otherwise.
    private def to_the_game(where : Symbol) : Nil
      if branch = @branch
        branch.goto(where == :start ? 0 : branch.size)
      else
        where == :start ? @game.to_start : @game.to_end
      end
    end

    # The review behind a spinner until the engine and the coach have
    # both read the game: nothing else is drawn, so nothing else reacts.
    private def draw_blocked(screen : Cui::Frame) : Nil
      draw_header(screen)
      screen.separator
      viewport = screen.viewport_size
      screen.column(pad: 20, height: viewport.y.to_i - 56) do
        screen.spacer
        screen.row(gap: 14, align: 1) do
          @panel.face.draw(screen)
          screen.spinner(18)
          screen.text(ready_stage, nowrap: true,
            color: screen.token_color(LibCui::Token::TextSecondary))
        end
        screen.spacer
      end
    end

    # Which of the two readers is still working.
    private def ready_stage : String
      analyst = @analyst
      if analyst && analyst.running?
        return Lang.t("Judging the moves with %{engine} — %{done} of %{total}…", engine: engine_name, done: analyst.verdicts.size, total: analyst.total + 1)
      end

      Lang.t("The coach is reading the game…")
    end

    # The board in its frame, with the evaluation bar beside it and the
    # captured material under it.
    private def draw_board_card(screen : Cui::Frame, &) : Nil
      update_captured
      screen.card(pad: 12) do
        screen.column(gap: 6) do
          screen.row(gap: 10) do
            @eval_bar.draw(screen, @layout.board)
            yield
          end

          # Who has taken what: the pieces are the opponent's own, so no
          # label is needed; the leader shows the difference.
          screen.row(gap: 8) do
            if @captured_w.kinds.present?
              @captured_w.draw(screen, captured_size(@captured_w.kinds, @material_lead.positive?))
              screen.text("+#{@material_lead}", nowrap: true, font: LibCui::Font::Mono,
                color: screen.token_color(LibCui::Token::TextSecondary)) if @material_lead.positive?
            end
            screen.spacer
            if @captured_b.kinds.present?
              screen.text("+#{-@material_lead}", nowrap: true, font: LibCui::Font::Mono,
                color: screen.token_color(LibCui::Token::TextSecondary)) if @material_lead.negative?
              @captured_b.draw(screen, captured_size(@captured_b.kinds, @material_lead.negative?))
            end
          end
        end
      end
    end

    # How big a side's captured pieces may be so the whole row — count
    # pieces and the material-lead text — stays inside half the board
    # card. A massacre draws smaller pieces instead of running off.
    private def captured_size(kinds : Array(Kind), lead : Bool) : Int32
      CapturedRow.size_for(kinds.size, @layout.board + 12, lead)
    end

    # What has been captured by now, from the moves played so far.
    private def update_captured : Nil
      state = board_state
      @captured_w.kinds = state.captured_by_white
      @captured_b.kinds = state.captured_by_black
      @material_lead = state.material_lead
    end

    # The game: its players, where it stands, and its moves. In the
    # strip layout the column keeps its chrome spare: no engine line
    # (the header badge says it), no outcome line.
    private def draw_game_column(screen : Cui::Frame) : Nil
      screen.fixed_box(LibCui::Dir::Column, @layout.game_w, gap: 8) do
        screen.heading("#{@game.white_with_elo} – #{@game.black_with_elo}", 3)
        draw_facts(screen)
        draw_engine_line(screen) unless @layout.narrow
        # Controls sit right above the scoresheet: what-if notes and
        # candidate lines above them can then never push them off screen.
        draw_navigation(screen)
        screen.card(pad_x: 10, pad_y: 8) do
          draw_moves(screen)
        end
        draw_graph(screen) unless @layout.narrow
        draw_moments(screen)
        if text = @game.outcome
          screen.text(Lang.outcome(text), color: screen.token_color(LibCui::Token::TextSecondary)) unless @layout.narrow
        end
      end
    end

    # The moves that decided the game, as chips: a click jumps to the
    # move, and the list follows it there.
    private def draw_moments(screen : Cui::Frame) : Nil
      return if @moments.empty? || @layout.narrow

      screen.text(Lang.t("Key moments"), size: 12, nowrap: true,
        color: screen.token_color(LibCui::Token::TextMuted))
      # Only as many chips as the column has room for.
      room = (@layout.game_w - 24) // 64
      moments = @moments.first({room, 1}.max)
      screen.row(gap: 6) do
        moments.each do |moment|
          if screen.button("#{moment.mark} #{moment.san}")
            open_moment(moment.ply)
          end
        end
      end
    end

    # A Key Moments chip is a main-game position: close any what-if line
    # first, like N/P jumps, graph bars and main scoresheet cells do.
    private def open_moment(ply : Int32) : Nil
      end_what_if
      @game.goto(ply)
    end

    # The next or previous moment in the game, for the N and P keys.
    # The next or previous moment in the game, for the N and P keys.
    # Nothing to go to is nothing: the buttons are dimmed in that case
    # and the keys do the same as the buttons.
    private def jump_moment(steps : Int32) : Nil
      return unless target = moment_ahead(steps)

      open_moment(target)
    end

    # The moment in that direction from the move on the board, if there
    # is one.
    private def moment_ahead(steps : Int32) : Int32?
      KeyMoments.next(@moments.map(&.ply), @game.ply, steps)
    end

    # Whether there is a move to step back to. On a what-if line at its
    # first move, stepping back leaves the line, so there is one.
    private def can_step_back? : Bool
      return true if @branch

      !@game.ply.zero?
    end

    # Whether there is a move to step forward to.
    private def can_step_forward? : Bool
      if branch = @branch
        branch.ply < branch.size
      else
        @game.ply < @game.size
      end
    end

    # The evaluation as a picture: a bar per move, a dot on the moves
    # that turned the game, and a click lands on its move.
    private def draw_graph(screen : Cui::Frame) : Nil
      return if @verdicts.empty?

      @graph.show(@verdicts, EvalGraph.turning_points(@judgements))
      @graph.current = @game.ply
      screen.text(Lang.t("Evaluation"),
        size: 12, nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
      screen.card(pad: 8) do
        width = @layout.game_w - 20
        # The bars are the theme's own foreground colour: a token
        # color's bytes are a marker, not a color to copy.
        if ply = @graph.draw(screen, width, screen.token_rgb(LibCui::Token::Foreground),
             screen.token_rgb(LibCui::Token::Border), screen.token_rgb(LibCui::Token::Accent))
          # Off any what-if line: the picture is the game's own.
          end_what_if
          @game.goto(ply)
        end
      end
    end

    # Takes in whatever the engine has found, a position at a time, and
    # judges the moves whose positions are rated. While it is still
    # working, the window keeps asking for frames to ask again.
    private def fail_analysis(message : String?) : Nil
      @analyst = nil
      @engine.try &.close
      @engine = nil
      @engine_note = message
    end

    private def poll_analysis(screen : Cui::Frame) : Nil
      analyst = @analyst
      return unless analyst

      begin
        analyst.poll
      rescue ex : Engine::Error
        fail_analysis(ex.message)
        return
      end
      if err = analyst.error
        fail_analysis(err)
        return
      end
      screen.request_frames if analyst.running?
      open_the_conversation if analyst.finished?

      # Judged from the first move to the last: the run joins the cache
      # for every review after this one.
      if analyst.finished? && !@verdicts_saved && !analyst.verdicts.empty?
        @verdicts_saved = true
        if key = @verdicts_key
          VerdictsCache.save(key, analyst.verdicts)
        end
      end

      return if @judged == analyst.verdicts.size

      @judged = analyst.verdicts.size
      @verdicts = analyst.verdicts
      @judgements = Review.of(@game, analyst.verdicts)
      @moments = compute_moments
    end

    # The comments batch joins the cache once the summary is in too, and
    # only when it covers every move of the game: a partial or collided
    # batch would otherwise shadow the game's real comments forever.
    private def take_into_cache(comments : Hash(Int32, String)) : Nil
      return if @coach.try(&.answered_by_fallback?)
      return unless @game.moves.present? && Coach.full_coverage?(comments, @game.moves)

      key = @cache_key || return
      summary = @summary_text || return

      AnalysisCache.save(key, summary, comments)
      @cache_key = nil
    end

    # Takes in whatever answers the coach has finished; asks for a redraw
    # when one arrives, so it shows without another event.
    private def poll_coach(screen : Cui::Frame) : Nil
      coach = @coach
      return unless coach

      # Keep drawing while an answer is on its way: nothing else may
      # animate, and without frames the answer would never be taken in.
      screen.request_frames if coach.thinking?

      while message = coach.poll
        @panel.follow!
        @summary_text ||= message.content if message.role == "assistant"
        screen.request_frames
      end

      # The review opens once the engine has judged and the coach's
      # opening words have arrived (or errored). The per-move comments
      # keep loading in the background and fill the balloons as they
      # land — holding the game hostage to a slow batch cost minutes of
      # spinner per retry.
      unless @ready
        if (@analyst.nil? || @analyst.try(&.finished?)) && !coach.messages.empty?
          @ready = true
          screen.request_frames
        end
      end

      if comments = coach.poll_comments
        @coach_comments = comments
        take_into_cache(comments)
        screen.request_frames
      end
    end

    # The coach opens the conversation itself, once the game has been
    # judged: a summary is more useful to answer than to wait for.
    private def open_the_conversation : Nil
      return if @coach_seeded

      coach = @coach
      return unless coach
      return if coach.thinking?
      return unless coach.messages.empty?

      @coach_seeded = true
      key = AnalysisCache.key(coach.config.model, coach.config.base_url || "",
        @game, @depth, Lang.code, @user)
      @cache_key = key
      if cached = AnalysisCache.load(key)
        # A review of this game, model and depth happened before: the
        # answers come back instantly and nothing touches the endpoint.
        coach.replay(cached.summary)
        @coach_comments = cached.comments
        return
      end

      summary = CoachContext.summary(@game, @judgements, @user.empty? ? nil : @user)
      coach.seed(SUMMARY_QUESTION, summary)
      # The comments get the fullest picture: per-ply facts and, for the
      # moves worth regretting, the line the engine wanted instead.
      verdicts = @verdicts
      coach.request_comments(CoachContext.comments(@game, @judgements, verdicts,
        @user.empty? ? nil : @user), @game.moves, game: @game)
    end

    # The single position snapshot for this frame, shared by every view.
    private def board_state : BoardState
      @board_state_cache ||= BoardState.of(@game, @branch, @branch_at)
    end

    # A what-if evaluation, only when it belongs to `state`'s position.
    private def branch_eval_at(state : BoardState) : Evaluation?
      evaluation = @branch_eval
      return unless evaluation && state.in_branch?
      evaluation if @branch_eval_key == state.position_key
    end

    # Score for the position on the board: a matching what-if evaluation,
    # else the game verdict at the matching main-line position. Never a
    # score from a different branch ply or from the main game's cursor.
    private def active_score(state : BoardState) : Score?
      if evaluation = branch_eval_at(state)
        return evaluation.score
      end
      if !state.in_branch?
        @verdicts[state.ply]?.try(&.score)
      elsif state.ply.zero? && @game.ply == state.game_ply
        # Still on the fork's starting position: game verdict matches FEN.
        @verdicts[state.game_ply]?.try(&.score)
      end
    end

    # Begins — or continues — a what-if line with a move the player made
    # on the board. The real game is never touched; the line is a game
    # of its own, cloned from the position where the wandering started.
    private def begin_what_if(move : Move) : Nil
      unless branch = @branch
        @branch_at = @game.ply
        branch = Game.new(start_fen: @game.position.fen)
        @branch = branch
      end
      # The engine is asked by the frame's follow block, when the line's
      # ply changes — asking here too would restart the search twice.
      branch.play(move)
    end

    # Back to the script: the what-if line is dropped whole.
    private def end_what_if : Nil
      @branch_engine.try(&.close)
      @branch_engine = nil
      @branch = nil
      @branch_eval = nil
      @branch_note = nil
      @branch_eval_key = nil
      @branch_eval_requested_key = nil
      @selected = nil
    end

    # Asks the what-if line's own engine about the position reached.
    # A second stockfish: the game's analyst is busy walking the game.
    private def start_branch_eval : Nil
      @branch_eval = nil
      @branch_eval_key = nil
      @branch_eval_requested_key = nil
      @branch_note = nil
      branch = @branch || return
      if @depth.zero?
        @branch_engine.try(&.close)
        @branch_engine = nil
        return
      end

      engine = @branch_engine
      unless engine
        begin
          engine = EngineBase.build(@engine_preference)
        rescue ex : Engine::Error
          @branch_note = ex.message
          return
        end
        @branch_engine = engine
      end
      @branch_eval_requested_key = BoardState.position_key(branch.position.fen)
      begin
        engine.evaluate(branch.position.fen, effective_depth(@depth))
      rescue ex : Engine::Error
        fail_branch_engine(ex.message)
      end
    end

    # A failed branch engine closes itself so the next move builds a new
    # one; the what-if stays open with a note in its strip, and the main
    # engine and its depth menu are left alone.
    private def fail_branch_engine(message : String?) : Nil
      @branch_engine.try(&.close)
      @branch_engine = nil
      @branch_eval = nil
      @branch_eval_key = nil
      @branch_eval_requested_key = nil
      @branch_note = message
    end

    # Takes in the what-if evaluation when it has arrived. Frames keep
    # being asked for while the engine thinks: in an idle window its
    # answer would otherwise wait for the player's next click.
    private def poll_branch(screen : Cui::Frame) : Nil
      return unless @branch
      return if @branch_eval
      return unless engine = @branch_engine

      begin
        if evaluation = engine.poll
          @branch_eval = evaluation
          @branch_eval_key = @branch_eval_requested_key
          screen.request_frames
        else
          screen.request_frames
        end
      rescue ex : Engine::Error
        fail_branch_engine(ex.message)
      end
    end

    # The move the game just landed on is shown as its piece gliding in
    # from where it came — stepping or jumping alike. Without it, a
    # capture from a far corner (a queen that sat on h8 all game, say)
    # reads as a stray highlight on an empty square.
    private def glide(on : Game, from_ply : Int32, to_ply : Int32) : Nil
      @flight = nil
      return unless to_ply != from_ply && from_ply >= 0

      move = on.move_at(to_ply > from_ply ? to_ply : from_ply)
      return unless move

      backwards = to_ply < from_ply
      piece = on.position.piece_on(backwards ? move.from : move.to)
      return unless piece

      captured_kind = move.captured
      captured = captured_kind ? Piece.new(piece.side.opposite, captured_kind) : nil
      @flight = Flight.new(move, piece, backwards ? nil : captured, backwards, Time.instant)
    end

    # The board shows the coached player's side at the bottom — the
    # way they experienced the game — and only falls back to the
    # White-at-bottom standard when neither player is the user (an
    # imported or demo game).
    private def my_side : Symbol?
      return if @user.empty?
      return :white if @game.white.downcase == @user.downcase
      return :black if @game.black.downcase == @user.downcase

      nil
    end

    private def draw_board(screen : Cui::Frame) : Square?
      state = board_state
      position = state.position
      board = Board.new(position.fen)
      board.piece_set = @pieces
      board.flipped = my_side == :black
      board.flight = @flight
      board.last_move = state.last_move.try { |move| {move.from, move.to} }
      board.arrow_cache = @arrow_cache
      if from = @selected
        board.selected = from
        board.marks = position.legal_moves.select { |move| move.from == from }.map(&.to)
      elsif state.in_branch?
        # On a what-if line, the arrow points at the engine's best from
        # this exact position only — never another branch ply's line.
        if evaluation = branch_eval_at(state)
          if line = evaluation.lines.first?
            if best = position.from_uci(line.move)
              board.hint = {best.from, best.to}
            end
          end
        end
      elsif best_here = review_hint_move(state)
        # The engine's best move for the position on the board right now —
        # never an alternative evaluated before the last move was played.
        board.hint = {best_here.from, best_here.to}
      end
      board.threat_arrows = review_threat_arrows(state)
      area = board.draw(screen, @layout.board)
      area
    end

    private def review_hint_move(state : BoardState) : Move?
      @verdicts[state.ply]?.try(&.best)
    end

    private def review_threat_arrows(state : BoardState) : Array(Tuple(Square, Square))
      before_fen = state.previous_fen || return [] of Tuple(Square, Square)
      move = state.last_move || return [] of Tuple(Square, Square)
      if cached = @threat_cache[state.fen]?
        return cached
      end

      made = Threats.created(Position.new(before_fen), move)
      @threat_cache.clear if @threat_cache.size >= 128
      @threat_cache[state.fen] = made
      made
    end

    # A click on the board: on a piece of the side to move, it selects it
    # and marks where it can go; with a piece selected, on the square of
    # one of its moves, it plays it, but only at the end of the game: a
    # game being reviewed is stepped through, not changed.
    private def click(square : Square) : Nil
      position = board_state.position
      if from = @selected
        if move = position.move(from, square)
          begin_what_if(move)
          @selected = nil
          return
        end
      end

      piece = position.piece_on(square)
      @selected = piece && piece.side == position.side_to_move ? square : nil
    end

    # The bar across the top: the way back, the app's name and mark, and
    # the engine. True when the player asked to go back to the list.
    private def draw_header(screen : Cui::Frame) : Bool
      back = false
      screen.row(pad_left: 24, pad_right: 24, pad_top: 12, pad_bottom: 12, gap: 12) do
        back = screen.icon_button(Cui::CUI_ICON_CHEVRON_LEFT, "Back to the games") if @backable
        @mark.draw(screen)
        Fonts.title(screen, "Chessclub")
        screen.spacer
        screen.spinner(16) if @analyst.try(&.running?)
        draw_engine_badge(screen)
        screen.badge("v#{VERSION}", tone: LibCui::Tone::Neutral)
      end
      back
    end

    # The engine control: pick a depth and the analysis starts over.
    private def draw_engine_badge(screen : Cui::Frame) : Nil
      if @engine_note
        screen.badge("no engine", tone: LibCui::Tone::Warning)
        return
      end

      screen.menu(@depth.zero? ? Lang.t("engine off") : Lang.t("%{engine} · depth %{n}", engine: engine_name, n: effective_depth(@depth))) do
        DEPTHS.each do |depth|
          name = "depth #{depth}"
          set_depth(depth) if screen.menu_item(name, checked: depth == @depth)
        end
      end
    end

    # Switches the engine to a new depth: the old analysis is dropped and
    # the game is judged again from the first position.
    private def set_depth(depth : Int32) : Nil
      return if depth == @depth

      @depth = depth
      @analyst = nil
      @engine.try(&.close)
      @engine = nil
      @engine_note = nil
      @branch_note = nil
      @judgements = {} of Int32 => Judgement
      @judged = 0
      start_analysis(depth) unless depth.zero?
      start_branch_eval if @branch
    end

    # The game, as numbers: the result, where it stands, who is better.
    private def draw_facts(screen : Cui::Frame) : Nil
      state = board_state
      score = active_score(state)
      tone = if score.nil? || score.centipawns == 0
               LibCui::Tone::Neutral
             else
               score.centipawns > 0 ? LibCui::Tone::Teal : LibCui::Tone::Rose
             end
      screen.row(gap: 8) do
        screen.badge(@game.result.empty? ? Lang.t("playing") : @game.result, solid: true)
        screen.badge(Lang.t("move %{n} of %{m}", n: state.move_number, m: state.move_total))
        screen.badge(score.try(&.to_s) || "…", tone: tone)
        if label = @game.time_control_label(@time_class_hint)
          screen.badge(label)
        end
      end

      # Chess.com-style accuracy for both sides, once every move of the
      # game is judged; hidden while the analysis runs, the way chess.com
      # only shows it for a finished review.
      draw_accuracy(screen)

      draw_what_if(screen)

      # The opening gets a line of its own: its names run long, and the
      # facts row truncates them. The explorer's answer, when the
      # headers were silent, arrives here on some later frame.
      if found = @openings.poll
        @opening_label = found
      end
      if label = @game.opening_label || @opening_label
        screen.text(label, size: 12, nowrap: true,
          color: screen.token_color(LibCui::Token::TextSecondary))
      end
    end

    # The two accuracy badges — chess.com shows one percentage per
    # player for a finished review — below the facts row.
    private def draw_accuracy(screen : Cui::Frame) : Nil
      totals = Accuracy.game(@judgements, @game.size, @game.white_moves_first?) || return

      screen.row(gap: 8) do
        if white = totals.white
          screen.badge(Lang.t("White %{a}%", a: "%.1f" % white))
        end
        if black = totals.black
          screen.badge(Lang.t("Black %{a}%", a: "%.1f" % black))
        end
      end
    end

    # What the coach is told about the what-if line, when one is open:
    # what was tried, what the game played instead, and what the engine
    # makes of the position reached — with its top moves, so the coach
    # can only suggest moves that exist.
    private def what_if_text : String?
      return unless branch = @branch

      # The viewer physically clicked moves for BOTH sides on a what-if
      # line: label by colour, never call a White try "your opponent".
      tried = (0...branch.size).map do |index|
        san = branch.moves[index]
        side = Review.mover_of(index + 1, branch.white_moves_first?)
        "#{san} (#{side.white? ? "White" : "Black"})"
      end

      String.build do |io|
        io << "\nThe player is exploring a what-if: from move #{@branch_at} (the game played #{where_it_left(@game)}), these moves were tried on the what-if line, each with its mover: #{tried.join(", ")}."
        if evaluation = branch_eval_at(board_state)
          io << " The engine rates the what-if position #{evaluation.score} (from White's point of view)"
          if line = evaluation.lines.first?
            if best = branch.position.from_uci(line.move)
              io << ", its best move there is #{San.of(branch.position, best)}"
            end
          end
          io << "."
          io << CoachContext.moves_line(branch.position, evaluation.lines)
        end
      end
    end

    # The what-if line, when one is open: what the player tried, what
    # the engine thinks of it, and the way back to the game.
    private def draw_what_if(screen : Cui::Frame) : Nil
      branch = @branch || return

      shown = branch.moves.first(branch.ply)
      more = shown.size < branch.moves.size ? " …" : ""
      screen.row(gap: 8, align: 1) do
        screen.badge(Lang.t("what if"), tone: LibCui::Tone::Warning)
        screen.text("#{shown.join(" ")}#{more} — #{Lang.t("from move %{n}", n: fork_fullmove_number)}",
          size: 12, nowrap: true, color: screen.token_color(LibCui::Token::TextSecondary))
        screen.spacer
        end_what_if if screen.button(Lang.t("back to the game"))
      end

      if note = @branch_note
        screen.text("#{Lang.t("what if")}: #{note}", size: 12,
          color: screen.token_color(LibCui::Token::Warning))
      end

      if evaluation = branch_eval_at(board_state)
        score = evaluation.score
        against = @judgements[@branch_at]?.try(&.after)
        note = String.build do |io|
          io << Lang.t("The engine says %{score}", score: score.to_s)
          if against
            io << Lang.t(" — the game's move was %{move}", move: against.to_s)
          end
          if line = evaluation.lines.first?
            if best = branch.position.from_uci(line.move)
              io << Lang.t(", its best now is %{move}", move: San.of(branch.position, best))
            end
          end
          io << "."
        end
        screen.text(note, size: 12, nowrap: true,
          color: screen.token_color(LibCui::Token::TextSecondary))

        # The best-line table: every candidate with the play the engine
        # expects after it.
        candidates = evaluation.lines
        candidates.each do |line|
          if move = branch.position.from_uci(line.move)
            plays = CoachContext.continuation_of(branch.position, line)
            row = "#{San.of(branch.position, move)} (#{line.score})"
            row += ": #{plays}" unless plays.empty?
            screen.text(row, size: 12, nowrap: true, font: LibCui::Font::Mono,
              color: screen.token_color(LibCui::Token::TextMuted))
          end
        end
      else
        screen.text(Lang.t("the engine is thinking…"), size: 12, nowrap: true,
          color: screen.token_color(LibCui::Token::TextMuted)) if @depth.positive?
      end
    end

    # What the engine is doing, in a line.
    private def draw_engine_line(screen : Cui::Frame) : Nil
      analyst = @analyst
      if analyst && analyst.running?
        screen.row(gap: 8) do
          screen.spinner(14)
          screen.text(Lang.t("judging move %{n} of %{m}",
            n: analyst.verdicts.size + 1, m: analyst.total + 1),
            nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
        end
      elsif note = @engine_note
        screen.alert(Lang.t("The engine is off"), note, tone: LibCui::Tone::Warning)
      end
    end

    private def draw_moves(screen : Cui::Frame) : Nil
      screen.scroll(id: "moves", height: moves_height_for(@layout.moves_h)) do
        # The labels: which column is whose, and the move numbers.
        screen.row(gap: 8) do
          screen.fixed_box(LibCui::Dir::Row, 36, gap: 0) do
            screen.text("#", nowrap: true, size: 12,
              color: screen.token_color(LibCui::Token::TextMuted))
          end
          {Lang.t("White"), Lang.t("Black")}.each do |side|
            screen.fixed_box(LibCui::Dir::Row, @layout.cell_w, gap: 0) do
              screen.text(side, nowrap: true, size: 12,
                color: screen.token_color(LibCui::Token::TextMuted))
            end
          end
        end

        # A timed game carries the clock left after each move under it,
        # with a bar that drains as the clock does: a taller row. Tall
        # enough for button, clock and bar, or they run into the next
        # row's move.
        row_height = @game.clocks.present? ? TIMED_MOVE_ROW_HEIGHT : MOVE_ROW_HEIGHT
        # On a what-if line the sheet shows the current line: the game
        # up to where it diverged, a marker, then the line's own moves.
        limit_ply = @branch ? @branch_at : @game.size
        rows = Scoresheet.rows(@game, limit_ply)
        rows.each_with_index do |row, index|
          # Every row the same height, whatever it carries — a badge chip
          # is taller than a line of text — and every other one tinted.
          screen.row(gap: 8, height: row_height,
            background_color: index.even? ? screen.token_color(LibCui::Token::SurfaceMuted) : nil) do
            screen.fixed_box(LibCui::Dir::Row, 36, gap: 0) do
              screen.text(row.label, nowrap: true, font: LibCui::Font::Mono)
            end
            draw_move_cell(screen, row.white_ply)
            draw_move_cell(screen, row.black_ply)
          end
        end

        if branch = @branch
          draw_line_rows(screen, branch)
        end
      end
    end

    # The what-if line's own rows: a divergence marker — where the line
    # left the script, and what the game played there instead, clicking
    # it goes back — then the moves tried on the line, numbered the way
    # the game would have numbered them, each clicked to step there.

    # What the game had played where the line left it: nothing at the
    # start position, the move otherwise. (English: the coach is told
    # this too.)
    # Full move number at the fork (from the game's FEN fullmove counter
    # and starting side, not raw half-move ply).
    private def fork_fullmove_number : Int32
      Scoresheet.fullmove_number(@game.white_moves_first?, @game.start_fen, @branch_at)
    end

    private def where_it_left(game : Game) : String
      return "from the start position" if @branch_at.zero?

      "from move #{fork_fullmove_number} — instead of #{@game.moves[@branch_at - 1]}"
    end

    # The same, as the interface says it.
    private def where_it_left_text : String
      return Lang.t("from the start position") if @branch_at.zero?

      Lang.t("from move %{n} — instead of %{move}", n: fork_fullmove_number,
        move: @game.moves[@branch_at - 1])
    end

    private def draw_line_rows(screen : Cui::Frame, branch : Game) : Nil
      screen.row(gap: 8, height: 36, align: 1,
        background_color: screen.token_color(LibCui::Token::SurfaceMuted)) do
        screen.fixed_box(LibCui::Dir::Row, 56, gap: 0) do
          screen.badge(Lang.t("what if"), tone: LibCui::Tone::Warning)
        end
        screen.text(where_it_left_text,
          size: 12, nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
        screen.spacer
        end_what_if if screen.button(Lang.t("back"))
      end

      rows = Scoresheet.rows(branch)
      rows.each_with_index do |row, index|
        screen.row(gap: 8, height: MOVE_ROW_HEIGHT,
          background_color: index.even? ? screen.token_color(LibCui::Token::SurfaceMuted) : nil) do
          screen.fixed_box(LibCui::Dir::Row, 36, gap: 0) do
            screen.text(row.label, nowrap: true, font: LibCui::Font::Mono)
          end
          draw_branch_cell(screen, branch, row.white_ply)
          draw_branch_cell(screen, branch, row.black_ply)
        end
      end
    end

    # One branch move cell indexed by branch ply (1..branch.size), in its
    # mover's column (White left, Black right); empty cells hold width.
    private def draw_branch_cell(screen : Cui::Frame, branch : Game, branch_ply : Int32?) : Nil
      screen.fixed_box(LibCui::Dir::Row, @layout.cell_w, gap: 6) do
        next unless p = branch_ply
        next unless san = branch.moves[p - 1]?

        screen.fixed_box(LibCui::Dir::Column, @layout.san_w, gap: 2) do
          screen.row do
            current = p == branch.ply
            variant = current ? LibCui::ButtonVariant::Primary : LibCui::ButtonVariant::Ghost
            if screen.button("#{san}###bmove-#{p}", variant: variant)
              branch.goto(p)
            end
          end
        end
      end
    end

    # One scoresheet cell: the move button, its clock and its mark — or an
    # empty cell of the same width (a Black-first FEN's leading n... row).
    private def draw_move_cell(screen : Cui::Frame, ply : Int32?) : Nil
      screen.fixed_box(LibCui::Dir::Row, @layout.cell_w, gap: 6) do
        next unless p = ply

        # Every move sits in a cell of the same width, so the second
        # column lines up however long the moves of the first are, and
        # before the engine has marked anything. Inside the cell, the
        # move, its mark and its evaluation each keep a slot of their
        # own, so all four numbers of a row sit in columns.
        screen.fixed_box(LibCui::Dir::Column, @layout.san_w, gap: 2) do
          screen.row do
            variant = p == @game.ply ? LibCui::ButtonVariant::Primary : LibCui::ButtonVariant::Ghost
            # CUI knows a button by its text, so the move's number is put
            # after "###": shown is what precedes it, and two moves written
            # alike (Nf6 twice in a game) stay two buttons.
            if screen.button("#{@game.moves[p - 1]}###move-#{p}", variant: variant)
              end_what_if
              @game.goto(p)
            end
          end
          if clock = @game.clock_at(p)
            screen.text(clock_text(clock), nowrap: true, size: 11,
              font: LibCui::Font::Mono,
              color: screen.token_color(LibCui::Token::TextMuted))
            fraction = (clock / initial_time).clamp(0.0, 1.0)
            bar_w = (@layout.san_w.to_f32 * fraction).clamp(4.0, @layout.san_w.to_f32)
            screen.fixed_box(LibCui::Dir::Row, bar_w, gap: 0, height: 5,
              background_color: time_color(fraction), radius: 2.0_f32) do
            end
          end
        end
        draw_mark(screen, p)
      end
    end

    # How the engine judged a move: its evaluation, then its mark, each in
    # a slot of a fixed width. The mark's slot is there even when the mark
    # is not, so the numbers of every row and column line up.
    private def draw_mark(screen : Cui::Frame, ply : Int32) : Nil
      judgement = @judgements[ply]?

      evaluation = if judgement
                     judgement.after.to_s
                   elsif @analyst && verdict_for(ply)
                     verdict_for(ply).try &.score.to_s
                   end
      mark_w = @layout.cell_w >= 130 ? 30 : 26
      width = (@layout.cell_w - @layout.san_w - mark_w - 12).clamp(24, 64)
      screen.fixed_box(LibCui::Dir::Row, width, gap: 0) do
        if evaluation
          screen.text(evaluation, nowrap: true, font: LibCui::Font::Mono,
            color: screen.token_color(LibCui::Token::TextMuted))
        end
      end

      mark_w = @layout.cell_w >= 130 ? 30 : 26
      screen.fixed_box(LibCui::Dir::Row, mark_w, gap: 0) do
        if judgement
          screen.badge(judgement.label.mark, tone: tone_of(judgement.label), small: true)
        end
      end
    end

    private def verdict_for(ply : Int32) : Verdict?
      @verdicts[ply]?
    end

    private def tone_of(label : Label) : LibCui::Tone
      case label
      when .brilliant?  then LibCui::Tone::Teal
      when .great?      then LibCui::Tone::Success
      when .best?       then LibCui::Tone::Success
      when .excellent?  then LibCui::Tone::Info
      when .miss?       then LibCui::Tone::Rose
      when .inaccuracy? then LibCui::Tone::Warning
      when .mistake?    then LibCui::Tone::Rose
      when .blunder?    then LibCui::Tone::Danger
      else                   LibCui::Tone::Neutral
      end
    end

    private def draw_navigation(screen : Cui::Frame) : Nil
      state = board_state
      screen.row(gap: 4) do
        # Every button says whether it has anywhere to go: dimmed when
        # it has not, so the row tells you where you are.
        if screen.icon_button(Cui::CUI_ICON_SKIP_BACK, "To the start", disabled: state.ply.zero?)
          to_the_game(:start)
        elsif screen.icon_button(Cui::CUI_ICON_CHEVRON_LEFT, "Back a move", disabled: !can_step_back?)
          step_back
        elsif screen.icon_button(Cui::CUI_ICON_CHEVRON_RIGHT, "Forward a move", disabled: !can_step_forward?)
          step_forward
        elsif screen.icon_button(Cui::CUI_ICON_SKIP_FORWARD, "To the end", disabled: state.ply >= state.line_size)
          to_the_game(:end)
        end
        # The key moments, the same way the keys do it.
        if screen.button("P", disabled: moment_ahead(-1).nil?)
          jump_moment(-1)
        end
        if screen.button("N", disabled: moment_ahead(1).nil?)
          jump_moment(1)
        end
        screen.spacer
      end
    end

    # What the engine thought of the move on the board: a coloured note
    # for a move worth regretting, a quiet line for the rest.
    # The coach's remark on the move on the board: the pre-cooked comment
    # What the coach says about the move on the board, for the word
    # balloon: its own comment when there is one, the verdict otherwise,
    # and a greeting on the starting position.
    private def balloon_text : {String, Bool}?
      if comment = @coach_comments[@game.ply]?
        return {comment, true}
      end

      judgement = @judgements[@game.ply]?
      if judgement.nil?
        return {Lang.t("Let's go through this game together — step through the moves, or ask me anything."), false} if @game.ply.zero?

        return
      end

      san = @game.moves[judgement.ply - 1]
      line = "#{san}: #{judgement.label.label_name}"
      line += " — gave up #{"%.1f" % judgement.loss} pawns; better was #{judgement.best_san}" if judgement.better?
      {line, false}
    end

    # The coach's column, on whatever the layout gives it.
    private def draw_chat(screen : Cui::Frame) : Nil
      @panel.draw(screen, @layout.chat_w, @layout.chat_h, @layout.narrow)
    end

    # Everything the coach has said, for the copy dialog; nil while it
    # has said nothing.
    private def coach_copy_text : String?
      coach = @coach || return

      Coach.copy_text(coach.messages, @coach_comments, @game.moves)
    end

    # What the next question will be about.
    # The time the game started with: the control's base, or the largest
    # clock any move was left with when the control is unknown.
    private def initial_time : Float64
      cached = @initial_time
      return cached if cached

      # "300+2", and "600" for a game with no increment.
      computed = if (control = @game.time_control) && (match = control.match(/^(\d+)(?:\+\d+)?$/))
                   match[1].to_i.to_f
                 else
                   @game.clocks.compact_map { |clock| clock }.max? || 1.0
                 end
      @initial_time = computed.clamp(1.0, 7200.0)
    end

    # A bar that starts white and reddens as the clock drains.
    private def time_color(fraction : Float64) : LibCui::Color
      gone = 1.0 - fraction
      LibCui::Color.new(
        r: (245 + (200 - 245) * gone).to_i.clamp(0, 255).to_u8,
        g: (245 + (60 - 245) * gone).to_i.clamp(0, 255).to_u8,
        b: (240 + (50 - 240) * gone).to_i.clamp(0, 255).to_u8,
        a: 255_u8,
      )
    end

    # A clock as the player reads it: m:ss, with hours when they matter.
    private def clock_text(seconds : Float64) : String
      total = seconds.to_i
      hours = total // 3600
      minutes = (total % 3600) // 60
      secs = total % 60
      if hours >= 1
        "#{hours}:#{sprintf("%02d", minutes)}:#{sprintf("%02d", secs)}"
      else
        "#{minutes}:#{sprintf("%02d", secs)}"
      end
    end

    # What the coach will see if the player asks something now.
    private def chat_note : String
      what = if (judgement = @judgements[@game.ply]?) && @game.ply > 0
               "move #{@game.ply}: #{@game.moves[@game.ply - 1]} — #{judgement.label.label_name}"
             elsif @game.ply == 0
               "the starting position"
             else
               "move #{@game.ply}: #{@game.moves[@game.ply - 1]}"
             end
      "The coach sees #{what}"
    end
  end
end

# C bindings for the CUI immediate-mode UI library.
#
# Every signature below mirrors include/cui in the vendored amalgamation
# (ext/cui/cui.h). The C library exports "named arguments" only as macros
# around the plain *_ex / *_begin / *_end functions that take a fully
# initialized options struct - which is what we bind here.
#
# Notes hard-won while validating this binding:
#   - C99 `bool` is one byte. Bound fields and return types use UInt8 and
#     are never converted to a 4-byte integer type; doing so reads unused
#     register bits and corrupts logic (an app whose button "clicked" every
#     frame was produced by exactly that mistake).
#   - Option structs must declare every field of the corresponding C
#     struct, in order; the spec suite compares sizes against the C
#     compiler's answers to keep them honest.
#
# The vendored library is compiled right here, at compile time: idempotent
# (it only rebuilds when cui.c/cui.h changed), and it makes plain
# `shards build` work from a clean checkout.
{{ `sh #{__DIR__}/../../ext/cui/build.sh` }}
{% if env("CUI_BACKEND") == "sdl2" %}
  # The Wayland-native SDL2 backend (build.sh got the same env var).
  {% sdl2_libs = `pkg-config --libs sdl2`.chomp %}
  @[Link(ldflags: "#{__DIR__}/../../ext/cui/libcui.a {{ sdl2_libs }}")]
{% elsif flag?(:windows) %}
  # The vendored CUI's own Win32 backend. The archive must come first,
  # as with the X11 line below. winpthreads covers whatever the mingw
  # C++ bits need; m is inside the mingw CRT.
  @[Link(ldflags: "#{__DIR__}/../../ext/cui/libcui.a -lgdi32 -luser32 -lwinmm -ldwmapi -lole32 -luuid -limm32 -lshcore -lcomdlg32 -lwinpthread")]
{% else %}
  # The archive must come before -lX11 in the link line: with --as-needed
  # (Ubuntu's default) a -lX11 seen before the archive is discarded as
  # unused, and the archive's own X11 references then fail to resolve.
  # The static build needs the same courtesy down the chain: libX11's
  # archive calls into xcb, and xcb into Xau and Xdmcp.
  @[Link(ldflags: "#{__DIR__}/../../ext/cui/libcui.a -lX11 -lxcb -lXau -lXdmcp")]
{% end %}
# Windows has no libdl, and m/pthread are CRT- and winpthreads-side
# there; the plain @[Link] names would make the linker hunt .lib files
# that do not exist.
{% unless flag?(:windows) %}
  @[Link("dl")]
  @[Link("m")]
  @[Link("pthread")]
{% end %}
lib LibCui
  alias Id = LibC::UInt

  struct Color
    r : UInt8
    g : UInt8
    b : UInt8
    a : UInt8
  end

  struct Size
    kind : LibC::Int
    value : LibC::Float
  end

  struct Vec2
    x : LibC::Float
    y : LibC::Float
  end

  struct Rect
    x : LibC::Float
    y : LibC::Float
    w : LibC::Float
    h : LibC::Float
  end

  struct SegmentedOpts
    sentinel : LibC::Int
    size : LibC::Int
    full_width : UInt8
    icons : LibC::Char**
  end

  # Layout container options (cui_box). Order is the header's order.
  struct Box
    sentinel : LibC::Int
    id : LibC::Char*
    dir : LibC::Int
    width : Size
    height : Size
    min_width : LibC::Float
    max_width : LibC::Float
    min_height : LibC::Float
    max_height : LibC::Float
    pad : LibC::Float
    pad_x : LibC::Float
    pad_y : LibC::Float
    pad_top : LibC::Float
    pad_right : LibC::Float
    pad_bottom : LibC::Float
    pad_left : LibC::Float
    gap : LibC::Float
    columns : LibC::Int
    min_column_width : LibC::Float
    wrap : UInt8
    align : LibC::Int
    justify : LibC::Int
    bg : Color
    border_color : Color
    border : LibC::Float
    radius : LibC::Float
    radius_tl : LibC::Float
    radius_tr : LibC::Float
    radius_br : LibC::Float
    radius_bl : LibC::Float
    elevation : LibC::Int
    scroll_x : UInt8
    scroll_y : UInt8
    clip : UInt8
    opacity : LibC::Float
    direction : LibC::Int
  end

  struct ButtonOpts
    sentinel : LibC::Int
    variant : LibC::Int
    size : LibC::Int
    icon : LibC::Char*
    icon_right : LibC::Char*
    disabled : UInt8
    loading : UInt8
    full_width : UInt8
    selected : UInt8
    tooltip : LibC::Char*
    shortcut : LibC::Char*
    width : Size
    color : Color
  end

  struct TextOpts
    sentinel : LibC::Int
    font : LibC::Int
    size : LibC::Float
    color : Color
    align : LibC::Int
    nowrap : UInt8
    tabular : UInt8
    selectable : UInt8
    width : Size
    line_height : LibC::Float
    direction : LibC::Int
  end

  struct CheckOpts
    sentinel : LibC::Int
    description : LibC::Char*
    disabled : UInt8
    indeterminate : UInt8
  end

  struct CardOpts
    sentinel : LibC::Int
    id : LibC::Char*
    width : Size
    height : Size
    min_width : LibC::Float
    max_width : LibC::Float
    pad : LibC::Float
    pad_x : LibC::Float
    pad_y : LibC::Float
    gap : LibC::Float
    dir : LibC::Int
    align : LibC::Int
    wrap : UInt8
    hoverable : UInt8
    muted : UInt8
    selected : UInt8
  end

  struct InputOpts
    sentinel : LibC::Int
    label : LibC::Char*
    placeholder : LibC::Char*
    icon : LibC::Char*
    hint : LibC::Char*
    error : LibC::Char*
    password : UInt8
    disabled : UInt8
    clearable : UInt8
    autofocus : UInt8
    read_only : UInt8
    size : LibC::Int
    width : Size
    height : LibC::Float
    prefix : LibC::Char*
    suffix : LibC::Char*
  end

  struct SliderOpts
    sentinel : LibC::Int
    step : LibC::Float
    show_value : UInt8
    format : LibC::Char*
    disabled : UInt8
    width : Size
  end

  struct BadgeOpts
    sentinel : LibC::Int
    tone : LibC::Int
    dot : UInt8
    solid : UInt8
    icon : LibC::Char*
    size : LibC::Int
  end

  struct AlertOpts
    sentinel : LibC::Int
    description : LibC::Char*
    tone : LibC::Int
    icon : LibC::Char*
    dismissible : UInt8
  end

  struct ProgressOpts
    sentinel : LibC::Int
    indeterminate : UInt8
    tone : LibC::Int
    height : LibC::Float
    label : LibC::Char*
    show_value : UInt8
    width : Size
  end

  struct TabsOpts
    sentinel : LibC::Int
    variant : LibC::Int
    icons : LibC::Char**
    full_width : UInt8
    badges : LibC::Char**
    size : LibC::Int
  end

  struct DialogOpts
    sentinel : LibC::Int
    description : LibC::Char*
    width : LibC::Float
    no_close_button : UInt8
    persistent : UInt8
  end

  struct SelectOpts
    sentinel : LibC::Int
    label : LibC::Char*
    placeholder : LibC::Char*
    icons : LibC::Char**
    searchable : UInt8
    disabled : UInt8
    width : Size
  end

  struct MenuOpts
    sentinel : LibC::Int
    icon : LibC::Char*
    variant : LibC::Int
    placement : LibC::Int
    width : LibC::Float
    icon_only : UInt8
  end

  struct MenuItemOpts
    sentinel : LibC::Int
    icon : LibC::Char*
    shortcut : LibC::Char*
    danger : UInt8
    disabled : UInt8
    checked : UInt8
    font : LibC::Int
    text_size : LibC::Float
  end

  struct ToastOpts
    sentinel : LibC::Int
    description : LibC::Char*
    tone : LibC::Int
    duration : LibC::Float
    action : LibC::Char*
    show_timer : UInt8
  end

  struct ScrollOpts
    sentinel : LibC::Int
    id : LibC::Char*
    width : Size
    height : Size
    horizontal : UInt8
    pad : LibC::Float
    gap : LibC::Float
    fade_edges : UInt8
    fade_color : Color
  end

  struct SpeedAction
    icon : LibC::Char*
    label : LibC::Char*
  end

  struct SpeedDialOpts
    sentinel : LibC::Int
    icon : LibC::Char*
    placement : LibC::Int
    tooltip : LibC::Char*
  end

  struct MarkdownOpts
    sentinel : LibC::Int
    width : Size
    fit_content : UInt8
    length : LibC::Int
    size : LibC::Float
    color : Color
    streaming : UInt8
    compact : UInt8
  end

  struct MarkdownResult
    link : LibC::Char*
    hovered_link : LibC::Char*
    task_offset : LibC::Int
    task_line : LibC::Int
    task_checked : UInt8
    height : LibC::Float
  end

  struct AppDesc
    title : LibC::Char*
    width : LibC::Int
    height : LibC::Int
    min_width : LibC::Int
    min_height : LibC::Int
    fixed_size : UInt8
    continuous : UInt8
    no_vsync : UInt8
    hidden : UInt8
    renderer : LibC::Int
    theme : LibC::Int
    accent : LibC::Int
    follow_system_theme : UInt8
    app_id : LibC::Char*
    placement : Void*
    custom_title_bar : UInt8
    load_system_cjk : UInt8
    fullscreen : UInt8
  end

  enum ButtonVariant : LibC::Int
    Default   = 0
    Secondary
    Primary
    Outline
    Ghost
    Danger
    Link
  end

  enum Dir : LibC::Int
    Column = 0
    Row
    Stack
    Grid
  end

  enum ThemeMode : LibC::Int
    Light = 0
    Dark
  end

  enum Accent : LibC::Int
    Neutral = 0
    Violet
    Blue
    Green
    Amber
    Orange
    Coral
    Rose
  end

  enum Tone : LibC::Int
    Neutral = 0
    Info
    Success
    Warning
    Danger
    Violet
    Teal
    Rose
    Accent
  end

  enum TabsVariant : LibC::Int
    Underline = 0
    Pill
  end

  enum Renderer : LibC::Int
    Auto     = 0
    OpenGL
    Software
  end

  enum Font : LibC::Int
    Body    = 0
    Medium
    Display
    Mono
    Icons
  end

  # The theme's semantic colors: a cui_color whose first byte carries the
  # token index (the 0xC5 0x1D magic marks it) resolves through the theme.
  enum Token : LibC::Int
    None             = 0
    Background
    Surface
    SurfaceRaised
    SurfaceMuted
    Foreground
    TextSecondary
    TextMuted
    Border
    BorderSubtle
    BorderStrong
    Accent
    AccentStrong
    AccentSubtle
    AccentForeground
    Success
    Warning
    Danger
    Info
  end

  enum Key : LibC::Int
    None      = 0
    Tab
    Enter
    Escape
    Backspace
    Delete
    Space
    Left
    Right
    Up
    Down
    Home
    KeyEnd
    PageUp
    PageDown
    A
    B
    C
    D
    E
    F
    G
    H
    I
    J
    K
    L
    M
    N
    O
    P
    Q
    R
    S
    T
    U
    V
    W
    X
    Y
    Z
    D0
    D1
    D2
    D3
    D4
    D5
    D6
    D7
    D8
    D9
    Minus
    Equal
    Comma
    Period
    Slash
  end

  # Window and the frame loop (cui_app.h)
  fun app_create = cui_app_create(desc : AppDesc*) : Void*
  fun app_destroy = cui_app_destroy(app : Void*)
  fun app_frame = cui_app_frame(app : Void*) : UInt8
  fun frame_count = cui_frame_count(ui : Void*) : UInt64
  fun app_ui = cui_app_ui(app : Void*) : Void*
  fun app_set_title = cui_app_set_title(app : Void*, title : LibC::Char*)
  fun app_quit = cui_app_quit(app : Void*)
  fun app_open_url = cui_app_open_url(url : LibC::Char*) : UInt8
  fun app_backend = cui_app_backend(app : Void*) : LibC::Char*
  fun app_is_software = cui_app_is_software(app : Void*) : UInt8

  # Identity scoping
  fun push_id = cui_push_id(ui : Void*, str : LibC::Char*)
  fun pop_id = cui_pop_id(ui : Void*)

  # Theme
  fun set_theme = cui_set_theme(ui : Void*, mode : ThemeMode)
  fun set_accent = cui_set_accent(ui : Void*, accent : Accent)
  fun theme_get = cui_theme_get(ui : Void*) : Void*

  # Layout scopes: every *_begin pairs with cui_box_end / cui_card_end
  fun box_begin = cui_box_begin(ui : Void*, opts : Box*) : Id
  fun column_begin = cui_column_begin(ui : Void*, opts : Box*) : Id
  fun row_begin = cui_row_begin(ui : Void*, opts : Box*) : Id
  fun card_begin = cui_card_begin(ui : Void*, opts : CardOpts*) : UInt8
  fun box_end = cui_box_end(ui : Void*)
  fun card_end = cui_card_end(ui : Void*)

  fun spacer = cui_spacer(ui : Void*)
  fun gap = cui_gap(ui : Void*, size : LibC::Float)
  fun separator = cui_separator(ui : Void*)

  # Text
  fun heading = cui_heading(ui : Void*, text : LibC::Char*, level : LibC::Int)
  fun link = cui_link(ui : Void*, text : LibC::Char*) : Bool
  fun text_ex = cui_text_ex(ui : Void*, text : LibC::Char*, opts : TextOpts*)
  fun label = cui_label(ui : Void*, text : LibC::Char*)
  fun spinner = cui_spinner(ui : Void*, size : LibC::Float)
  fun kbd = cui_kbd(ui : Void*, keys : LibC::Char*)
  fun markdown_ex = cui_markdown_ex(ui : Void*, id : LibC::Char*, text : LibC::Char*, opts : MarkdownOpts*) : MarkdownResult
  fun icon = cui_icon(ui : Void*, icon : LibC::Char*, size : LibC::Float, color : Color)

  # Interactions
  fun button_ex = cui_button_ex(ui : Void*, label : LibC::Char*, opts : ButtonOpts*) : UInt8
  fun icon_button_ex = cui_icon_button_ex(ui : Void*, icon : LibC::Char*, opts : ButtonOpts*) : UInt8
  fun copy_button = cui_copy_button(ui : Void*, id : LibC::Char*, text : LibC::Char*) : UInt8
  fun font_load_memory = cui_font_load_memory(ui : Void*, data : Void*, size : LibC::SizeT, copy : UInt8) : LibC::Int
  fun font_set_role = cui_font_set_role(ui : Void*, role : LibC::Int, font : LibC::Int) : Nil
  fun font_add_fallback = cui_font_add_fallback(ui : Void*, font : LibC::Int, fallback : LibC::Int) : Nil

  struct TextMark
    start : LibC::Int
    end_ : LibC::Int
    color : LibC::Int
  end

  struct CodeEditorOpts
    sentinel : LibC::Int
    lang : LibC::Char*
    width : Size
    height : Float32
    size : Float32
    tab_size : Int32
    use_tabs : UInt8
    read_only : UInt8
    no_line_numbers : UInt8
    autofocus : UInt8
    placeholder : LibC::Char*
    marks : TextMark*
    mark_count : LibC::Int
  end

  struct CodeEditorResult
    changed : UInt8
    refused : UInt8
    focused : UInt8
    cursor : Int32
    anchor : Int32
    line : Int32
    column : Int32
    line_count : Int32
    length : Int32
    bracket : Int32
    bracket_match : Int32
    find_matches : Int32
    find_index : Int32
  end

  fun code_editor_ex = cui_code_editor_ex(ui : Void*, id : LibC::Char*, buf : LibC::Char*, cap : LibC::SizeT, opts : CodeEditorOpts*) : CodeEditorResult
  fun selectable_text_begin = cui_selectable_text_begin(ui : Void*, group_id : UInt32) : Nil
  fun selectable_text_end = cui_selectable_text_end(ui : Void*) : Nil
  fun selectable_text_has = cui_selectable_text_has(ui : Void*) : UInt8
  fun selectable_text_copy = cui_selectable_text_copy(ui : Void*) : Nil
  fun selectable_text_clear = cui_selectable_text_clear(ui : Void*) : Nil
  fun selectable_text_just_dragged = cui_selectable_text_just_dragged(ui : Void*) : UInt8
  fun switch_ex = cui_switch_ex(ui : Void*, label : LibC::Char*, value : Void*, opts : CheckOpts*) : UInt8
  fun checkbox_ex = cui_checkbox_ex(ui : Void*, label : LibC::Char*, value : Void*, opts : CheckOpts*) : UInt8
  fun radio_ex = cui_radio_ex(ui : Void*, label : LibC::Char*, value : LibC::Int*, option : LibC::Int, opts : CheckOpts*) : UInt8
  fun radio_group = cui_radio_group(ui : Void*, id : LibC::Char*, items : LibC::Char**, count : LibC::Int, index : LibC::Int*) : UInt8
  fun slider_ex = cui_slider_ex(ui : Void*, label : LibC::Char*, value : LibC::Float*, min : LibC::Float, max : LibC::Float, opts : SliderOpts*) : UInt8

  # Text entry: caller supplies the buffer; the library edits in place and
  # reports CUI_CHANGED / CUI_SUBMITTED / CUI_FOCUSED / CUI_BLURRED flags.
  fun input_ex = cui_input_ex(ui : Void*, id : LibC::Char*, buf : LibC::Char*, cap : LibC::SizeT, opts : InputOpts*) : LibC::Int
  fun textarea_ex = cui_textarea_ex(ui : Void*, id : LibC::Char*, buf : LibC::Char*, cap : LibC::SizeT, opts : InputOpts*) : LibC::Int
  fun search_ex = cui_search_ex(ui : Void*, id : LibC::Char*, buf : LibC::Char*, cap : LibC::SizeT, opts : InputOpts*) : LibC::Int

  # Feedback
  fun badge_ex = cui_badge_ex(ui : Void*, text : LibC::Char*, opts : BadgeOpts*)
  fun alert_ex = cui_alert_ex(ui : Void*, title : LibC::Char*, opts : AlertOpts*) : UInt8
  fun progress_ex = cui_progress_ex(ui : Void*, value : LibC::Float, opts : ProgressOpts*)
  fun tooltip = cui_tooltip(ui : Void*, text : LibC::Char*)

  # Navigation
  fun tabs_ex = cui_tabs_ex(ui : Void*, id : LibC::Char*, items : LibC::Char**, count : LibC::Int, index : LibC::Int*, opts : TabsOpts*) : UInt8
  fun segmented_ex = cui_segmented_ex(ui : Void*, id : LibC::Char*, items : LibC::Char**, count : LibC::Int, index : LibC::Int*, opts : SegmentedOpts*) : UInt8

  # Overlays
  fun dialog_begin = cui_dialog_begin(ui : Void*, title : LibC::Char*, open : Void*, opts : DialogOpts*) : UInt8
  fun dialog_end = cui_dialog_end(ui : Void*)
  fun dialog_footer_begin = cui_dialog_footer_begin(ui : Void*)
  fun dialog_footer_end = cui_dialog_footer_end(ui : Void*)
  fun scroll_begin = cui_scroll_begin(ui : Void*, opts : ScrollOpts*)
  fun scroll_end = cui_scroll_end(ui : Void*)
  fun scroll_to = cui_scroll_to(ui : Void*, scroll_id : LibC::Char*, y : LibC::Float)
  fun scroll_offset = cui_scroll_offset(ui : Void*, scroll_id : LibC::Char*) : LibC::Float
  fun last_rect = cui_last_rect(ui : Void*) : Rect
  fun viewport_size = cui_viewport_size(ui : Void*) : Vec2
  fun focus = cui_focus(ui : Void*, id : LibC::Char*)
  fun wants_keyboard = cui_wants_keyboard(ui : Void*) : UInt8
  fun key_pressed = cui_key_pressed(ui : Void*, key : Key) : UInt8

  # Pickers and menus
  fun select_ex = cui_select_ex(ui : Void*, id : LibC::Char*, items : LibC::Char**, count : LibC::Int, index : LibC::Int*, opts : SelectOpts*) : UInt8
  fun menu_begin = cui_menu_begin(ui : Void*, label : LibC::Char*, opts : MenuOpts*) : UInt8
  fun menu_end = cui_menu_end(ui : Void*)
  fun menu_item_ex = cui_menu_item_ex(ui : Void*, label : LibC::Char*, opts : MenuItemOpts*) : UInt8
  fun menu_separator = cui_menu_separator(ui : Void*)
  fun menu_label = cui_menu_label(ui : Void*, text : LibC::Char*)

  # Toasts
  fun toast_ex = cui_toast_ex(ui : Void*, title : LibC::Char*, opts : ToastOpts*) : LibC::Int
  fun toast_action_clicked = cui_toast_action_clicked(ui : Void*, handle : LibC::Int) : UInt8

  # Speed dial: a round button that fans out related actions. Returns the
  # chosen index this frame, or -1.
  fun speed_dial_ex = cui_speed_dial_ex(ui : Void*, id : LibC::Char*, actions : SpeedAction*, count : LibC::Int, opts : SpeedDialOpts*) : LibC::Int

  # Canvas and custom painting
  struct Corners
    tl : LibC::Float
    tr : LibC::Float
    br : LibC::Float
    bl : LibC::Float
  end

  alias PaintFn = (Void*, Rect, Void* -> Void)

  # A box of the given size that the caller paints itself. The paint
  # callback runs after layout with the canvas's final rectangle, in the
  # coordinates of that rectangle, and gets `user` back; it must not close
  # over anything. `rect` in the result is the previous frame's.
  struct CanvasResult
    rect : Rect
    hovered : UInt8
    pressed : UInt8
    clicked : UInt8
    mouse : Vec2
  end

  struct CanvasOpts
    focusable : UInt8
    component_input : UInt8
  end

  fun canvas_ex = cui_canvas_ex(ui : Void*, id : LibC::Char*, width : Size, height : Size, paint : PaintFn, user : Void*, user_size : LibC::SizeT, opts : CanvasOpts*) : CanvasResult
  fun focused_id = cui_focused_id(ui : Void*) : Id
  fun request_component_focus = cui_request_component_focus(ui : Void*, id : Id) : Nil

  fun canvas = cui_canvas(ui : Void*, id : LibC::Char*, width : Size, height : Size, paint : PaintFn, user : Void*, user_size : LibC::SizeT) : CanvasResult
  fun font_load_file = cui_font_load_file(ui : Void*, path : LibC::Char*) : LibC::Int

  # Images and animation
  alias Texture = LibC::SizeT
  fun image_load = cui_image_load(ui : Void*, path : LibC::Char*, width : LibC::Int*, height : LibC::Int*) : Texture
  fun image_load_scaled = cui_image_load_scaled(ui : Void*, path : LibC::Char*, tw : LibC::Int, th : LibC::Int) : Texture
  fun image_create = cui_image_create(ui : Void*, w : LibC::Int, h : LibC::Int, rgba : Pointer(UInt8)) : Texture
  fun image_destroy = cui_image_destroy(ui : Void*, texture : Texture)
  fun draw_image = cui_draw_image(ui : Void*, texture : Texture, r : Rect, uv : Rect, radius : Corners, tint : Color)
  fun make_id = cui_make_id(ui : Void*, id : LibC::Char*) : Id
  # Moves a value toward `target` with a spring and asks for frames while
  # it moves (so anything drawn from it keeps being redrawn).
  fun request_redraw = cui_request_redraw(ui : Void*) : Void
  fun request_wakeup = cui_request_wakeup(ui : Void*, seconds : LibC::Float) : Void
  fun animate_spring = cui_animate_spring(ui : Void*, id : Id, target : LibC::Float, duration : LibC::Float, bounce : LibC::Float) : LibC::Float

  fun draw_rect = cui_draw_rect(ui : Void*, r : Rect, radius : Corners, fill : Color)
  fun draw_circle = cui_draw_circle(ui : Void*, c : Vec2, radius : LibC::Float, fill : Color)
  fun token_color = cui_token_color(ui : Void*, token : LibC::Int) : Color
  fun draw_rect_border = cui_draw_rect_border(ui : Void*, r : Rect, radius : Corners, fill : Color, border : Color, border_width : LibC::Float)
  fun draw_text = cui_draw_text(ui : Void*, font : LibC::Int, size : LibC::Float, pos : Vec2, color : Color, text : LibC::Char*, len : LibC::Int)

  struct TextMetrics
    width : LibC::Float
    height : LibC::Float
    ascent : LibC::Float
    descent : LibC::Float
    line_height : LibC::Float
  end

  fun measure_text = cui_measure_text(ui : Void*, font : LibC::Int, size : LibC::Float, text : LibC::Char*, len : LibC::Int) : TextMetrics

  # Keyboard polling (per frame)
  fun key_down = cui_key_down(ui : Void*, key : LibC::Int) : UInt8
  fun key_mods = cui_key_mods(ui : Void*) : LibC::Int

  KEY_TAB       =  1
  KEY_ENTER     =  2
  KEY_ESCAPE    =  3
  KEY_BACKSPACE =  4
  KEY_DELETE    =  5
  KEY_SPACE     =  6
  KEY_LEFT      =  7
  KEY_RIGHT     =  8
  KEY_UP        =  9
  KEY_DOWN      = 10
  KEY_HOME      = 11
  KEY_END       = 12
  KEY_PAGE_UP   = 13
  KEY_PAGE_DOWN = 14

  MOD_SHIFT = 1
  MOD_CTRL  = 2
  MOD_ALT   = 4
  MOD_SUPER = 8
end

module Cui
  # Result flags from the text-entry components (CUI_CHANGED et al.). The
  # buffer lives in caller memory; only the event flags come back here.
  class InputResult
    def initialize(flags : LibC::Int)
      @flags = flags
    end

    def changed? : Bool
      (@flags & 1) != 0
    end

    def submitted? : Bool
      (@flags & 2) != 0
    end

    def focused? : Bool
      (@flags & 4) != 0
    end

    def blurred? : Bool
      (@flags & 8) != 0
    end
  end

  # One frame of the immediate-mode screen. Every component call in the
  # frame block uses this object; scopes pair begin/end through Crystal
  # blocks, and layout options become keyword arguments mapped into the
  # C option structs.
  #
  # The binding keeps `Void*` reachable: ui is opaque from our side.
  class Frame
    def initialize(@ui : Pointer(Void))
    end

    getter ui : Pointer(Void)

    # -- Layout scopes -------------------------------------------------------

    def column(pad : Number = 0, gap : Number = 0,
               wrap : Bool = false, background_color : LibCui::Color? = nil,
               grow : Bool = false, align : Int32 = 0, height : Number? = nil,
               pad_x : Number? = nil, pad_y : Number? = nil,
               pad_left : Number? = nil, pad_right : Number? = nil,
               pad_top : Number? = nil, pad_bottom : Number? = nil, &)
      scope_box(LibCui::Dir::Column, pad: pad, gap: gap,
        wrap: wrap, background_color: background_color, grow: grow, align: align,
        height: height,
        pad_x: pad_x, pad_y: pad_y, pad_left: pad_left, pad_right: pad_right,
        pad_top: pad_top, pad_bottom: pad_bottom) do
        yield self
      end
    end

    def row(pad : Number = 0, gap : Number = 0,
            wrap : Bool = false, background_color : LibCui::Color? = nil,
            grow : Bool = false, align : Int32 = 0, height : Number? = nil,
            radius : Float32? = nil,
            pad_x : Number? = nil, pad_y : Number? = nil,
            pad_left : Number? = nil, pad_right : Number? = nil,
            pad_top : Number? = nil, pad_bottom : Number? = nil, &)
      scope_box(LibCui::Dir::Row, pad: pad, gap: gap,
        wrap: wrap, background_color: background_color, grow: grow, align: align,
        height: height, radius: radius,
        pad_x: pad_x, pad_y: pad_y, pad_left: pad_left, pad_right: pad_right,
        pad_top: pad_top, pad_bottom: pad_bottom) do
        yield self
      end
    end

    def card(pad : Number = 0, gap : Number = 0, clickable : Bool = false,
             selected : Bool = false,
             pad_x : Number? = nil, pad_y : Number? = nil, &) : Bool
      opts = LibCui::CardOpts.new
      opts.pad = f32(pad)
      opts.gap = f32(gap)
      opts.pad_x = f32(pad_x) if pad_x
      opts.pad_y = f32(pad_y) if pad_y
      opts.hoverable = clickable ? 1_u8 : 0_u8
      opts.selected = 1_u8 if selected
      clicked = LibCui.card_begin(@ui, pointerof(opts)) != 0
      begin
        yield self
        clicked
      ensure
        LibCui.card_end(@ui)
      end
    end

    # -- Identity and styling ------------------------------------------------

    def with_id(id : String, &)
      LibCui.push_id(@ui, id)
      begin
        yield self
      ensure
        LibCui.pop_id(@ui)
      end
    end

    def switch_theme(mode : LibCui::ThemeMode) : Nil
      LibCui.set_theme(@ui, mode)
    end

    def switch_accent(accent : LibCui::Accent) : Nil
      LibCui.set_accent(@ui, accent)
    end

    # The active theme's color table, for customization (changes apply next
    # frame): colors is the first member of cui_theme, so the struct's
    # address is the array's.
    def theme_colors : Pointer(LibCui::Color)
      Pointer(LibCui::Color).new(LibCui.theme_get(@ui).address)
    end

    # -- Leaves --------------------------------------------------------------

    # A link, drawn as one: it reads as part of a sentence and is
    # clickable. Returns true exactly on the frame it is clicked.
    def link(text : String) : Bool
      LibCui.link(@ui, text)
    end

    def heading(text : String, level : Int = 1) : Nil
      LibCui.heading(@ui, text, level.to_i)
    end

    def text(content : String, nowrap : Bool = false, color : LibCui::Color? = nil,
             size : Number? = nil, font : LibCui::Font = LibCui::Font::Body, grow : Bool = false) : Nil
      if nowrap || color || size || grow || font != LibCui::Font::Body
        opts = LibCui::TextOpts.new
        opts.nowrap = 1_u8 if nowrap
        opts.color = color if color
        opts.size = size.to_f32 if size
        if grow
          opts.width.kind = 1 # CUI_SIZE_GROW
          opts.width.value = 1.0_f32
        end
        opts.font = font.value
        LibCui.text_ex(@ui, content, pointerof(opts))
      else
        # A null options pointer means "all defaults"; cui_text_ex handles this.
        LibCui.text_ex(@ui, content, Pointer(LibCui::TextOpts).null)
      end
    end

    def separator : Nil
      LibCui.separator(@ui)
    end

    def spacer : Nil
      LibCui.spacer(@ui)
    end

    def gap(size : Number) : Nil
      LibCui.gap(@ui, f32(size))
    end

    def label(text : String) : Nil
      LibCui.label(@ui, text)
    end

    # An indeterminate spinner, e.g. for a first sync still running.
    def spinner(size : Number = 20) : Nil
      LibCui.spinner(@ui, size.to_f32)
    end

    # A bundled Lucide icon (the CUI_ICON_* constants in cui/icons.cr).
    def icon(glyph : String, size : Number = 16) : Nil
      color = LibCui::Color.new
      LibCui.icon(@ui, glyph, size.to_f32, color)
    end

    # A theme token as a color (goes anywhere a cui_color goes and follows
    # the light/dark theme and accent). This is the toolkit's own token
    # color, which the toolkit resolves when it is drawn.
    def token_color(token : LibCui::Token) : LibCui::Color
      color = LibCui::Color.new
      color.r = token.value.to_u8
      color.g = 0xC5_u8
      color.b = 0x1D_u8
      color.a = 0_u8
      color
    end

    # The same token as a plain color, the one it has in the theme now:
    # for drawing that needs a real color, with an alpha of its own.
    def token_rgb(token : LibCui::Token) : LibCui::Color
      LibCui.token_color(@ui, token.value)
    end

    # Markdown text (headings, lists, code, links…), rendered by CUI.
    def markdown(id : String, content : String) : Nil
      opts = LibCui::MarkdownOpts.new
      LibCui.markdown_ex(@ui, id, content, pointerof(opts))
    end

    # Rendered keyboard keycaps, e.g. `screen.kbd("Ctrl K")`.
    def kbd(keys : String) : Nil
      LibCui.kbd(@ui, keys)
    end

    # Returns true exactly on the frame the button is clicked.
    def button(label : String, variant : LibCui::ButtonVariant = LibCui::ButtonVariant::Secondary,
               disabled : Bool = false, full_width : Bool = false,
               tooltip : String? = nil, icon : String? = nil) : Bool
      opts = LibCui::ButtonOpts.new
      opts.variant = variant.value
      opts.disabled = disabled ? 1_u8 : 0_u8
      opts.full_width = full_width ? 1_u8 : 0_u8
      opts.tooltip = tooltip if tooltip
      opts.icon = icon if icon
      LibCui.button_ex(@ui, label, pointerof(opts)) != 0
    end

    # Icon-only button (a Lucide glyph from cui/icons.cr); `tooltip` shows on
    # hover. Returns true on the frame it is clicked.
    def icon_button(glyph : String, tooltip : String? = nil,
                    variant : LibCui::ButtonVariant = LibCui::ButtonVariant::Ghost,
                    disabled : Bool = false) : Bool
      opts = LibCui::ButtonOpts.new
      opts.variant = variant.value
      opts.tooltip = tooltip if tooltip
      opts.disabled = disabled ? 1_u8 : 0_u8
      LibCui.icon_button_ex(@ui, glyph, pointerof(opts)) != 0
    end

    # Icon button that copies `text` to the clipboard and confirms with
    # a check. `id` tells buttons with the same text apart. Returns true
    # on the frame it is clicked.
    def copy_button(text : String, id : String = "copy") : Bool
      LibCui.copy_button(@ui, id, text) != 0
    end

    # A code editor over `buffer`; read only still selects, and Ctrl+C
    # copies the selection (the plain text fields cannot copy out).
    def code_editor(id : String, buffer : Bytes, lang : String = "text",
                    read_only : Bool = true, height : Float32 = 320.0,
                    no_line_numbers : Bool = true) : LibCui::CodeEditorResult
      opts = LibCui::CodeEditorOpts.new
      opts.lang = lang
      opts.height = height
      opts.read_only = read_only ? 1_u8 : 0_u8
      opts.no_line_numbers = no_line_numbers ? 1_u8 : 0_u8
      LibCui.code_editor_ex(@ui, id, buffer.to_unsafe.as(LibC::Char*),
        buffer.size, pointerof(opts))
    end

    # Toggling controls take a pointer to a Bool you own (`pointerof(on)` in
    # the frame block); the library writes through it, immediate-mode style.
    def switch(label : String, value : Pointer(::Bool), disabled : Bool = false) : Bool
      opts = check_opts(disabled)
      LibCui.switch_ex(@ui, label, value, opts) != 0
    end

    def checkbox(label : String, value : Pointer(::Bool), disabled : Bool = false) : Bool
      opts = check_opts(disabled)
      LibCui.checkbox_ex(@ui, label, value, opts) != 0
    end

    # Radio buttons mutate an Int32 you own: they set it to `option` when
    # picked. Returns true on the frame the value changed.
    def radio(label : String, value : Pointer(::Int32), option : Int32, disabled : Bool = false) : Bool
      opts = check_opts(disabled)
      LibCui.radio_ex(@ui, label, value, option, opts) != 0
    end

    # A slider writes through a Float32 you own. Returns true while being
    # dragged (so you can react live).
    def slider(label : String, value : Pointer(::Float32), min : Number, max : Number,
               show_value : Bool = true, disabled : Bool = false) : Bool
      opts = LibCui::SliderOpts.new
      opts.show_value = show_value ? 1_u8 : 0_u8
      opts.disabled = disabled ? 1_u8 : 0_u8
      LibCui.slider_ex(@ui, label, value, f32(min), f32(max), pointerof(opts)) != 0
    end

    # -- Text entry ----------------------------------------------------------

    # Single-line text input. The buffer is yours; the library edits it in
    # place (UTF-8, zero terminated). Returns the CUI flags as a bitmask:
    # `changed`/`submitted` predicates unpack the interesting bits.
    def text_input(id : String, buffer : Bytes, placeholder : String? = nil,
                   label_text : String? = nil, disabled : Bool = false,
                   grow : Bool = false) : InputResult
      input_with_buffer(id, buffer, placeholder, label_text, disabled, kind: :input, grow: grow)
    end

    def search_input(id : String, buffer : Bytes, placeholder : String? = nil,
                     disabled : Bool = false, grow : Bool = false) : InputResult
      input_with_buffer(id, buffer, placeholder, nil, disabled, kind: :search, grow: grow)
    end

    def text_area(id : String, buffer : Bytes, placeholder : String? = nil,
                  label_text : String? = nil, disabled : Bool = false,
                  grow : Bool = false, read_only : Bool = false,
                  height : Float32? = nil) : InputResult
      input_with_buffer(id, buffer, placeholder, label_text, disabled, kind: :area,
        grow: grow, read_only: read_only, height: height)
    end

    private def input_with_buffer(id : String, buffer : Bytes, placeholder : String?,
                                  label_text : String?, disabled : Bool, kind : Symbol,
                                  grow : Bool, read_only : Bool = false,
                                  height : Float32? = nil) : InputResult
      opts = LibCui::InputOpts.new
      opts.placeholder = placeholder if placeholder
      opts.label = label_text if label_text
      opts.disabled = disabled ? 1_u8 : 0_u8
      opts.read_only = read_only ? 1_u8 : 0_u8
      opts.height = height if height
      if grow
        opts.width.kind = 1 # CUI_SIZE_GROW
        opts.width.value = 1.0_f32
      end
      raw = buffer.to_unsafe
      flags = case kind
              when :search
                LibCui.search_ex(@ui, id, raw, buffer.size, pointerof(opts))
              when :area
                LibCui.textarea_ex(@ui, id, raw, buffer.size, pointerof(opts))
              else
                LibCui.input_ex(@ui, id, raw, buffer.size, pointerof(opts))
              end
      InputResult.new(flags)
    end

    # -- Navigation ------------------------------------------------------------

    # Tab bar bound to an Int32 the caller owns (the selected tab index).
    # Returns true on the frame the selection changed.
    def tabs(id : String, items : Array(String), index : Pointer(::Int32),
             variant : LibCui::TabsVariant = LibCui::TabsVariant::Underline) : Bool
      opts = LibCui::TabsOpts.new
      opts.variant = variant.value
      ptrs = items.map { |item| item.to_unsafe.as(LibC::Char*) }
      LibCui.tabs_ex(@ui, id, ptrs.to_unsafe, items.size, index, pointerof(opts)) != 0
    end

    # Segmented control bound to an Int32 the caller owns (the selected
    # item index). Returns true on the frame the selection changed.
    def segmented(id : String, items : Array(String), index : Pointer(::Int32),
                  full_width : Bool = false) : Bool
      opts = LibCui::SegmentedOpts.new
      opts.full_width = full_width ? 1_u8 : 0_u8
      ptrs = items.map { |item| item.to_unsafe.as(LibC::Char*) }
      LibCui.segmented_ex(@ui, id, ptrs.to_unsafe, items.size, index, pointerof(opts)) != 0
    end

    # -- Overlays --------------------------------------------------------------

    # Modal dialog bound to a Bool the caller owns (true = shown). Renders
    # the block while open. Closing sets *open back to false.
    def dialog(title : String, open : Pointer(::Bool), description : String? = nil, &) : Nil
      opts = LibCui::DialogOpts.new
      opts.description = description if description
      if LibCui.dialog_begin(@ui, title, open, pointerof(opts)) != 0
        begin
          yield self
        ensure
          LibCui.dialog_end(@ui)
        end
      end
    end

    # Right-aligned footer row inside a dialog, for action buttons.
    def dialog_footer(&) : Nil
      LibCui.dialog_footer_begin(@ui)
      begin
        yield self
      ensure
        LibCui.dialog_footer_end(@ui)
      end
    end

    # Scrollable region; content beyond the viewport scrolls smoothly.
    def scroll(&) : Nil
      opts = LibCui::ScrollOpts.new
      LibCui.scroll_begin(@ui, pointerof(opts))
      begin
        yield self
      ensure
        LibCui.scroll_end(@ui)
      end
    end

    # Scrollable region; content beyond the viewport scrolls smoothly. Give
    # it an `id` to be able to scroll to a position with #scroll_to, and a
    # `height` (points) to bound it when the natural height would overflow.
    def scroll(id : String? = nil, height : Number? = nil, &) : Nil
      opts = LibCui::ScrollOpts.new
      opts.id = id if id
      if height
        opts.height.kind = 2 # CUI_SIZE_FIXED
        opts.height.value = height.to_f32
      end
      LibCui.scroll_begin(@ui, pointerof(opts))
      begin
        yield self
      ensure
        LibCui.scroll_end(@ui)
      end
    end

    # Scrolls the scroll area with the given id to a y position (the point
    # coordinates of the content, as #last_rect reports them).
    # A box of a fixed width, laid out in one direction: a move's cell, a
    # whole column of the window. `height` pins the box's height, and
    # `background_color`/`radius` paint it (a bar, a chip). Rows center
    # their content vertically; columns stretch it across the width.
    def fixed_box(direction : LibCui::Dir, width : Number, gap : Number,
                  height : Number? = nil, background_color : LibCui::Color? = nil,
                  radius : Float32? = nil, &) : Nil
      opts = LibCui::Box.new
      opts.dir = direction.value
      opts.gap = gap.to_f32
      opts.width.kind = 2 # CUI_SIZE_FIXED
      opts.width.value = width.to_f32
      if height
        opts.height.kind = 2 # CUI_SIZE_FIXED
        opts.height.value = height.to_f32
      end
      if background_color
        opts.bg = background_color
        opts.radius = radius if radius
      end
      LibCui.box_begin(@ui, pointerof(opts))
      begin
        yield self
      ensure
        LibCui.box_end(@ui)
      end
    end

    def scroll_to(scroll_id : String, y : Number) : Nil
      LibCui.scroll_to(@ui, scroll_id, y.to_f32)
    end

    # How far the scroll area is scrolled down, in content points.
    def scroll_offset(scroll_id : String) : Float64
      LibCui.scroll_offset(@ui, scroll_id).to_f64
    end

    # The window's size in logical points.
    def viewport_size : LibCui::Vec2
      LibCui.viewport_size(@ui)
    end

    # A box of `width` by `height` points that `paint` draws: it is called
    # after layout with the UI pointer and the canvas's rectangle, and draws
    # with CUI's cui_draw_* functions inside it. It must not close over
    # anything; pass what it needs through `user` (see ::Box). The result's
    # `rect` is the canvas's rectangle in the previous frame, and `mouse`
    # is relative to it. `id` must differ between canvases: it is how each
    # finds its own rectangle and clicks.
    def canvas(id : String, width : Number, height : Number, paint : LibCui::PaintFn,
               user : Void* = Pointer(Void).null) : LibCui::CanvasResult
      # Paint callbacks run at the end of the frame, when the build code is
      # long gone, and the library keeps only the raw `user` pointer in its
      # own memory — which the collector does not scan. Keep every canvas's
      # `user` pointer by CUI frame number (kept for several frames in case
      # painting trails building), never per canvas call.
      retain_canvas_user(user, LibCui.frame_count(@ui))
      LibCui.canvas(@ui, id, fixed_size(width), fixed_size(height), paint, user, 0)
    end

    # Recent frame builds' canvas `user` pointers: CUI paints the previous
    # frame at the start of the next app_frame, before that frame's build,
    # so holding four builds covers pipelined or delayed paints too.
    # Rotating on each canvas call instead dropped all but the last two
    # canvases before a frame was painted (collecting temporary Boards).
    @canvas_user_generations : Array(Array(Void*)) = [] of Array(Void*)
    @canvas_users_frame_no : UInt64? = nil

    private def retain_canvas_user(user : Void*, frame_no : UInt64) : Nil
      return if user.null?

      unless @canvas_users_frame_no == frame_no
        @canvas_user_generations.unshift([] of Void*)
        @canvas_user_generations.pop if @canvas_user_generations.size > 4
        @canvas_users_frame_no = frame_no
      end
      @canvas_user_generations[0] << user
    end

    # Asks for the next frame to come at once, for as long as this is
    # called on each frame. CUI otherwise draws only when something happens:
    # an input, or one of its own animations moving.
    @frame_requests : Float32 = 0.0_f32

    def request_frames : Nil
      @frame_requests = @frame_requests > 0.5_f32 ? 0.25_f32 : 0.75_f32
      LibCui.animate_spring(@ui, LibCui.make_id(@ui, "cui.frame.requests"), @frame_requests, 0.02_f32, 0.0_f32)
    end

    # Asks for a frame within `seconds` even with no input, for things
    # that change on a timer or from another thread. Call it each frame
    # while it is needed: unlike #request_frames it does not depend on an
    # animation staying alive, so a frame lost to a resize cannot leave
    # the loop asleep for good.
    def request_wakeup(seconds : Float32) : Nil
      LibCui.request_wakeup(@ui, seconds)
    end

    # Loads a TrueType or OpenType font from a file; returns its id, or -1.
    def load_font(path : String) : Int32
      LibCui.font_load_file(@ui, path)
    end

    # Loads a font from bytes — an embedded TrueType file. With copy
    # false the bytes must outlive the app, as constants do.
    def load_font_memory(bytes : Bytes) : Int32
      LibCui.font_load_memory(@ui, bytes.to_unsafe.as(Void*), bytes.size, 0_u8)
    end

    # Puts `font` in one of the built-in roles: everything the
    # interface draws through that role speaks it from then on.
    def set_font_role(role : LibCui::Font, font : Int32) : Nil
      LibCui.font_set_role(@ui, role.value, font)
    end

    # The glyphs `font` itself lacks (the latin subsets have no chess
    # marks) are taken from `fallback`.
    def add_font_fallback(font : Int32, fallback : LibCui::Font) : Nil
      LibCui.font_add_fallback(@ui, font, fallback.value)
    end

    private def fixed_size(points : Number) : LibCui::Size
      size = LibCui::Size.new
      size.kind = 2 # CUI_SIZE_FIXED
      size.value = points.to_f32
      size
    end

    # The rect of the component drawn last, in content coordinates.
    def last_rect : LibCui::Rect
      LibCui.last_rect(@ui)
    end

    # Focus the component with this id on the next frame (a text field then
    # takes the keyboard).
    def focus(id : String) : Nil
      LibCui.focus(@ui, id)
    end

    # True while a text field has the keyboard (typing is not a shortcut).
    def wants_keyboard? : Bool
      LibCui.wants_keyboard(@ui) != 0
    end

    # True on the frame the key went down (with auto-repeat).
    def key_pressed?(key : LibCui::Key) : Bool
      LibCui.key_pressed(@ui, key) != 0
    end

    # Makes plain text (cui_text, links) inside the block drag-selectable.
    # `group` tells separate regions apart; Ctrl+C copies the selection.
    def selectable_text(group : UInt32, &)
      LibCui.selectable_text_begin(@ui, group)
      begin
        yield
      ensure
        LibCui.selectable_text_end(@ui)
      end
    end

    def text_selection? : Bool
      LibCui.selectable_text_has(@ui) != 0
    end

    def copy_text_selection : Nil
      LibCui.selectable_text_copy(@ui)
    end

    def clear_text_selection : Nil
      LibCui.selectable_text_clear(@ui)
    end

    def text_selection_dragging? : Bool
      LibCui.selectable_text_just_dragged(@ui) != 0
    end

    # -- Pickers and menus -------------------------------------------------------

    # Dropdown bound to an Int32 the caller owns (the selected index, -1 for
    # none). Returns true on the frame the selection changed.
    def select(id : String, items : Array(String), index : Pointer(::Int32),
               placeholder : String? = nil, disabled : Bool = false,
               width : Number? = nil, searchable : Bool = false) : Bool
      opts = LibCui::SelectOpts.new
      opts.placeholder = placeholder if placeholder
      opts.disabled = disabled ? 1_u8 : 0_u8
      opts.searchable = searchable ? 1_u8 : 0_u8
      if width
        opts.width.kind = 2 # CUI_SIZE_FIXED
        opts.width.value = width.to_f32
      end
      ptrs = items.map { |item| item.to_unsafe.as(LibC::Char*) }
      LibCui.select_ex(@ui, id, ptrs.to_unsafe, items.size, index, pointerof(opts)) != 0
    end

    # Popup menu anchored to a button. Render items with #menu_item inside.
    def menu(label : String, icon_only : Bool = false, &) : Nil
      opts = LibCui::MenuOpts.new
      opts.icon_only = icon_only ? 1_u8 : 0_u8
      if LibCui.menu_begin(@ui, label, pointerof(opts)) != 0
        begin
          yield self
        ensure
          LibCui.menu_end(@ui)
        end
      end
    end

    # One entry of an open #menu. Returns true on the frame it is clicked.
    def menu_item(label : String, danger : Bool = false, disabled : Bool = false,
                  shortcut : String? = nil, checked : Bool = false) : Bool
      opts = LibCui::MenuItemOpts.new
      opts.danger = danger ? 1_u8 : 0_u8
      opts.disabled = disabled ? 1_u8 : 0_u8
      opts.checked = checked ? 1_u8 : 0_u8
      opts.shortcut = shortcut if shortcut
      LibCui.menu_item_ex(@ui, label, pointerof(opts)) != 0
    end

    def menu_separator : Nil
      LibCui.menu_separator(@ui)
    end

    def menu_label(text : String) : Nil
      LibCui.menu_label(@ui, text)
    end

    # Speed dial: a round button that fans out the given (icon, label)
    # actions. Returns the chosen index on the frame one is picked, else -1.
    def speed_dial(id : String, actions : Array({String, String}),
                   tooltip : String? = nil) : Int32
      items = actions.map do |icon, label|
        item = LibCui::SpeedAction.new
        item.icon = icon
        item.label = label
        item
      end
      opts = LibCui::SpeedDialOpts.new
      opts.tooltip = tooltip if tooltip
      LibCui.speed_dial_ex(@ui, id, items.to_unsafe, items.size, pointerof(opts))
    end

    # -- Toasts ------------------------------------------------------------------

    # Queue a transient toast. Returns its handle; pair with
    # #toast_action_clicked? on later frames when an action label was set.
    def toast(title : String, description : String? = nil,
              tone : LibCui::Tone = LibCui::Tone::Neutral,
              action : String? = nil) : Int32
      opts = LibCui::ToastOpts.new
      opts.description = description if description
      opts.tone = tone.value
      opts.action = action if action
      LibCui.toast_ex(@ui, title, pointerof(opts))
    end

    def toast_action_clicked?(handle : Int32) : Bool
      LibCui.toast_action_clicked(@ui, handle) != 0
    end

    def badge(text : String, tone : LibCui::Tone = LibCui::Tone::Neutral,
              dot : Bool = false, solid : Bool = false, small : Bool = false) : Nil
      opts = LibCui::BadgeOpts.new
      opts.tone = tone.value
      opts.dot = dot ? 1_u8 : 0_u8
      opts.solid = solid ? 1_u8 : 0_u8
      opts.size = 1 if small # CUI_SIZE_SM
      LibCui.badge_ex(@ui, text, pointerof(opts))
    end

    # Inline alert. When dismissible and dismissed, returns false so the app
    # can stop showing it.
    def alert(title : String, description : String? = nil,
              tone : LibCui::Tone = LibCui::Tone::Info,
              dismissible : Bool = false) : Bool
      opts = LibCui::AlertOpts.new
      opts.description = description if description
      opts.tone = tone.value
      opts.dismissible = dismissible ? 1_u8 : 0_u8
      LibCui.alert_ex(@ui, title, pointerof(opts)) != 0
    end

    def progress(value : Number, label_text : String? = nil,
                 tone : LibCui::Tone = LibCui::Tone::Neutral) : Nil
      opts = LibCui::ProgressOpts.new
      opts.label = label_text if label_text
      opts.tone = tone.value
      LibCui.progress_ex(@ui, f32(value), pointerof(opts))
    end

    private def check_opts(disabled : Bool) : Pointer(LibCui::CheckOpts)
      opts = LibCui::CheckOpts.new
      opts.disabled = disabled ? 1_u8 : 0_u8
      pointerof(opts)
    end

    # -- helpers ---------------------------------------------------------------

    private def f32(number : Number) : Float32
      number.to_f32
    end

    private def scope_box(direction : LibCui::Dir, pad : Number, gap : Number,
                          wrap : Bool, background_color : LibCui::Color?, grow : Bool, align : Int32,
                          height : Number? = nil, radius : Float32? = nil,
                          pad_x : Number? = nil, pad_y : Number? = nil,
                          pad_left : Number? = nil, pad_right : Number? = nil,
                          pad_top : Number? = nil, pad_bottom : Number? = nil, &)
      opts = LibCui::Box.new
      opts.dir = direction.value
      opts.pad = f32(pad)
      opts.gap = f32(gap)
      if height
        opts.height.kind = 2 # CUI_SIZE_FIXED
        opts.height.value = height.to_f32
      end
      opts.wrap = 1_u8 if wrap
      if background_color
        opts.bg = background_color
        opts.radius = radius if radius
      end
      if grow
        opts.width.kind = 1 # CUI_SIZE_GROW
        opts.width.value = 1.0_f32
      end
      opts.align = align
      opts.pad_x = f32(pad_x) if pad_x
      opts.pad_y = f32(pad_y) if pad_y
      opts.pad_left = f32(pad_left) if pad_left
      opts.pad_right = f32(pad_right) if pad_right
      opts.pad_top = f32(pad_top) if pad_top
      opts.pad_bottom = f32(pad_bottom) if pad_bottom
      LibCui.box_begin(@ui, pointerof(opts))
      begin
        yield self
      ensure
        LibCui.box_end(@ui)
      end
    end
  end
end

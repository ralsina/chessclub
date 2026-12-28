require "box"

# An embedded terminal: libvterm (the vt parser neovim embeds) fed by a
# child process over a pseudo-tty, exposing the screen as cells so a frame
# can draw them. Local commands run in the pty; remote ones would come
# through `ssh -t`, same bytes, same widget.
@[Link("vterm")]
lib LibVTerm
  type VTerm = Void*
  type VTermScreen = Void*
  type VTermState = Void*

  VTERM_MAX_CHARS_PER_CELL = 6

  # VTermColor is a tagged union over 4 bytes: rgb is (type, red, green,
  # blue), indexed is (type, idx). In this struct: rgb reads as (type, r,
  # g, b); an indexed color's index sits in `r`.
  struct Color
    type_ : UInt8
    r : UInt8
    g : UInt8
    b : UInt8
  end

  VTERM_COLOR_INDEXED    = 0x01
  VTERM_COLOR_DEFAULT_FG = 0x02
  VTERM_COLOR_DEFAULT_BG = 0x04

  # The C side is a bitfield struct on an unsigned int; the bits, least
  # significant first, are bold, underline, italic, blink, reverse,
  # conceal, strike, font, dwl, dhl, small, baseline.
  struct CellAttrs
    raw : UInt32
  end

  struct Pos
    row : LibC::Int
    col : LibC::Int
  end

  struct Cell
    chars : UInt32[VTERM_MAX_CHARS_PER_CELL]
    width : LibC::Char
    attrs : CellAttrs
    fg : Color
    bg : Color
  end

  alias Modifier = LibC::UInt
  alias Key = LibC::Int

  VTERM_MOD_SHIFT = 0x01
  VTERM_MOD_ALT   = 0x02
  VTERM_MOD_CTRL  = 0x04

  VTERM_KEY_NONE       =   0
  VTERM_KEY_ENTER      =   1
  VTERM_KEY_TAB        =   2
  VTERM_KEY_BACKSPACE  =   3
  VTERM_KEY_ESCAPE     =   4
  VTERM_KEY_UP         =   5
  VTERM_KEY_DOWN       =   6
  VTERM_KEY_LEFT       =   7
  VTERM_KEY_RIGHT      =   8
  VTERM_KEY_INS        =   9
  VTERM_KEY_DEL        =  10
  VTERM_KEY_HOME       =  11
  VTERM_KEY_END        =  12
  VTERM_KEY_PAGEUP     =  13
  VTERM_KEY_PAGEDOWN   =  14
  VTERM_KEY_FUNCTION_0 = 256

  alias OutputCallback = (LibC::Char*, LibC::SizeT, Void* -> Void)
  alias PushlineCallback = (LibC::Int, Cell*, Void* -> LibC::Int)
  alias PoplineCallback = (LibC::Int, Cell*, Void* -> LibC::Int)

  struct ScreenCallbacks
    damage : Void*
    moverect : Void*
    movecursor : Void*
    settermprop : Void*
    bell : Void*
    resize : Void*
    sb_pushline : PushlineCallback
    sb_popline : PoplineCallback
    sb_clear : Void*
  end

  fun vterm_new(rows : LibC::Int, cols : LibC::Int) : VTerm
  fun vterm_free(vt : VTerm)
  fun vterm_set_size(vt : VTerm, rows : LibC::Int, cols : LibC::Int)
  fun vterm_input_write(vt : VTerm, bytes : LibC::Char*, len : LibC::SizeT) : LibC::SizeT
  fun vterm_output_set_callback(vt : VTerm, func : OutputCallback, user : Void*)

  fun vterm_obtain_screen(vt : VTerm) : VTermScreen
  fun vterm_screen_reset(screen : VTermScreen, hard : LibC::Int)
  fun vterm_screen_set_callbacks(screen : VTermScreen, callbacks : ScreenCallbacks*, user : Void*)
  fun vterm_screen_enable_altscreen(screen : VTermScreen, altscreen : LibC::Int)
  fun vterm_screen_get_cell(screen : VTermScreen, pos : Pos, cell : Cell*) : LibC::Int

  fun vterm_obtain_state(vt : VTerm) : VTermState
  fun vterm_state_set_default_colors(state : VTermState, default_fg : Color*, default_bg : Color*)
  fun vterm_state_convert_color_to_rgb(state : VTermState, col : Color*)
  fun vterm_state_get_cursorpos(state : VTermState, cursorpos : Pos*)

  fun vterm_keyboard_unichar(vt : VTerm, c : UInt32, mod : Modifier)
  fun vterm_keyboard_key(vt : VTerm, key : Key, mod : Modifier)
end

# pty: master/slave allocation and size, from the POSIX functions so no
# extra library is needed.
lib LibPty
  struct WinSize
    rows : UInt16
    cols : UInt16
    x : UInt16
    y : UInt16
  end

  fun posix_openpt(flags : LibC::Int) : LibC::Int
  fun grantpt(fd : LibC::Int) : LibC::Int
  fun unlockpt(fd : LibC::Int) : LibC::Int
  fun ptsname_r(fd : LibC::Int, buf : UInt8*, len : LibC::SizeT) : LibC::Int
  fun ioctl(fd : LibC::Int, request : LibC::ULong, ...) : LibC::Int
end

TIOCSWINSZ   = 0x5414u64
PTY_O_RDWR   =         2
PTY_O_NOCTTY =     0o400

module Cui
  # One terminal session: a program on a pty, its output parsed by
  # libvterm, its screen readable cell by cell while the pump fiber keeps
  # the parse current. Keyboard input goes to the pty; its answers come
  # back through the output callback.
  class Terminal
    record Run, text : String, fg : LibVTerm::Color, bg : LibVTerm::Color, bold : Bool, cells : Int32, reverse : Bool

    FONT_MONO = 3

    getter rows : Int32
    getter cols : Int32
    getter scrollback = Array(Array(LibVTerm::Cell)).new
    getter default_fg : LibVTerm::Color
    getter default_bg : LibVTerm::Color

    @callbacks : Pointer(LibVTerm::ScreenCallbacks)
    @sb_pushline : LibVTerm::PushlineCallback
    @sb_popline : LibVTerm::PoplineCallback
    @alive = true

    @vt : LibVTerm::VTerm
    @screen : LibVTerm::VTermScreen
    @state : LibVTerm::VTermState
    @master : IO::FileDescriptor
    @default_fg : LibVTerm::Color
    @default_bg : LibVTerm::Color

    # Spawns *command* (an argv) on a fresh pty. The pty is rows x cols;
    # the child sees those dimensions immediately.
    def initialize(@rows : Int32, @cols : Int32, command : Array(String), env : Hash(String, String)? = nil)
      master_fd = LibPty.posix_openpt(PTY_O_RDWR | PTY_O_NOCTTY)
      raise IO::Error.from_errno("pty") if master_fd < 0
      raise IO::Error.from_errno("pty") if LibPty.grantpt(master_fd) != 0
      raise IO::Error.from_errno("pty") if LibPty.unlockpt(master_fd) != 0
      slave_path = Bytes.new(128)
      raise IO::Error.from_errno("pty") if LibPty.ptsname_r(master_fd, slave_path, slave_path.size) != 0
      slave_fd = LibC.open(String.new(slave_path).to_unsafe, PTY_O_RDWR, 0)
      raise IO::Error.from_errno("pty") if slave_fd < 0
      @master = IO::FileDescriptor.new(master_fd)
      @master.sync = true
      IO::FileDescriptor.set_blocking(@master.fd, false)

      set_pty_size(master_fd, @rows, @cols)
      slave = IO::FileDescriptor.new(slave_fd)
      child_env = {"TERM" => "xterm-256color"}
      env.try { |extra| child_env.merge!(extra) }
      Process.new(command.first, command[1..], env: child_env, input: slave, output: slave, error: slave)
      slave.close

      @vt = LibVTerm.vterm_new(@rows, @cols)
      @screen = LibVTerm.vterm_obtain_screen(@vt)
      @state = LibVTerm.vterm_obtain_state(@vt)

      @default_fg = rgb(0xd0, 0xd0, 0xd0)
      @default_bg = rgb(0x18, 0x18, 0x18)
      LibVTerm.vterm_state_set_default_colors(@state, pointerof(@default_fg), pointerof(@default_bg))

      # All instance vars must be assigned before any reference to `self`:
      # the compiler stops treating later assignments as initialization.
      @callbacks = Pointer(LibVTerm::ScreenCallbacks).malloc(1)
      @callbacks.value.damage = Pointer(Void).null
      @callbacks.value.moverect = Pointer(Void).null
      @callbacks.value.movecursor = Pointer(Void).null
      @callbacks.value.settermprop = Pointer(Void).null
      @callbacks.value.bell = Pointer(Void).null
      @callbacks.value.resize = Pointer(Void).null
      @callbacks.value.sb_clear = Pointer(Void).null
      @sb_pushline = ->(cols : LibC::Int, cells : LibVTerm::Cell*, user : Void*) {
        term = Box(Terminal).unbox(user)
        term.pushline(cols, cells)
        1
      }
      @sb_popline = ->(cols : LibC::Int, cells : LibVTerm::Cell*, user : Void*) {
        term = Box(Terminal).unbox(user)
        term.popline(cols, cells)
      }
      @callbacks.value.sb_pushline = @sb_pushline
      @callbacks.value.sb_popline = @sb_popline

      box = Box.box(self)
      output : LibVTerm::OutputCallback? = ->(s : LibC::Char*, len : LibC::SizeT, user : Void*) {
        term = Box(Terminal).unbox(user)
        term.write_pty(Slice.new(s, len))
      }
      LibVTerm.vterm_output_set_callback(@vt, output, box)
      # The struct and its procs must outlive this method: libvterm keeps
      # the pointer and calls through it while parsing output.
      LibVTerm.vterm_screen_set_callbacks(@screen, @callbacks, box)
      LibVTerm.vterm_screen_enable_altscreen(@screen, 1)
      LibVTerm.vterm_screen_reset(@screen, 1)
    end

    # Starts the fiber that reads the pty into the parser. Call once.
    def pump : Nil
      spawn(name: "terminal-pty") do
        buffer = Bytes.new(65536)
        loop do
          count = @master.read(buffer)
          break if count <= 0 # the child is gone
          LibVTerm.vterm_input_write(@vt, buffer.to_unsafe.as(LibC::Char*), count)
        end
        @alive = false
      rescue IO::Error
        @alive = false # closed under us
      end
    end

    # One non-blocking read of pending pty output into the parser; call
    # this every frame from the draw loop, where a pump fiber would
    # starve (the C event loop blocks the main fiber). Uses LibC.read
    # directly: Crystal's IO#read would suspend the frame fiber on
    # EAGAIN, freezing the whole UI. Returns the bytes fed (0 when
    # nothing was pending), so callers can loop to catch up.
    def drain : Int32
      buffer = Bytes.new(65536)
      count = LibC.read(@master.fd, buffer.to_unsafe.as(Void*), buffer.size)
      if count > 0
        LibVTerm.vterm_input_write(@vt, buffer.to_unsafe.as(LibC::Char*), count)
      elsif count == 0
        @alive = false # EOF: the child is gone
      end
      count > 0 ? count.to_i : 0
    end

    # False once the child closed its side of the pty (exit or detach).
    def alive? : Bool
      @alive
    end

    # Raw bytes to the child, e.g. a typed line with its enter.
    def send(text : String) : Nil
      write_pty(text.to_slice)
    end

    def send_line(text : String) : Nil
      send(text + "\r")
    end

    # Keyboard input in vterm's terms: printable characters and the
    # special keys the widget's key handling maps to.
    def key_unichar(c : UInt32, mod : LibVTerm::Modifier = 0) : Nil
      LibVTerm.vterm_keyboard_unichar(@vt, c, mod)
    end

    def key(key : LibVTerm::Key, mod : LibVTerm::Modifier = 0) : Nil
      LibVTerm.vterm_keyboard_key(@vt, key, mod)
    end

    def resize(rows : Int32, cols : Int32) : Nil
      @rows = rows
      @cols = cols
      LibVTerm.vterm_set_size(@vt, rows, cols)
      LibVTerm.vterm_screen_reset(@screen, 0)
      set_pty_size(@master.fd, rows, cols)
    end

    # The cell at a position, with indexed colors resolved to rgb through
    # the state's palette.
    def cell(row : Int32, col : Int32) : LibVTerm::Cell
      cell = LibVTerm::Cell.new
      pos = LibVTerm::Pos.new
      pos.row = row
      pos.col = col
      LibVTerm.vterm_screen_get_cell(@screen, pos, pointerof(cell))
      fg = cell.fg
      bg = cell.bg
      if fg.type_ & LibVTerm::VTERM_COLOR_INDEXED != 0
        LibVTerm.vterm_state_convert_color_to_rgb(@state, pointerof(fg))
      end
      if bg.type_ & LibVTerm::VTERM_COLOR_INDEXED != 0
        LibVTerm.vterm_state_convert_color_to_rgb(@state, pointerof(bg))
      end
      cell.fg = fg
      cell.bg = bg
      cell
    end

    # Runs of same-style text in a screen row, for rendering one text
    # node per run.
    def row_runs(row : Int32) : Array(Run)
      runs = Array(Run).new
      text = String::Builder.new
      open = false
      run_fg = LibVTerm::Color.new
      run_bg = LibVTerm::Color.new
      run_bold = false
      run_reverse = false
      run_cells = 0
      run_key : {Tuple(UInt8, UInt8, UInt8, UInt8), Tuple(UInt8, UInt8, UInt8, UInt8), UInt32}? = nil
      @cols.times do |col|
        cell = cell(row, col)
        next if cell.width == 0 # the tail of a wide cell: already rendered
        key = {style_key(cell.fg), style_key(cell.bg), cell.attrs.raw & 33}
        if run_key != key
          runs << Run.new(text.to_s, run_fg, run_bg, run_bold, run_cells, run_reverse) if open && !text.empty?
          run_key = key
          run_fg = cell.fg
          run_bg = cell.bg
          run_bold = (cell.attrs.raw & 1) != 0
          run_reverse = (cell.attrs.raw & 32) != 0
          run_cells = 0
          open = true
          text = String::Builder.new
        end
        run_cells += cell.width.to_i
        text << decode(cell.chars)
      end
      runs << Run.new(text.to_s, run_fg, run_bg, run_bold, run_cells, run_reverse) if open && !text.empty?
      runs
    end

    # Cursor position as {row, col}, from the parser's state.
    def cursor : {Int32, Int32}
      pos = LibVTerm::Pos.new
      LibVTerm.vterm_state_get_cursorpos(@state, pointerof(pos))
      {pos.row, pos.col}
    end

    protected def write_pty(slice : Slice(UInt8)) : Nil
      @master.write(slice)
    rescue IO::Error
      # child gone; the pump notices on its next read
    end

    protected def pushline(cols : Int32, cells : LibVTerm::Cell*) : Nil
      line = Array(LibVTerm::Cell).new(cols)
      cols.times do |index|
        cell = cells[index]
        break if cell.width == 0
        line << cell
      end
      @scrollback << line
      @scrollback.shift if @scrollback.size > 10_000
    end

    # libvterm pops lines back (e.g. restoring the screen it saved when an
    # app entered the alternate screen). 1 means a line was provided.
    protected def popline(cols : Int32, cells : LibVTerm::Cell*) : Int32
      line = @scrollback.pop?
      return 0 unless line
      blank = LibVTerm::Cell.new
      cols.times do |index|
        cells[index] = index < line.size ? line[index] : blank
      end
      1
    end

    # The scrollback as plain strings, for display or tests. Cells keep
    # their colors; this is the lossy view.
    def scrollback_text : Array(String)
      @scrollback.map do |line|
        text = String::Builder.new
        line.each do |cell|
          break if cell.width == 0
          text << decode(cell.chars)
        end
        text.to_s
      end
    end

    private def set_pty_size(fd : Int32, rows : Int32, cols : Int32) : Nil
      size = LibPty::WinSize.new
      size.rows = rows.to_u16
      size.cols = cols.to_u16
      size.x = 0
      size.y = 0
      LibPty.ioctl(fd, TIOCSWINSZ, pointerof(size))
    end

    private def rgb(r : Int, g : Int, b : Int) : LibVTerm::Color
      color = LibVTerm::Color.new
      color.type_ = 0 # VTERM_COLOR_RGB
      color.r = r.to_u8
      color.g = g.to_u8
      color.b = b.to_u8
      color
    end

    private def style_key(color : LibVTerm::Color) : {UInt8, UInt8, UInt8, UInt8}
      {color.type_, color.r, color.g, color.b}
    end

    private def decode(chars : UInt32[6]) : String
      text = String::Builder.new
      6.times do |index|
        break if chars[index] == 0
        text << chars[index].unsafe_chr
      end
      text.to_s
    end
  end

  # A terminal as a CUI widget: one focusable canvas per Terminal. Click
  # gives it keyboard focus; typed characters and special keys go to the
  # child process, so full-screen programs (ssh, zellij, claude, editors)
  # work inside it.
  class TerminalView
    FONT_SIZE = 13.0_f32

    @cell_w = 8.0_f32
    @cell_h = 18.0_f32
    @cell_pad_y = 0.0_f32
    @cells_measured = false

    def initialize(@terminal : Terminal, @id : String = "terminal")
    end

    # Draw and handle input for this frame; call from the app's frame block.
    def frame(screen : Frame, width : LibCui::Size, height : LibCui::Size) : Nil
      ui = screen.ui
      measure_cells(ui) unless @cells_measured
      box = Box.box(self)
      paint : LibCui::PaintFn = ->(ui_ptr : Void*, rect : LibCui::Rect, user : Void*) {
        view = Box(TerminalView).unbox(user)
        view.paint(ui_ptr, rect)
      }
      opts = LibCui::CanvasOpts.new
      opts.focusable = 1_u8
      opts.component_input = 1_u8
      result = LibCui.canvas_ex(ui, @id, width, height, paint, box, 0, pointerof(opts))
      LibCui.request_component_focus(ui, LibCui.make_id(ui, @id)) if result.clicked != 0
      fit_to(result.rect)
      handle_input(ui, result) if LibCui.focused_id(ui) == LibCui.make_id(ui, @id)
    end

    private def measure_cells(ui : Void*) : Nil
      metrics = LibCui.measure_text(ui, Terminal::FONT_MONO, FONT_SIZE, "M", 1)
      return if metrics.width <= 0 || metrics.height <= 0
      @cell_w = metrics.width
      @cell_h = metrics.height.ceil
      @cell_pad_y = (@cell_h - (metrics.ascent + metrics.descent)) * 0.5_f32
      @cell_pad_y = 0.0_f32 if @cell_pad_y < 0
      @cells_measured = true
    end

    private def fit_to(rect : LibCui::Rect) : Nil
      return if rect.w <= 0 || rect.h <= 0
      cols = (rect.w / @cell_w).floor.to_i
      rows = (rect.h / @cell_h).floor.to_i
      if rows > 0 && cols > 0 && (rows != @terminal.rows || cols != @terminal.cols)
        @terminal.resize(rows, cols)
      end
    end

    private def handle_input(ui : Void*, result : LibCui::CanvasResult) : Nil
      mods = LibCui.key_mods(ui)
      vmods = vterm_mods(mods)
      a_key = LibCui::Key::A.value
      keys = {
        {LibCui::Key::Enter, LibVTerm::VTERM_KEY_ENTER},
        {LibCui::Key::Tab, LibVTerm::VTERM_KEY_TAB},
        {LibCui::Key::Backspace, LibVTerm::VTERM_KEY_BACKSPACE},
        {LibCui::Key::Delete, LibVTerm::VTERM_KEY_DEL},
        {LibCui::Key::Escape, LibVTerm::VTERM_KEY_ESCAPE},
        {LibCui::Key::Left, LibVTerm::VTERM_KEY_LEFT},
        {LibCui::Key::Right, LibVTerm::VTERM_KEY_RIGHT},
        {LibCui::Key::Up, LibVTerm::VTERM_KEY_UP},
        {LibCui::Key::Down, LibVTerm::VTERM_KEY_DOWN},
        {LibCui::Key::Home, LibVTerm::VTERM_KEY_HOME},
        {LibCui::Key::KeyEnd, LibVTerm::VTERM_KEY_END},
        {LibCui::Key::PageUp, LibVTerm::VTERM_KEY_PAGEUP},
        {LibCui::Key::PageDown, LibVTerm::VTERM_KEY_PAGEDOWN},
      }
      keys.each do |cui_key, vterm_key|
        @terminal.key(vterm_key, vmods) if LibCui.key_pressed(ui, cui_key) != 0
      end
      26.times do |index|
        if LibCui.key_pressed(ui, LibCui::Key.new(a_key + index)) != 0
          ch = ('a'.ord + index)
          ch = ch - 32 if mods & LibCui::MOD_SHIFT != 0 && (mods & (LibCui::MOD_CTRL | LibCui::MOD_ALT)) == 0
          if (mods & (LibCui::MOD_CTRL | LibCui::MOD_ALT)) == 0
            @terminal.send(ch.chr.to_s)
          else
            @terminal.key_unichar(ch.to_u32, vmods & (LibVTerm::VTERM_MOD_CTRL | LibVTerm::VTERM_MOD_ALT))
          end
        end
      end
    end

    protected def paint(ui : Void*, rect : LibCui::Rect) : Nil
      corners = LibCui::Corners.new
      default_bg = to_cui_color(@terminal.default_bg, 255)
      area = LibCui::Rect.new
      area.x = rect.x
      area.y = rect.y
      area.w = rect.w
      area.h = rect.h
      LibCui.draw_rect(ui, area, corners, default_bg)
      @terminal.rows.times do |row|
        y = rect.y + row * @cell_h
        x = rect.x
        @terminal.row_runs(row).each do |run|
          run_w = run.cells * @cell_w
          fg = run.fg
          bg = run.bg
          if run.reverse
            fg, bg = bg, fg
          end
          unless default?(bg)
            cell_rect = LibCui::Rect.new
            cell_rect.x = x
            cell_rect.y = y
            cell_rect.w = run_w
            cell_rect.h = @cell_h
            LibCui.draw_rect(ui, cell_rect, corners, to_cui_color(bg, 255))
          end
          pos = LibCui::Vec2.new
          pos.x = x
          pos.y = y + @cell_pad_y
          LibCui.draw_text(ui, Terminal::FONT_MONO, FONT_SIZE, pos, to_cui_color(fg, 255), run.text, run.text.bytesize)
          x += run_w
        end
      end
      cursor_row, cursor_col = @terminal.cursor
      cursor_rect = LibCui::Rect.new
      cursor_rect.x = rect.x + cursor_col * @cell_w
      cursor_rect.y = rect.y + cursor_row * @cell_h
      cursor_rect.w = @cell_w
      cursor_rect.h = @cell_h
      LibCui.draw_rect(ui, cursor_rect, corners, to_cui_color(@terminal.default_fg, 90))
    end

    private def default?(color : LibVTerm::Color) : Bool
      color.type_ & (LibVTerm::VTERM_COLOR_DEFAULT_FG | LibVTerm::VTERM_COLOR_DEFAULT_BG) != 0
    end

    private def to_cui_color(color : LibVTerm::Color, alpha : UInt8) : LibCui::Color
      result = LibCui::Color.new
      result.r = color.r
      result.g = color.g
      result.b = color.b
      result.a = alpha
      result
    end

    private def vterm_mods(mods : Int32) : LibVTerm::Modifier
      result = 0.to_u32
      result |= LibVTerm::VTERM_MOD_SHIFT if mods & LibCui::MOD_SHIFT != 0
      result |= LibVTerm::VTERM_MOD_ALT if mods & LibCui::MOD_ALT != 0
      result |= LibVTerm::VTERM_MOD_CTRL if mods & LibCui::MOD_CTRL != 0
      result
    end
  end
end

module Cui
  # A CUI application: a native window and the frame loop.
  #
  # CUI is immediate mode - the block passed to `run` describes the whole
  # screen every frame, and all state lives in your own variables.
  #
  # ```
  # Cui::App.run(title: "Todo", width: 420, height: 300) do |screen|
  #   screen.column(pad: 32, gap: 16) do
  #     screen.heading("Hello", 2)
  #     clicked = screen.button("Open...")
  #   end
  # end
  # ```
  class App
    @title : String
    @handle : Pointer(Void)
    @screen : Frame

    def initialize(title : String = "CUI app", width : Int32 = 1080, height : Int32 = 720,
                   min_width : Int32 = 360, min_height : Int32 = 280,
                   hidden : Bool = false, continuous : Bool = false,
                   theme : LibCui::ThemeMode = LibCui::ThemeMode::Light,
                   accent : LibCui::Accent = LibCui::Accent::Neutral,
                   renderer : LibCui::Renderer? = nil)
      @title = title
      desc = LibCui::AppDesc.new
      desc.title = @title
      desc.width = width
      desc.height = height
      desc.min_width = min_width
      desc.min_height = min_height
      desc.hidden = hidden ? 1_u8 : 0_u8
      desc.continuous = continuous ? 1_u8 : 0_u8
      desc.theme = theme.value
      desc.accent = accent.value
      desc.renderer = (renderer || self.class.default_renderer).value
      @handle = LibCui.app_create(pointerof(desc))
      raise Error.new("cui_app_create failed (see stderr for details)") if @handle.null?
      @screen = Frame.new(LibCui.app_ui(@handle))
    end

    # Default to software: on Linux X11 (including XWayland) CUI's GLX path
    # presents old-size builds on resize and swaps full frames every frame,
    # which visibly glitches. CUI_RENDERER=opengl / auto / gpu opts back into
    # CUI's own selection. CUI_RENDERER=software also forces software.
    def self.default_renderer : LibCui::Renderer
      case ENV["CUI_RENDERER"]?
      when nil, "", "software" then LibCui::Renderer::Software
      else                          LibCui::Renderer::Auto
      end
    end

    getter handle : Pointer(Void)

    getter screen : Frame

    # Runs one frame: pumps events, presents the previous frame, and then
    # describes the next screen through the block. Returns false once the
    # window has closed, at which point no more frames should be pumped.
    def tick(& : Frame ->) : Bool
      if LibCui.app_frame(@handle) != 0
        yield @screen
        true
      else
        false
      end
    end

    # Runs the window until it is closed, describing the screen once per frame
    # by yielding a `Frame`.
    def run(& : Frame ->)
      while tick { |screen| yield screen }
      end
    end

    # `new`, `run` (whole lifetime) and destroy in one go; mirrors the C
    # example layout of create -> frame loop -> destroy.
    def self.run(title : String = "CUI app", width : Int32 = 1080, height : Int32 = 720,
                 continuous : Bool = false, &)
      app = new(title: title, width: width, height: height, continuous: continuous)
      begin
        app.run { |screen| yield screen }
      ensure
        app.close
      end
    end

    def close : Nil
      return if @handle.null?
      LibCui.app_destroy(@handle)
      @handle = Pointer(Void).null
    end

    # Ends the frame loop after the current frame: the next call to #run or
    # #tick returns/answers false.
    def quit : Nil
      LibCui.app_quit(@handle)
    end

    # "x11", "win32", "cocoa", ... — which platform backend drives the window.
    def backend : String
      String.new(LibCui.app_backend(@handle))
    end

    # True when drawing with the software renderer (no usable OpenGL).
    def software? : Bool
      LibCui.app_is_software(@handle) != 0
    end

    # Opens a URL in the system browser.
    def self.open_url(url : String) : Bool
      LibCui.app_open_url(url) != 0
    end
  end

  class Error < Exception
  end
end

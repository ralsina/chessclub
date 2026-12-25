require "./cui"

module Chessclub
  # The app's typefaces, embedded and put in CUI's font roles the first
  # time a frame is drawn: Inter speaks everywhere, Fraunces takes the
  # headings, IBM Plex Mono keeps the data columns honest. All three
  # are OFL and ride in the binary, so every install looks the same.
  #
  # The files are latin subsets and miss the chess marks and arrows, so
  # after each role swap the built-in font it replaced stays on the
  # fallback chain — ✓, ★ and ← come from there as they always have.
  module Fonts
    INTER_REGULAR  = {{ read_file("#{__DIR__}/../assets/fonts/Inter-Regular.ttf") }}
    INTER_MEDIUM   = {{ read_file("#{__DIR__}/../assets/fonts/Inter-Medium.ttf") }}
    DISPLAY_MEDIUM = {{ read_file("#{__DIR__}/../assets/fonts/Fraunces-SemiBold.ttf") }}
    MONO_REGULAR   = {{ read_file("#{__DIR__}/../assets/fonts/IBMPlexMono-Regular.ttf") }}
    MONO_MEDIUM    = {{ read_file("#{__DIR__}/../assets/fonts/IBMPlexMono-Medium.ttf") }}

    # The app's name in the display face, a touch larger than a level-3
    # heading: a serif reads smaller than Inter at the same size.
    TITLE_SIZE = 19

    @@installed : Bool = false

    # CUI's headings only reach for the display role at 26pt and up, and
    # ours are 17, so the title asks for the role itself.
    def self.title(screen : Cui::Frame, text : String) : Nil
      screen.text(text, size: TITLE_SIZE, font: LibCui::Font::Display)
    end

    # Whether the roles have been swapped yet, for the spec suite.
    def self.installed? : Bool
      @@installed
    end

    # Runs once per process: the roles live on CUI's shared context.
    def self.install_once(screen : Cui::Frame) : Nil
      return if @@installed
      @@installed = true

      body = screen.load_font_memory(INTER_REGULAR.to_slice)
      medium = screen.load_font_memory(INTER_MEDIUM.to_slice)
      display = screen.load_font_memory(DISPLAY_MEDIUM.to_slice)
      mono = screen.load_font_memory(MONO_REGULAR.to_slice)

      screen.set_font_role(LibCui::Font::Body, body)
      screen.set_font_role(LibCui::Font::Medium, medium)
      screen.set_font_role(LibCui::Font::Display, display)
      screen.set_font_role(LibCui::Font::Mono, mono)
      [body, medium, display, mono].each do |font|
        # The role constants still name the built-in fonts they replaced.
        screen.add_font_fallback(font, LibCui::Font::Body)
        screen.add_font_fallback(font, LibCui::Font::Icons)
      end
    end
  end
end

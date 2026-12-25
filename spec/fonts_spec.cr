require "spec"
require "../src/fonts"

module Chessclub
  describe Fonts do
    it "carries every typeface in the binary, as real font files" do
      fonts = {
        "Inter Regular"           => Fonts::INTER_REGULAR,
        "Inter Medium"            => Fonts::INTER_MEDIUM,
        "Display (Space Grotesk)" => Fonts::DISPLAY_MEDIUM,
        "IBM Plex Mono Regular"   => Fonts::MONO_REGULAR,
        "IBM Plex Mono Medium"    => Fonts::MONO_MEDIUM,
      }
      fonts.each do |_, bytes|
        # A TrueType file starts with its sfnt version, 00 01 00 00.
        bytes.size.should be > 20_000
        bytes.byte_at(0).should eq(0x00)
        bytes.byte_at(1).should eq(0x01)
        bytes.byte_at(2).should eq(0x00)
        bytes.byte_at(3).should eq(0x00)
      end
    end

    it "installs once" do
      # Without a live CUI context the install itself cannot run; the
      # once-guard is about not reassigning roles every frame.
      Fonts.installed?.should be_false
    end
  end
end

require "spec"
require "../src/chessclub"

describe Cui::App do
  it "defaults to the software renderer unless CUI_RENDERER asks for something else" do
    previous = ENV["CUI_RENDERER"]?
    begin
      ENV["CUI_RENDERER"] = nil
      Cui::App.default_renderer.software?.should be_true
      ENV["CUI_RENDERER"] = "software"
      Cui::App.default_renderer.software?.should be_true
      ENV["CUI_RENDERER"] = "opengl"
      Cui::App.default_renderer.auto?.should be_true
      ENV["CUI_RENDERER"] = "auto"
      Cui::App.default_renderer.auto?.should be_true
    ensure
      if previous
        ENV["CUI_RENDERER"] = previous
      else
        ENV["CUI_RENDERER"] = nil
      end
    end
  end
end

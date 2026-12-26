require "spec"
require "yaml"
require "../src/settings"

module Chessclub
  describe SettingsScreen do
    it "merges the settings into the config file, keeping other keys" do
      sandbox = File.join("/tmp", "chessclub-spec-#{Random.new.hex(6)}")
      Dir.mkdir_p(File.join(sandbox, "chessclub"))
      File.write(File.join(sandbox, "chessclub", "config.yml"), "user: ralsina\nsource: chesscom\nsome_future_key: 7\n")
      ENV["XDG_CONFIG_HOME"] = sandbox

      begin
        values = SettingsScreen::Values.new(
          user: "ralsina_lichess", source: "lichess", depth: 14,
          pieces_name: "staunty", provider: "openai",
          base_url: "https://api.z.ai/api/coding/paas/v4",
          model: "glm-5.3-flash", api_key: "k", language: "es", warmup: "off")
        SettingsScreen.save_config(values)

        data = YAML.parse(File.read(File.join(sandbox, "chessclub", "config.yml")))
        data["user"].as_s.should eq("ralsina_lichess")
        data["source"].as_s.should eq("lichess")
        data["depth"].as_s.should eq("14")
        data["llm-model"].as_s.should eq("glm-5.3-flash")
        data["lang"].as_s.should eq("es")
        data["warmup"].as_s.should eq("off")
        # A value the screen does not own keeps its type: a plain number
        # here used to raise a TypeCastError on Save.
        data["some_future_key"]?.try(&.as_i).should eq(7)
      ensure
        ENV["XDG_CONFIG_HOME"] = nil
        system("rm -rf #{sandbox.inspect}")
      end
    end
  end
end

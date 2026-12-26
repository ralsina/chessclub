require "spec"
require "../src/preheat"
require "./trends_spec"

module Chessclub
  describe "Preheat.run" do
    it "judges the games and says so, then finds them all in the cache" do
      python = Process.find_executable("python3") || Process.find_executable("python")
      pending! "needs python for the fake engine" unless python
      sandbox = File.join(Dir.tempdir, "chessclub-preheat-#{Random::Secure.hex(4)}")
      Dir.mkdir_p(sandbox)
      ENV["XDG_CACHE_HOME"] = sandbox
      ENV["CHESSCLUB_STOCKFISH"] = "#{python} #{File.join(__DIR__, "fake_engine.py")}"

      begin
        output = IO::Memory.new
        code = Preheat.run(TrendFixtures.batch_summaries, "ralsina", "auto", 10, output)
        code.should eq(0)
        text = output.to_s
        text.should contain("judging game 1 of 2")
        text.should contain("done: 2 judged, 0 already in the cache")

        again = IO::Memory.new
        code = Preheat.run(TrendFixtures.batch_summaries, "ralsina", "auto", 10, again)
        code.should eq(0)
        again.to_s.should contain("done: 0 judged, 2 already in the cache")
      ensure
        ENV["XDG_CACHE_HOME"] = nil
        ENV["CHESSCLUB_STOCKFISH"] = nil
        system("rm -rf #{sandbox.inspect}")
      end
    end
  end
end

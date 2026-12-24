require "spec"
require "../src/cache"

module Chessclub
  SCHOLARS = "1. e4 e5 2. Nf3 Nc6 1-0"

  describe AnalysisCache do
    it "round-trips a summary and comments" do
      key = "test-#{Random.new.hex(8)}"
      begin
        AnalysisCache.load(key).should be_nil
        AnalysisCache.save(key, "a rollercoaster", {1 => "solid start", 2 => "the mirror reply"})
        cached = AnalysisCache.load(key).should_not be_nil
        cached.summary.should eq("a rollercoaster")
        cached.comments[1]?.should eq("solid start")
        cached.comments[2]?.should eq("the mirror reply")
      ensure
        File.delete(File.join(AnalysisCache.dir, "#{key}.json"))
      end
    end

    it "reads nothing from a broken entry" do
      key = "broken-#{Random.new.hex(8)}"
      begin
        Dir.mkdir_p(AnalysisCache.dir)
        File.write(File.join(AnalysisCache.dir, "#{key}.json"), "{not json")
        AnalysisCache.load(key).should be_nil
      ensure
        File.delete(File.join(AnalysisCache.dir, "#{key}.json"))
      end
    end

    it "keys reviews by model, game and depth" do
      game = Game.load(SCHOLARS)
      a = AnalysisCache.key("m1", "http://x", game, 10)
      a.should eq(AnalysisCache.key("m1", "http://x", game, 10))
      AnalysisCache.key("m2", "http://x", game, 10).should_not eq(a)
      AnalysisCache.key("m1", "http://y", game, 10).should_not eq(a)
      AnalysisCache.key("m1", "http://x", game, 12).should_not eq(a)

      moves_game = Game.load("1. e4 e5 1-0")
      AnalysisCache.key("m1", "http://x", moves_game, 10).should_not eq(a)
    end
  end
end

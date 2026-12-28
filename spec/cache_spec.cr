require "spec"
require "../src/cache"
require "../src/engine"

module Chessclub
  SCHOLARS = "1. e4 e5 2. Nf3 Nc6 1-0"

  describe VerdictsCache do
    it "keys on engine, depth and the game's moves" do
      game = Game.load("1. e4 e5 1-0")
      a = VerdictsCache.key("stockfish-1", 8, game)
      a.should eq(VerdictsCache.key("stockfish-1", 8, game))
      VerdictsCache.key("stockfish-1", 10, game).should_not eq(a)
      VerdictsCache.key("faile-builtin-v1", 8, game).should_not eq(a)
      moved = Game.load("1. e4 e5 2. Nf3 1-0")
      VerdictsCache.key("stockfish-1", 8, moved).should_not eq(a)
    end

    it "round-trips verdicts, rebuilding the best moves" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 1-0")
      line = Line.new("e7e5", ["e7e5"], Score.new(30), 12)
      # Every position of the game: plies 0 through 4. The verdict at
      # ply 1 is the position after 1.e4, so its best move is Black's.
      position = Position.new(game.start_fen)
      position.play(position.from_uci("e2e4") || raise "e4 is legal")
      best = position.from_uci("e7e5") || raise "e5 is legal"
      verdicts = {
        0 => Verdict.new(0, Score.new(20), nil, nil, [line]),
        1 => Verdict.new(1, Score.new(25), best, "e5", [line]),
        2 => Verdict.new(2, Score.new(22), nil, nil, [line]),
        3 => Verdict.new(3, Score.new(18), nil, nil, [line]),
        4 => Verdict.new(4, Score.mate(-3), nil, nil, [] of Line),
      }
      key = "test-#{Random.new.hex(8)}"
      begin
        VerdictsCache.load(key, game).should be_nil
        VerdictsCache.save(key, verdicts)
        cached = VerdictsCache.load(key, game) || raise "the entry was written"

        cached.size.should eq(5)
        cached[0].score.should eq(Score.new(20))
        cached[1].best_san.should eq("e5")
        # The best move came back as the move itself, on the right
        # position: after 1.e4, e7e5 is still legal.
        after_e4 = Position.new(game.start_fen)
        after_e4.play(after_e4.from_uci("e2e4") || raise "e4 is legal")
        cached[1].best.should eq(after_e4.from_uci("e7e5"))
        cached[1].alternatives.first.score.should eq(Score.new(30))
        cached[4].score.should eq(Score.mate(-3))
      ensure
        File.delete(File.join(VerdictsCache.dir, "#{key}.json"))
      end
    end

    it "refuses entries that do not cover the whole game" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 1-0")
      verdicts = {
        0 => Verdict.new(0, Score.new(20), nil, nil, [] of Line),
        1 => Verdict.new(1, Score.new(25), nil, nil, [] of Line),
      }
      key = "short-#{Random.new.hex(8)}"
      begin
        VerdictsCache.save(key, verdicts)
        VerdictsCache.load(key, game).should be_nil
      ensure
        File.delete(File.join(VerdictsCache.dir, "#{key}.json"))
      end
    end

    it "reads nothing from a broken entry" do
      key = "broken-#{Random.new.hex(8)}"
      begin
        Dir.mkdir_p(VerdictsCache.dir)
        File.write(File.join(VerdictsCache.dir, "#{key}.json"), "{nope")
        VerdictsCache.load(key, Game.load("1. e4 1-0")).should be_nil
      ensure
        File.delete(File.join(VerdictsCache.dir, "#{key}.json"))
      end
    end
  end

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

    it "keys a review per player: an anonymous answer never shadows theirs" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 3. Bb5 *")
      mine = AnalysisCache.key("m", "u", game, 10, "en", "ralsina")
      theirs = AnalysisCache.key("m", "u", game, 10, "en", "NickPrestige")
      anon = AnalysisCache.key("m", "u", game, 10, "en", "")
      [mine, theirs, anon].uniq.size.should eq(3)
      # The player's name is compared as written: the version bump keeps
      # old, anonymous keys from matching new ones.
      AnalysisCache.key("m", "u", game, 10, "en", "ralsina").should eq(mine)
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

module Chessclub
  describe "atomic cache writes (#39)" do
    it "leaves no temp files behind and round-trips entries cleanly" do
      key = "atomic-#{Random.new.hex(8)}"
      path = File.join(VerdictsCache.dir, "#{key}.json")
      begin
        # Full-coverage key for a single-position game (only start position rated)
        g0 = Game.load("*")
        v0 = {0 => Verdict.new(0, Score.new(15), nil, nil, [] of Line)}
        VerdictsCache.save(key, v0)
        File.file?(path).should be_true
        leftovers = Dir.glob(File.join(VerdictsCache.dir, "#{key}.json.tmp*"))
        leftovers.should be_empty
        VerdictsCache.load(key, g0).should_not be_nil
      ensure
        File.delete?(path)
      end
    end

    it "cleans its temp file when the write fails" do
      bad_dir = File.join(Dir.tempdir, "nonexistent_cache_dir_#{Process.pid}_#{rand(99999)}")
      target = File.join(bad_dir, "entry.json")
      expect_raises(Exception) { CacheIO.write(target, "{}") }
      File.file?(target).should be_false
      File.file?("#{target}.tmp.#{Process.pid}").should be_false
    end
  end
end

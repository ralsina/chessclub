require "spec"
require "file_utils"
require "../src/chessclub"

module Chessclub
  class CloseTrackingEngine < EngineBase
    getter? closed = false

    def evaluate(fen : String, depth : Int32) : Nil
    end

    def poll : Evaluation?
      nil
    end

    def close : Nil
      @closed = true
    end

    def name : String
      "tracker"
    end

    def max_depth : Int32
      8
    end

    def fingerprint : String
      "tracker-v1"
    end
  end

  class CoachPanel
    def copy_buffer_for_test(text : String) : Bytes
      self.copy_source = -> : String? { text }
      fill_copy_buffer
      @copy_buffer
    end
  end

  class Window
    def test_engine : EngineBase?
      @engine
    end

    def test_engine_note : String?
      @engine_note
    end

    def test_verdict_count : Int32
      @verdicts.size
    end
  end

  class PracticeScreen
    def test_set_engine(engine : EngineBase?) : Nil
      @engine = engine
      @thinking = true
      @bar_pending = true
    end

    def test_engine_released? : Bool
      @engine.nil? && !@bar_pending
    end
  end

  describe "UI / handoff bugfix regressions" do
    it "keeps the last character and a NUL terminator in the copy buffer (#40)" do
      panel = CoachPanel.new(nil)
      [16_383, 16_384, 16_385].each do |size|
        # Exact byte size ending in a two-byte UTF-8 character:
        text = "a" * (size - 2) + "é"
        buf = panel.copy_buffer_for_test(text)
        buf[text.bytesize].should eq(0_u8)
        String.new(buf[0, text.bytesize]).should eq(text)
      end
    end

    it "opens a cached review without spawning an engine process (#38)" do
      old = ENV["CHESSCLUB_STOCKFISH"]?
      # If any engine process were spawned it would die at once and record an engine error.
      ENV["CHESSCLUB_STOCKFISH"] = "false"
      game = Game.load("1. e4 e5 2. Nf3 Nc6 1-0")
      identity = Trends::Identity.of("stockfish") || raise "stockfish identity"
      key = VerdictsCache.key(identity.fingerprint, 8, game)
      path = File.join(VerdictsCache.dir, "#{key}.json")
      verdicts = (0..game.size).to_h { |ply| {ply, Verdict.new(ply, Score.new(20), nil, nil, [] of Line)} }

      VerdictsCache.save(key, verdicts)
      window = nil
      begin
        w = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 8, nil, user: "u", engine: "stockfish")
        window = w
        w.test_engine.should be_nil
        w.test_engine_note.should be_nil
        w.test_verdict_count.should eq(game.size + 1)
      ensure
        window.try(&.close)
        File.delete?(path)
        ENV["CHESSCLUB_STOCKFISH"] = old
      end
    end

    it "releases the practice engine on handoff without losing the game (#34)" do
      sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "faile", "ralsina", seed: 1)
      eng = CloseTrackingEngine.new
      sut.test_set_engine(eng)
      sut.release_engine
      eng.closed?.should be_true
      sut.test_engine_released?.should be_true
      sut.waiting?.should be_false
      sut.game.moves.should be_empty
    end
  end
end

module Chessclub
  class FailingBranchEngine < CloseTrackingEngine
    def evaluate(fen : String, depth : Int32) : Nil
      raise Engine::Error.new("branch engine gone")
    end
  end

  class Window
    def test_branch_failure(engine : EngineBase) : Nil
      @branch = Game.load("1. e4 e5 1-0")
      @branch_at = 0
      @branch_engine = engine
      start_branch_eval
    end

    def test_branch_state : {Bool, String?, String?}
      {!@branch.nil?, @branch_note, @engine_note}
    end

    def test_end_branch : Nil
      end_what_if
    end
  end

  class Picker
    def test_seed_games(games : Array(Summary)) : Nil
      @games = games
      @facts = [] of Facts
    end

    def test_take_in : Nil
      take_in
    end

    def test_depth : Int32
      @depth
    end

    def test_pieces_name : String
      @pieces.name
    end

    def test_facts_count : Int32
      @facts.size
    end
  end

  class Shell
    def test_piece_set : PieceSet
      @pieces
    end

    def test_set_pieces_name(name : String) : Nil
      @pieces_name = name
    end

    def test_swap_piece_set(set : PieceSet) : Nil
      values = SettingsScreen::Values.new(
        user: @user, source: @source, depth: @depth, pieces_name: set.name,
        provider: "openai", base_url: "", model: "", api_key: "", language: "en", warmup: "off")
      apply_settings(values)
    end

    def test_picker : Picker?
      @picker
    end

    def test_depth : Int32
      @depth
    end
  end

  describe "branch failure and settings sync regressions" do
    it "keeps main engine note and branch open on a branch engine failure (#43)" do
      old = ENV["CHESSCLUB_STOCKFISH"]?
      ENV["CHESSCLUB_STOCKFISH"] = "false"
      game = Game.load("1. e4 e5 2. Nf3 Nc6 1-0")
      identity = Trends::Identity.of("stockfish") || raise "identity"
      key = VerdictsCache.key(identity.fingerprint, 8, game)
      path = File.join(VerdictsCache.dir, "#{key}.json")
      verdicts = (0..game.size).to_h { |ply| {ply, Verdict.new(ply, Score.new(20), nil, nil, [] of Line)} }
      VerdictsCache.save(key, verdicts)

      window = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 8, nil, user: "u", engine: "stockfish")
      begin
        window.test_engine_note.should be_nil
        window.test_branch_failure(FailingBranchEngine.new)
        open_branch, branch_note, main_note = window.test_branch_state
        main_note.should be_nil
        open_branch.should be_true
        branch_note.to_s.should contain("branch engine gone")
        window.test_end_branch
        _, note_after, main_after = window.test_branch_state
        note_after.should be_nil
        main_after.should be_nil
      ensure
        window.close
        File.delete?(path)
        ENV["CHESSCLUB_STOCKFISH"] = old
      end
    end

    it "reuses cached PieceSet instances on piece-set change in a Shell (#32)" do
      bundled = PieceSet.open(PieceSet::BUNDLED)
      shell = Shell.new("", bundled, 10, nil, source: "chesscom", pieces_name: PieceSet::BUNDLED)
      # Pretend current pieces are some other name so switching to bundled is a real change.
      shell.test_set_pieces_name("other-name")
      shell.test_swap_piece_set(bundled)
      # Even when the disk folder is now unavailable/different, Shell reuses its cached instance.
      PieceSet.open(bundled.name).should_not be(bundled)
      shell.test_set_pieces_name("other-name")
      shell.test_swap_piece_set(bundled)
      shell.test_piece_set.should be(bundled)
    end

    it "updates Picker pieces and depth locally on settings save without replacing it or refetching (#32)" do
      bundled = PieceSet.open(PieceSet::BUNDLED)
      shell = Shell.new("", bundled, 10, nil, source: "chesscom", pieces_name: PieceSet::BUNDLED)
      picker = shell.test_picker || raise "picker"
      game_summaries = [
        Summary.new("https://example.test/1", "a", "b", "win", "loss", "blitz", true, 1_769_000_000_i64, "1. e4 e5 1-0"),
      ]
      picker.test_seed_games(game_summaries)
      original_picker = shell.test_picker

      values = SettingsScreen::Values.new(
        user: "", source: "chesscom", depth: 14, pieces_name: PieceSet::BUNDLED,
        provider: "openai", base_url: "", model: "", api_key: "", language: "en", warmup: "off")
      shell.apply_settings(values)

      shell.test_depth.should eq(14)
      shell.test_picker.should be(original_picker)
      p = shell.test_picker || raise "picker after save"
      p.test_depth.should eq(14)

      # Direct Picker context change recomputes facts locally without touching @loaded (fetch).
      other_pieces = PieceSet.new("local-test", bundled.paths)
      p.update_context(other_pieces, 16)
      p.test_pieces_name.should eq("local-test")
      p.test_depth.should eq(16)
      300.times do
        p.test_take_in
        break if p.test_facts_count == game_summaries.size
        sleep 2.milliseconds
      end
      p.test_facts_count.should eq(game_summaries.size)
    end
  end
end

module Chessclub
  class Picker
    def test_seed_pending_load(user : String, games : Array(Summary), loaded : Array(Summary),
                               loaded_facts : Array(Facts), loaded_depth : Int32, depth : Int32) : Nil
      @user = user
      @games = nil
      @loaded = loaded
      @loaded_facts = loaded_facts
      @loaded_facts_depth = loaded_depth
      @depth = depth
      @facts_depth = depth
      @computed_facts = nil
      @computing_job = nil
    end

    def test_facts_depth : Int32
      @facts_depth
    end

    def test_facts_list : Array(Facts)
      @facts
    end

    def test_expected_facts(depth : Int32) : Array(Facts)
      games = @games || return [] of Facts
      games.map { |game| Facts.of(game, @user, @fingerprints, depth) }
    end
  end

  describe "picker depth handoff and lock ownership regressions" do
    it "never serves pending depth-8 card facts after saving depth 14 (#44)" do
      summary = Summary.new("https://example.test/1", "ralsina", "Opp", "win", "loss", "blitz", true,
        1_769_000_000_i64, "1. e4 e5 2. Nf3 Nc6 1-0")
      old_facts = [Facts.new(Position::START, 3, nil, 11.0, 4)]
      bundled = PieceSet.open(PieceSet::BUNDLED)
      picker = Picker.new("", "chesscom", bundled, 8, "faile")
      picker.test_seed_pending_load("ralsina", [summary], [summary], old_facts, 8, 8)

      # Settings saved depth 14 while the fetch result is still pending in @loaded.
      picker.update_context(bundled, 14)
      deadline = Time.instant + 5.seconds
      while picker.test_facts_depth != 14 && Time.instant < deadline
        picker.test_take_in
        sleep 5.milliseconds
      end
      picker.test_facts_depth.should eq(14)
      picker.test_facts_list.should eq(picker.test_expected_facts(14))
      picker.test_facts_list.should_not eq(old_facts)
    end

    it "settles facts on the last depth after two rapid depth saves (#44)" do
      summary = Summary.new("https://example.test/2", "ralsina", "Opp", "win", "loss", "blitz", true,
        1_769_000_000_i64, "1. d4 d5 1-0")
      bundled = PieceSet.open(PieceSet::BUNDLED)
      picker = Picker.new("", "chesscom", bundled, 8, "faile")
      picker.test_seed_pending_load("ralsina", [] of Summary, [summary], [] of Facts, 8, 8)

      picker.update_context(bundled, 12)
      picker.update_context(bundled, 14)
      deadline = Time.instant + 5.seconds
      while picker.test_facts_depth != 14 && Time.instant < deadline
        picker.test_take_in
        sleep 5.milliseconds
      end
      picker.test_facts_depth.should eq(14)
      picker.test_facts_list.should eq(picker.test_expected_facts(14))
    end

    it "a killed waiter never deletes a live build lock, and a dead owner's lock is reaped (#42)" do
      dir = File.join(Dir.tempdir, "libchess_lock_spec_#{Process.pid}_#{rand(99999)}")
      Process.run("cp", ["-R", File.expand_path("../ext/libchess", __DIR__), dir],
        output: Process::Redirect::Close, error: Process::Redirect::Close).success?.should be_true
      # Fake C++ compiler so build.sh runs its lock + archive + stamp path in milliseconds.
      fake_cxx = File.join(dir, "fake_cxx.sh")
      File.write(fake_cxx, "#!/bin/sh\nfor last do :; done\ntouch \"$last\"\n")
      Process.run("chmod", ["+x", fake_cxx])
      env = {"CXX" => fake_cxx}

      begin
        Process.run("sh", [File.join(dir, "build.sh")], env: env,
          output: Process::Redirect::Close, error: Process::Redirect::Close).success?.should be_true

        holder = Process.new("sleep", ["20"])
        lockdir = File.join(dir, ".build.lock")
        Dir.mkdir(lockdir)
        File.write(File.join(lockdir, "pid"), holder.pid.to_s)
        File.write(File.join(lockdir, "token"), "holder-token")

        waiter = Process.new("sh", [File.join(dir, "build.sh")], env: env,
          input: Process::Redirect::Close, output: Process::Redirect::Close, error: Process::Redirect::Close)
        sleep 300.milliseconds
        waiter.signal(Signal::TERM)
        status = waiter.wait
        status.success?.should be_false
        File.file?(File.join(lockdir, "pid")).should be_true
        File.read(File.join(lockdir, "pid")).strip.should eq(holder.pid.to_s)
        holder.terminated?.should be_false

        # Once the real owner dies, build.sh reaps the stale lock and succeeds.
        holder.signal(Signal::KILL)
        holder.wait
        Process.run("sh", [File.join(dir, "build.sh")], env: env,
          output: Process::Redirect::Close, error: Process::Redirect::Close).success?.should be_true
        Dir.exists?(lockdir).should be_false
      ensure
        FileUtils.rm_rf(dir)
      end
    end
  end
end

module Chessclub
  class Window
    def test_cache_batch(key : String, summary : String, comments : Hash(Int32, String)) : Nil
      @cache_key = key
      @summary_text = summary
      take_into_cache(comments)
    end

    def test_what_if_note_for(branch : Game, at_ply : Int32) : String?
      @branch = branch
      @branch_at = at_ply
      what_if_text
    end

    def test_balloon_with_comments(comments : Hash(Int32, String), ply : Int32) : {String, Bool}?
      @coach_comments = comments
      @game.goto(ply)
      balloon_text
    end
  end

  describe "LLM cache and what-if grounding" do
    it "only writes complete comment batches to the persistent cache" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 1-0")
      game.headers["Opening"] = "King's Pawn"
      key = "grounding-cache-#{Random.new.hex(8)}"
      cache_path = File.join(AnalysisCache.dir, "#{key}.json")
      window = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 0, nil)
      begin
        # Partial batch (2 of 4 moves) must not be cached, so it cannot
        # shadow real comments on later sessions.
        window.test_cache_batch(key, "summary", {1 => "one", 2 => "two"})
        AnalysisCache.load(key).should be_nil
        File.file?(cache_path).should be_false

        # A complete batch is written and read back intact.
        full = {1 => "one", 2 => "two", 3 => "three", 4 => "four"}
        window.test_cache_batch(key, "summary", full)
        cached = AnalysisCache.load(key) || raise "complete batch cached"
        cached.summary.should eq("summary")
        cached.comments.should eq(full)
      ensure
        window.close
        File.delete?(cache_path)
      end
    end

    it "labels each what-if move with its own mover rather than calling them all the player's" do
      game = Game.load("1. e4 e5 1-0")
      game.headers["White"] = "anna"
      game.headers["Black"] = "erik"
      branch = Game.new(start_fen: game.position.fen)
      e4 = branch.position.from_uci("e2e4") || raise "e4 legal"
      branch.play(e4)
      e5 = branch.position.from_uci("e7e5") || raise "e5 legal"
      branch.play(e5)

      game.headers["Opening"] = "King's Pawn"
      window = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 0, nil, user: "erik")
      begin
        note = window.test_what_if_note_for(branch, 0) || raise "what-if note"
        note.should contain("e4 (White), e5 (Black)")
        note.should_not contain("they played instead")
      ensure
        window.close
      end
    end

    it "drives echoed-tag parse output through full coverage, caching and the balloon" do
      moves = ["e4", "e5", "Nf3", "Nc6"]
      raw = "1| e4 (you) — seizes space.\n" \
            "2| e5 (opponent) — counters in the centre.\n" \
            "3| Nf3(you): develops.\n" \
            "4| Nc6(opponent): guards e4.\n"
      comments = Coach.parse_comments(raw, moves)
      Coach.full_coverage?(comments, moves).should be_true
      comments.each_value(&.should_not(contain("—")))

      game = Game.load("1. e4 e5 2. Nf3 Nc6 1-0")
      game.headers["Opening"] = "King's Pawn"
      key = "echo-tag-cache-#{Random.new.hex(8)}"
      cache_path = File.join(AnalysisCache.dir, "#{key}.json")
      window = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 0, nil, user: "erik")
      begin
        # Balloon text on each ply is the clean note, with no echoed tag
        # and no leading dash left over.
        (1..4).each do |ply|
          entry = window.test_balloon_with_comments(comments, ply)
          entry.should_not be_nil
          text, markdown = entry || raise "balloon entry"
          markdown.should be_true
          text.should_not contain("(you)")
          text.should_not contain("(opponent)")
          text.should_not start_with("—")
        end
        (window.test_balloon_with_comments(comments, 1) || raise "ply 1")[0].should eq("seizes space.")
        (window.test_balloon_with_comments(comments, 2) || raise "ply 2")[0].should eq("counters in the centre.")
        (window.test_balloon_with_comments(comments, 3) || raise "ply 3")[0].should eq("develops.")
        (window.test_balloon_with_comments(comments, 4) || raise "ply 4")[0].should eq("guards e4.")

        # Full tagged-free set is eligible for the persistent cache and
        # round-trips clean.
        window.test_cache_batch(key, "ok", comments)
        (AnalysisCache.load(key) || raise "cached").comments.should eq(comments)
      ensure
        window.close
        File.delete?(cache_path)
      end
    end
  end
end

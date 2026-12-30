require "spec"
require "../src/chessclub"

module Chessclub
  module SyncFixtures
    def self.with_sandbox(&) : Nil
      sandbox = File.join(Dir.tempdir, "chessclub-sync-#{Random::Secure.hex(4)}")
      Dir.mkdir_p(sandbox)
      previous = ENV["XDG_CACHE_HOME"]?
      ENV["XDG_CACHE_HOME"] = sandbox
      begin
        yield
      ensure
        if previous
          ENV["XDG_CACHE_HOME"] = previous
        else
          ENV["XDG_CACHE_HOME"] = nil
        end
        system("rm -rf #{sandbox.inspect}")
      end
    end

    def self.summary(id : Int32, end_time : Int64) : Summary
      Summary.new("https://www.chess.com/game/live/#{id}", "ralsina", "opp#{id}", "win", "checkmated",
        "blitz", true, end_time, "1. e4 e5 2. Nf3 Nc6 1-0 #{id}")
    end

    def self.url(year : Int32, month : Int32) : String
      "https://api.chess.com/pub/player/ralsina/games/#{year}/#{sprintf("%02d", month)}"
    end
  end

  describe ArchiveCache do
    it "round-trips monthly summaries and merges cached months newest-first without duplicates" do
      SyncFixtures.with_sandbox do
        jan = [SyncFixtures.summary(1, 100_i64), SyncFixtures.summary(2, 200_i64)]
        feb = [SyncFixtures.summary(2, 200_i64), SyncFixtures.summary(3, 300_i64)]
        ArchiveCache.load_all("ralsina").should be_empty
        ArchiveCache.load_month("ralsina", SyncFixtures.url(2026, 1)).should be_nil

        ArchiveCache.save_month("ralsina", SyncFixtures.url(2026, 1), jan)
        ArchiveCache.save_month("ralsina", SyncFixtures.url(2026, 2), feb)

        loaded = ArchiveCache.load_month("ralsina", SyncFixtures.url(2026, 1)) || raise "expected cached month"
        loaded.map(&.url).should eq(jan.map(&.url))

        all = ArchiveCache.load_all("Ralsina")
        all.map(&.end_time).should eq([300_i64, 200_i64, 100_i64])
        all.size.should eq(3)
      end
    end

    it "ignores corrupt month files" do
      SyncFixtures.with_sandbox do
        url = SyncFixtures.url(2026, 1)
        ArchiveCache.save_month("ralsina", url, [SyncFixtures.summary(1, 100_i64)])
        path = File.join(ArchiveCache.dir("ralsina"), "2026-01.json")
        File.write(path, "not json")
        ArchiveCache.load_month("ralsina", url).should be_nil
        ArchiveCache.load_all("ralsina").should be_empty
      end
    end
  end

  describe ChesscomSync do
    it "downloads newest months first, skips already-cached past months, refetches newest, and dedups" do
      u1 = SyncFixtures.url(2026, 1)
      u2 = SyncFixtures.url(2026, 2)
      u3 = SyncFixtures.url(2026, 3)
      cached_u1 = [SyncFixtures.summary(1, 100_i64)]
      cached_u3_old = [SyncFixtures.summary(3, 300_i64)]
      fetched_calls = [] of String
      saved_calls = [] of String
      progress_seen = [] of Tuple(Int32, Int32, Int32)

      result = ChesscomSync.download(
        "ralsina",
        [u1, u2, u3],
        load_cached: ->(url : String) : Array(Summary)? {
          case url
          when u1 then cached_u1
          when u3 then cached_u3_old
          end
        },
        fetch_month: ->(url : String) : Array(Summary) {
          fetched_calls << url
          case url
          when u2 then [SyncFixtures.summary(2, 200_i64)]
          when u3 then [SyncFixtures.summary(3, 300_i64), SyncFixtures.summary(4, 400_i64)]
          else         [] of Summary
          end
        },
        save_month: ->(url : String, _games : Array(Summary)) { saved_calls << url },
        on_progress: ->(done : Int32, total : Int32, games : Int32) { progress_seen << {done, total, games} },
        polite_pause: nil
      )

      # Newest (u3) refetched despite cache; u2 fetched; u1 skipped from cache.
      fetched_calls.should eq([u3, u2])
      saved_calls.sort.should eq([u2, u3].sort)
      result.map(&.end_time).should eq([400_i64, 300_i64, 200_i64, 100_i64])
      progress_seen.last.should eq({3, 3, 4})
      progress_seen.map(&.[0]).should eq([1, 2, 3])
    end

    it "raises when the player has no monthly archives" do
      expect_raises(Chesscom::Error) do
        ChesscomSync.download("nobody", [] of String,
          load_cached: ->(_url : String) { nil },
          fetch_month: ->(_url : String) { [] of Summary },
          save_month: ->(_url : String, _games : Array(Summary)) { },
          on_progress: ->(_done : Int32, _total : Int32, _games : Int32) { },
          polite_pause: nil)
      end
    end

    it "Job runs in background, exposes progress and yields its result once" do
      u1 = SyncFixtures.url(2026, 1)
      job = ChesscomSync::Job.start("ralsina",
        archives_for: ->(_user : String) { [u1] },
        month_for: ->(_url : String) { [SyncFixtures.summary(9, 900_i64)] },
        polite_pause: nil)

      deadline = Time.instant + 5.seconds
      while job.status.running && Time.instant < deadline
        sleep 5.milliseconds
      end

      st = job.status
      st.running.should be_false
      st.finished.should be_true
      st.error.should be_nil
      st.games.should eq(1)

      first = job.take_result || raise "expected result"
      first.size.should eq(1)
      job.take_result.should be_nil
    end

    it "Job records errors instead of crashing silently" do
      job = ChesscomSync::Job.start("ghost",
        archives_for: ->(_user : String) { raise Chesscom::Error.new("no chess.com player called \"ghost\"") },
        month_for: ->(_url : String) { [] of Summary },
        polite_pause: nil)

      deadline = Time.instant + 5.seconds
      while job.status.running && Time.instant < deadline
        sleep 5.milliseconds
      end

      st = job.status
      st.running.should be_false
      st.finished.should be_true
      st.error.to_s.should contain("ghost")
      job.take_result.should be_nil
    end
  end

  describe Picker do
    it "merges local archive games with remote latest newest-first and deduplicated by URL" do
      a = SyncFixtures.summary(1, 100_i64)
      b = SyncFixtures.summary(2, 200_i64)
      b_dup = SyncFixtures.summary(2, 200_i64)
      c = SyncFixtures.summary(3, 300_i64)
      merged = Picker.merge_newest([a, b], [b_dup, c])
      merged.map(&.end_time).should eq([300_i64, 200_i64, 100_i64])
    end
  end

  describe "Sync button translations" do
    it "translates every new sync string in es, pt, fr and de" do
      keys = [
        "Sync all", "Month %{done} of %{total} · %{n} games", "Checking monthly archives…",
        "Downloading in the background — you can keep browsing.", "Could not sync all games",
        "Archive synced: %{n} games on disk. Use filters to search all of them.",
        "Showing %{shown} of %{total} games", "Show more",
      ]
      %w[es pt fr de].each do |code|
        keys.each do |key|
          Lang::DICTIONARIES[code].has_key?(key).should be_true, "#{code} missing #{key}"
        end
      end
    end
  end
end

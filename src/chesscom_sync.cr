require "json"
require "./chesscom"
require "./archive_cache"
require "./lang"

module Chessclub
  # Downloads every finished chess.com game of a player, month by month,
  # newest month first so recent games become usable right away. Cached
  # past months are reused; the newest month is always refreshed.
  module ChesscomSync
    record Status, running : Bool, done_months : Int32, total_months : Int32,
      games : Int32, finished : Bool, error : String? do
      def fraction : Float32
        return 0_f32 if total_months.zero?

        (done_months.to_f32 / total_months).clamp(0_f32, 1_f32)
      end
    end

    def self.download(
      user : String,
      archive_urls : Array(String),
      load_cached : Proc(String, Array(Summary)?),
      fetch_month : Proc(String, Array(Summary)),
      save_month : Proc(String, Array(Summary), Nil),
      on_progress : Proc(Int32, Int32, Int32, Nil),
      polite_pause : Proc(Nil)? = nil,
    ) : Array(Summary)
      raise Chesscom::Error.new("the player has no games yet") if archive_urls.empty?

      newest_first = archive_urls.reverse
      total = newest_first.size
      collected = {} of String => Summary
      done = 0

      newest_first.each_with_index do |archive_url, index|
        cached = load_cached.call(archive_url)
        games = if cached && index > 0
                  cached
                else
                  fetched = fetch_month.call(archive_url)
                  save_month.call(archive_url, fetched)
                  polite_pause.try(&.call)
                  fetched
                end

        games.each do |game|
          key = game.url.empty? ? game.pgn : game.url
          collected[key] = game
        end
        done += 1
        on_progress.call(done, total, collected.size)
      end

      collected.values.sort_by! { |game| -game.end_time }
    end

    # Runs one download in an Isolated context and shares progress with
    # the UI thread through a mutex-protected snapshot.
    class Job
      @mutex = Mutex.new
      @status : Status = Status.new(true, 0, 0, 0, false, nil)
      @result : Array(Summary)? = nil
      @result_taken : Bool = false

      def self.start(
        user : String,
        archives_for : Proc(String, Array(String)) = ->(name : String) { Chesscom.archives(name) },
        month_for : Proc(String, Array(Summary)) = ->(url : String) { Chesscom.month_archive(url) },
        polite_pause : Time::Span? = 0.12.seconds,
      ) : Job
        job = new
        Fiber::ExecutionContext::Isolated.new("chesscom-sync") do
          job.run(user, archives_for, month_for, polite_pause)
        end
        job
      end

      def status : Status
        @mutex.synchronize { @status }
      end

      # One-shot handoff of the finished game list to the UI thread.
      def take_result : Array(Summary)?
        @mutex.synchronize do
          return if @result_taken

          @result_taken = true
          @result
        end
      end

      def run(
        user : String,
        archives_for : Proc(String, Array(String)),
        month_for : Proc(String, Array(Summary)),
        polite_pause : Time::Span?,
      ) : Nil
        pause_proc : Proc(Nil)? = nil
        if delay = polite_pause
          pause_proc = -> { sleep delay; nil }
        end
        archives = archives_for.call(user)
        @mutex.synchronize { @status = Status.new(true, 0, archives.size, 0, false, nil) }
        games = ChesscomSync.download(
          user, archives,
          load_cached: ->(url : String) { ArchiveCache.load_month(user, url) },
          fetch_month: month_for,
          save_month: ->(url : String, list : Array(Summary)) { ArchiveCache.save_month(user, url, list) },
          on_progress: ->(done : Int32, total : Int32, count : Int32) { report_progress(done, total, count) },
          polite_pause: pause_proc
        )
        @mutex.synchronize do
          @status = Status.new(false, archives.size, archives.size, games.size, true, nil)
          @result = games
        end
      rescue ex : Exception
        message = ex.message.presence || "download failed"
        @mutex.synchronize do
          current = @status
          @status = Status.new(false, current.done_months, current.total_months, current.games, true, message)
        end
      end

      private def report_progress(done : Int32, total : Int32, count : Int32) : Nil
        @mutex.synchronize do
          @status = Status.new(true, done, total, count, false, nil)
        end
      end
    end
  end
end

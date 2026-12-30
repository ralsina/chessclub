require "json"
require "digest/sha256"
require "./cache"
require "./summary"

module Chessclub
  # Every downloaded chess.com game, kept month by month on disk in the
  # cache directory. Past months never change once downloaded, so a sync
  # only asks chess.com for months it has not stored yet (and the current
  # month, which is still growing).
  module ArchiveCache
    record Entry, url : String, white : String, black : String,
      white_result : String, black_result : String, time_class : String,
      rated : Bool, end_time : Int64, pgn : String do
      include JSON::Serializable

      def self.of(summary : Summary) : Entry
        new(summary.url, summary.white, summary.black, summary.white_result,
          summary.black_result, summary.time_class, summary.rated,
          summary.end_time, summary.pgn)
      end

      def to_summary : Summary
        Summary.new(url, white, black, white_result, black_result,
          time_class, rated, end_time, pgn)
      end
    end

    def self.dir(user : String) : String
      safe = user.strip.downcase.gsub(/[^a-z0-9_-]/, "_")
      File.join(AnalysisCache.dir, "archives", safe)
    end

    def self.month_file(user : String, archive_url : String) : String
      parts = archive_url.rstrip('/').split('/')
      name = parts.size >= 2 ? "#{parts[-2]}-#{parts[-1]}" : Digest::SHA256.hexdigest(archive_url)[0, 12]
      File.join(dir(user), "#{name}.json")
    end

    def self.load_month(user : String, archive_url : String) : Array(Summary)?
      path = month_file(user, archive_url)
      return unless File.file?(path)

      Array(Entry).from_json(File.read(path)).map(&.to_summary)
    rescue
      nil
    end

    def self.save_month(user : String, archive_url : String, games : Array(Summary)) : Nil
      Dir.mkdir_p(dir(user))
      CacheIO.write(month_file(user, archive_url), games.map { |game| Entry.of(game) }.to_json)
    rescue
      # Like the other caches, a failed write is not fatal.
    end

    # Everything stored for this player, newest first, one copy per game.
    def self.load_all(user : String) : Array(Summary)
      folder = dir(user)
      return [] of Summary unless Dir.exists?(folder)

      by_key = {} of String => Summary
      Dir.glob(File.join(folder, "*.json")).sort.each do |file|
        games = begin
          Array(Entry).from_json(File.read(file)).map(&.to_summary)
        rescue
          [] of Summary
        end
        games.each do |game|
          by_key[game.url.empty? ? game.pgn : game.url] = game
        end
      end
      by_key.values.sort_by! { |game| -game.end_time }
    end
  end
end

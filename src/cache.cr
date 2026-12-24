require "digest/sha256"
require "json"

require "./game"

module Chessclub
  # The coach's pre-cooked answers for one game, cached under the user's
  # cache directory: reviewing the same game again costs nothing — the
  # summary and the per-move comments come back instantly, the engine
  # still runs live because it answers to the depth menu.
  module AnalysisCache
    VERSION = 2

    record Cached, summary : String, comments : Hash(Int32, String)

    # Where the cache lives, honoring the standard override.
    def self.dir : String
      File.join(ENV["XDG_CACHE_HOME"]? || File.join(ENV["HOME"], ".cache"), "chessclub")
    end

    # The cache key of a review: everything the answers were made from.
    # A different model, game, starting position or depth is a
    # different review.
    def self.key(model : String, base_url : String, game : Game, depth : Int32) : String
      material = "v#{VERSION}|#{model}|#{base_url}|#{game.start_fen}|#{game.moves.join(" ")}|#{depth}"
      Digest::SHA256.hexdigest(material)
    end

    def self.load(key : String) : Cached?
      path = File.join(dir, "#{key}.json")
      return unless File.file?(path)

      begin
        data = JSON.parse(File.read(path))
        summary = data["summary"]?.try(&.as_s) || return
        comments = {} of Int32 => String
        data["comments"]?.try(&.as_h?).try &.each do |ply, text|
          comments[ply.to_i] = text.as_s
        end
        Cached.new(summary: summary, comments: comments)
      rescue
        # A broken cache entry is as good as a missing one.
        nil
      end
    end

    def self.save(key : String, summary : String, comments : Hash(Int32, String)) : Nil
      Dir.mkdir_p(dir)
      File.write(File.join(dir, "#{key}.json"), {
        version:  VERSION,
        summary:  summary,
        comments: comments,
      }.to_json)
    rescue
      # The cache is a courtesy; failing to write it is not an error.
    end
  end
end

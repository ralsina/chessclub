require "json"
require "set"
require "./cache"

module Chessclub
  # The puzzles the player has solved, on disk so the progress survives
  # leaving and reopening the Puzzles screen or restarting the app.
  # Lives in the cache directory alongside the verdicts and analysis.
  module PuzzleProgress
    def self.path : String
      File.join(AnalysisCache.dir, "solved_puzzles.json")
    end

    def self.key(puzzle : Puzzles::Puzzle) : String
      key(puzzle.fen, puzzle.best_san)
    end

    def self.key(fen : String, best_san : String?) : String
      "#{fen.split(" ")[0, 4].join(" ")}|#{best_san}"
    end

    def self.load : Set(String)
      file = path
      return Set(String).new unless File.file?(file)

      Set.new(Array(String).from_json(File.read(file)))
    rescue
      Set(String).new
    end

    def self.record(puzzle : Puzzles::Puzzle) : Nil
      keys = load
      return if keys.includes?(key(puzzle))

      keys << key(puzzle)
      Dir.mkdir_p(AnalysisCache.dir)
      CacheIO.write(path, keys.to_a.sort.to_json)
    rescue
      # Progress is a courtesy; a failed write is not an error.
    end
  end
end

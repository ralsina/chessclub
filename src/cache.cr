require "digest/sha256"
require "json"

require "./game"

module Chessclub
  # The coach's pre-cooked answers for one game, cached under the user's
  # cache directory: reviewing the same game again costs nothing — the
  # summary and the per-move comments come back instantly instead of
  # asking the coach endpoint again.
  module AnalysisCache
    # Bumped when the keys change or what the answers are made from
    # does: v4 added the player, because the same game coached for
    # ralsina and for a spectator reads differently, and an anonymous
    # answer must not shadow theirs; v5 and v6 taught the coach who is
    # playing which side, and never to attribute the opponent's moves
    # to the player.
    # 7: the accuracy curve was refitted, so every cached answer quoting
    # the old numbers is stale.
    # 8: the coach is now handed a colour-marked move list, which is what
    # its answers are written from.
    # 9: the coach is handed moves marked by whose they are, and the
    # relay's rules changed, so every cached answer is stale.
    # 10: the coach is handed the moments that decided the game, with
    # their grades, so the advice rests on them.
    # 11: per-move accuracy switched to Lichess's published curve, so
    # cached answers quoting the old accuracy are stale.
    # 12: the summary is grounded in the player's side with ownership
    # tags too, and comments keep line numbers/monotonic SAN positions
    # rather than jumping to the first matching SAN — old cached
    # summaries/comments with wrong-side attributions must not replay.
    # 15: summary grounded with explicit blunder/mistake lists and key moments,
    #     plus preface stripping; v14 summary claims are stale.
    # 14: explicit no-capture / not-played facts, chunked long games, and
    #     capture-fact validation; v13 hallucinated captures are stale.
    # 13: comment parser no longer re-files in-range line numbers to a
    # mentioned SAN's ply and strips echoed (you)/(opponent)/(W)/(B) tags
    # that leaked into v12 cached balloons.
    VERSION = 15

    record Cached, summary : String, comments : Hash(Int32, String)

    # Where the cache lives, honoring the standard override.
    def self.dir : String
      File.join(ENV["XDG_CACHE_HOME"]? || File.join(ENV["HOME"], ".cache"), "chessclub")
    end

    # The cache key of a review: everything the answers were made from.
    # A different model, endpoint, interface language, player, game,
    # starting position or depth is a different review.
    def self.key(model : String, base_url : String, game : Game, depth : Int32,
                 lang : String = "en", user : String = "") : String
      material = "v#{VERSION}|#{model}|#{base_url}|#{lang}|#{user}|#{game.start_fen}|#{game.moves.join(" ")}|#{depth}"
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
      CacheIO.write(File.join(dir, "#{key}.json"), {
        version:  VERSION,
        summary:  summary,
        comments: comments,
      }.to_json)
    rescue
      # The cache is a courtesy; failing to write it is not an error.
    end
  end

  # Atomic cache file writes shared by the cache modules.
  module CacheIO
    # Writes via a temp file in the same directory plus rename, so a
    # concurrent `--preheat` and in-app warmer never see half a JSON file.
    def self.write(path : String, content : String) : Nil
      tmp = "#{path}.tmp.#{Process.pid}"
      begin
        File.write(tmp, content)
        File.rename(tmp, path)
      ensure
        File.delete?(tmp) if File.exists?(tmp)
      end
    end
  end

  # The engine's verdicts, cached by everything the engine was asked:
  # which engine and build, how deep, and which game. A review whose
  # verdicts are cached skips the engine entirely — each game is judged
  # with a cleared transposition table, so answers do not depend on
  # batch order or what was judged before.
  module VerdictsCache
    # 2: games are analyzed with `ucinewgame` / cleared TT per game, so
    # batch-judged and review-judged verdicts are the same answers.
    VERSION = 2

    # JSON shapes for the records; the app's own records stay plain.
    private record ScoreData, centipawns : Int32, mate_in : Int32? do
      include JSON::Serializable

      def self.of(score : Score) : ScoreData
        new(score.centipawns, score.mate_in)
      end

      def to_score : Score
        Score.new(centipawns, mate_in)
      end
    end

    private record LineData, move : String, pv : Array(String), score : ScoreData,
      depth : Int32 do
      include JSON::Serializable

      def self.of(line : Line) : LineData
        new(line.move, line.pv, ScoreData.of(line.score), line.depth)
      end

      def to_line : Line
        Line.new(move, pv, score.to_score, depth)
      end
    end

    private record VerdictData, ply : Int32, score : ScoreData, best : String?,
      best_san : String?, alternatives : Array(LineData) do
      include JSON::Serializable

      def self.of(verdict : Verdict) : VerdictData
        new(verdict.ply, ScoreData.of(verdict.score),
          verdict.best.try(&.to_s), verdict.best_san,
          verdict.alternatives.map { |line| LineData.of(line) })
      end
    end

    # The cache key of a judged game: the engine down to its build, the
    # depth, and the moves.
    def self.key(fingerprint : String, depth : Int32, game : Game) : String
      material = "v#{VERSION}|#{fingerprint}|#{depth}|#{game.start_fen}|#{game.moves.join(" ")}"
      Digest::SHA256.hexdigest(material)
    end

    def self.dir : String
      File.join(AnalysisCache.dir, "verdicts")
    end

    # The coach's word on a batch of games, so that opening the trends
    # view again costs no request. The key holds everything the word was
    # made from: the model, the language, the engine and depth, and the
    # verdict-cache key of every game in the batch.
    module TrendsCache
      # Bumped when the digest, the coach's instructions or the key
      # change: the narrative cached under the old ones would be
      # replayed otherwise. v3 added the player — the narrative speaks
      # to them.
      # 4: the phases' accuracy averages come from the refitted curve.
      # 5: the relay's rules changed, so the digests' answers are stale.
      # 6: accuracy switched to Lichess's published per-move curve.
      VERSION = 6

      def self.dir : String
        File.join(AnalysisCache.dir, "trends")
      end

      def self.key(model : String, base_url : String, lang : String, fingerprint : String,
                   depth : Int32, game_keys : Array(String), user : String = "") : String
        material = "v#{VERSION}|#{model}|#{base_url}|#{lang}|#{user}|#{fingerprint}|#{depth}"
        Digest::SHA256.hexdigest(material + game_keys.sort.map { |game_key| "|#{game_key}" }.join)
      end

      # The narrative told before, when there is one.
      def self.load(key : String) : String?
        path = File.join(dir, "#{key}.json")
        return unless File.file?(path)

        data = JSON.parse(File.read(path))
        data["narrative"]?.try(&.as_s?)
      rescue JSON::ParseException | TypeCastError
        nil
      end

      def self.save(key : String, narrative : String) : Nil
        Dir.mkdir_p(dir)
        CacheIO.write(File.join(dir, "#{key}.json"), {"narrative" => narrative}.to_json)
      rescue
        # Cache is best-effort; never fail analysis on a write error.
      end
    end

    # The verdicts of `game`, with their best moves rebuilt as the real
    # moves of the game's positions. Nil when there is nothing usable:
    # no file, a broken one, or one that does not cover every position
    # of the game.
    def self.load(key : String, game : Game) : Hash(Int32, Verdict)?
      path = File.join(dir, "#{key}.json")
      return unless File.file?(path)

      begin
        data = JSON.parse(File.read(path))
        return unless data["version"]?.try(&.as_i) == VERSION
        stored = data["verdicts"]?.try(&.as_h?) || return

        items = {} of Int32 => VerdictData
        stored.each_value do |raw|
          item = VerdictData.from_json(raw.to_json)
          items[item.ply] = item
        end
        # Full coverage or nothing: the analyst finishes only once every
        # position from the start to the last move is rated.
        return unless items.size == game.size + 1

        verdicts = {} of Int32 => Verdict
        position = Position.new(game.start_fen)
        (0..game.size).each do |ply|
          item = items[ply]? || return
          best = item.best.try { |uci| position.from_uci(uci) }
          verdicts[ply] = Verdict.new(item.ply, item.score.to_score, best,
            item.best_san, item.alternatives.map(&.to_line))
          break if ply == game.size

          move = game.move_at(ply + 1) || break
          position.play(move)
        end
        verdicts
      rescue
        # A broken entry is as good as a missing one.
        nil
      end
    end

    def self.save(key : String, verdicts : Hash(Int32, Verdict)) : Nil
      Dir.mkdir_p(dir)
      stored = verdicts.to_h do |ply, verdict|
        {ply.to_s, VerdictData.of(verdict)}
      end
      CacheIO.write(File.join(dir, "#{key}.json"), {
        version:  VERSION,
        verdicts: stored,
      }.to_json)
    rescue
      # The cache is a courtesy; failing to write it is not an error.
    end
  end
end

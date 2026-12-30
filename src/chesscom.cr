require "json"
require "http/client"

require "./summary"
require "./version"

module Chessclub
  # The public chess.com API: a player's finished games, month by month.
  # Read-only, no login. Ask politely: one request at a time (parallel
  # ones are answered with 429), with a user agent that says who we are.
  module Chesscom
    USER_AGENT = "chessclub #{Chessclub::VERSION} (https://github.com/ralsina/chessclub)"

    class Error < Exception
    end

    # The body of a GET, or an Error that says what went wrong. One
    # retry, a second later: chess.com's edge sometimes answers 404 or
    # 403 to an address it listed itself a moment before.
    private def self.fetch(url : String) : String
      response = HTTP::Client.get(url, headers: HTTP::Headers{"User-Agent" => USER_AGENT})
      unless response.success?
        sleep 1.seconds
        response = HTTP::Client.get(url, headers: HTTP::Headers{"User-Agent" => USER_AGENT})
        unless response.success?
          raise Error.new("HTTP #{response.status_code} from #{url}")
        end
      end

      response.body
    end

    # The addresses of every month the player has games in, oldest first.
    def self.archives(username : String) : Array(String)
      url = "https://api.chess.com/pub/player/#{URI.encode_path(username.strip)}/games/archives"
      begin
        JSON.parse(fetch(url))["archives"].as_a.map(&.as_s)
      rescue ex : Error
        raise Error.new("no chess.com player called \"#{username}\"") if ex.message.to_s.includes?("HTTP 404")

        raise ex
      end
    end

    # The month's archive address, zero-padded as the API wants it.
    def self.month_url(username : String, year : Int32, month : Int32) : String
      "https://api.chess.com/pub/player/#{username}/games/#{year}/#{sprintf("%02d", month)}"
    end

    # The games of one month's answer. Entries without a PGN are games in
    # progress, not finished ones to review, and are left out.
    def self.month_games(json : String) : Array(Summary)
      JSON.parse(json)["games"].as_a.compact_map do |game|
        # Only chess can be reviewed; the variant games are left out.
        next unless game.dig?("rules").try(&.as_s).in?("chess", nil)
        pgn = game["pgn"]?.try(&.as_s) || next

        Summary.new(
          url: game["url"]?.try(&.as_s) || "",
          white: game.dig?("white", "username").try(&.as_s) || "?",
          black: game.dig?("black", "username").try(&.as_s) || "?",
          white_result: game.dig?("white", "result").try(&.as_s) || "?",
          black_result: game.dig?("black", "result").try(&.as_s) || "?",
          time_class: game["time_class"]?.try(&.as_s) || "?",
          rated: game["rated"]?.try(&.as_bool) || false,
          end_time: game["end_time"]?.try(&.as_i64) || 0_i64,
          pgn: pgn,
        )
      end
    end

    # All games of one monthly archive at its URL.
    def self.month_archive(archive_url : String) : Array(Summary)
      month_games(fetch(archive_url))
    end

    # The newest games of a player: the last `months` archives, newest
    # first, up to `limit` of them.
    def self.latest(username : String, months : Int32 = 2, limit : Int32 = 40) : Array(Summary)
      newest = archives(username).last(months)
      raise Error.new("the player has no games yet") if newest.empty?

      # A month the API listed can still answer 404: an archive it
      # knows of but does not serve. The other months' games are still
      # worth listing, so that one is skipped.
      select_latest(newest.flat_map do |archive|
        month_games(fetch(archive))
      rescue ex : Error
        raise ex unless ex.message.to_s.includes?("HTTP 404")

        [] of Summary
      end, limit)
    end

    # The newest `limit` games of a batch, newest first.
    def self.select_latest(games : Array(Summary), limit : Int32) : Array(Summary)
      raise Error.new("the player has no games yet") if games.empty?

      games.sort_by(&.end_time).last(limit).reverse
    end
  end
end

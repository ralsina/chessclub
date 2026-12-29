require "http/client"

require "./summary"
require "./version"

module Chessclub
  # The public lichess API: a player's newest finished games, as one
  # multi-game PGN export. Read-only, no login; one serial request with
  # a user agent that says who we are.
  module Lichess
    USER_AGENT = "chessclub #{Chessclub::VERSION} (https://github.com/ralsina/chessclub)"

    class Error < Exception
    end

    # The player's newest `limit` games, newest first, each with the
    # clock comments that make the review's time bars work.
    def self.latest(username : String, limit : Int32 = 30) : Array(Summary)
      url = "https://lichess.org/api/games/user/#{URI.encode_path(username)}?max=#{limit}&clocks=true&opening=true"
      headers = HTTP::Headers{
        "Accept"     => "application/x-chess-pgn",
        "User-Agent" => USER_AGENT,
      }
      response = HTTP::Client.get(url, headers: headers)
      unless response.success?
        raise Error.new("HTTP #{response.status_code} from the lichess API")
      end

      summaries(response.body, username)
    end

    # Summaries for each game in the export. A game without a result —
    # one still being played — is left out.
    def self.summaries(export : String, username : String) : Array(Summary)
      games(export).compact_map { |text| summary(text, username) }
    end

    # Splits a multi-game PGN export into single-game texts. Every game
    # in the export opens with its header block, and headers appear
    # nowhere else in it, so a header right after a game's result starts
    # a new game.
    def self.games(export : String) : Array(String)
      games = [] of String
      buffer = ""
      export.each_line do |line|
        if line.matches?(/^\[\S+ "/) && finished?(buffer)
          games << buffer
          buffer = ""
        end
        buffer += line + "\n"
      end
      games << buffer unless buffer.empty?
      games
    end

    # Whether the buffer so far ends with a game's result, move text
    # behind it.
    private def self.finished?(buffer : String) : Bool
      {"1-0", "0-1", "1/2-1/2", "*"}.any? { |result| buffer.rstrip.ends_with?(result) }
    end

    # One game of the export, as a Summary. Nil when it has no result.
    def self.summary(text : String, username : String) : Summary?
      headers = headers_of(text)
      # Only standard chess can be reviewed; the export names the rest.
      return unless headers.fetch("Variant", "Standard") == "Standard"

      result = headers["Result"]?
      return unless result && {"1-0", "0-1", "1/2-1/2"}.includes?(result)

      white_result, black_result = case result
                                   when "1-0" then {"win", "loss"}
                                   when "0-1" then {"loss", "win"}
                                   else            {"draw", "draw"}
                                   end

      Summary.new(
        url: headers["Site"]? || "",
        white: headers["White"]? || "?",
        black: headers["Black"]? || "?",
        white_result: white_result,
        black_result: black_result,
        time_class: time_class_of(headers["TimeControl"]?),
        rated: headers["Rated"]? != "false",
        end_time: end_time_of(headers),
        pgn: text.strip,
      )
    end

    # The "[Name \"value\"]" lines of one game, as a hash.
    private def self.headers_of(text : String) : Hash(String, String)
      headers = {} of String => String
      text.each_line do |line|
        if match = line.match(/\A\[(\S+) "([^"]*)"\]\z/)
          headers[match[1]] = match[2]
        end
      end
      headers
    end

    # The class of play the [TimeControl] header describes: seconds and
    # increment ("120+1"), correspondence ("1/60/..." or "*/..."),
    # unlimited ("-"). Like chess.com's classes, by the total a player
    # could have had.
    private def self.time_class_of(control : String?) : String
      return "?" unless control

      return "daily" if control.matches?(/^1\/|^\*/)

      if match = control.match(/^(\d+)(?:\+(\d+))?$/)
        increment = match[2]?.try(&.to_i) || 0
        TimeClass.of(match[1].to_i, increment)
      else
        "?"
      end
    end

    # When the game was played, from [UTCDate] and [UTCTime], as epoch
    # seconds; 0 when the export says nothing about it.
    private def self.end_time_of(headers : Hash(String, String)) : Int64
      date = headers["UTCDate"]?
      time = headers["UTCTime"]?
      return 0_i64 unless date && time

      if (parts = date.split(".")) && (clock = time.split(":"))
        Time.utc(parts[0].to_i, parts[1].to_i, parts[2].to_i,
          clock[0].to_i, clock[1].to_i, clock[2].to_i).to_unix
      else
        0_i64
      end
    end
  end
end

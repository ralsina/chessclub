require "./rules"

module Chessclub
  # What the game lists of both chess sites report about one finished
  # game: enough to show a row and load the game later. The result per
  # side is whatever the source said — chess.com words it ("win",
  # "checkmated", "agreed"…), lichess is boiled down to win/draw/loss.
  record Summary, url : String, white : String, black : String,
    white_result : String, black_result : String, time_class : String,
    rated : Bool, end_time : Int64, pgn : String do
    # How a game ended for each side, as chess.com words it. A draw by
    # any other name — lichess's plain "draw" among them.
    DRAWS = %w[draw agreed repetition stalemate insufficient 50move timevsinsufficient]

    # The side `username` played in this game.
    def side_of(username : String) : Symbol
      white.downcase == username.downcase ? :white : :black
    end

    def opponent_of(username : String) : String
      side_of(username) == :white ? black : white
    end

    # Ratings read from the PGN headers, so imported PGNs carry them too
    # without Summary needing extra fields from the site JSON.
    def white_elo : Int32?
      header_int("WhiteElo")
    end

    def black_elo : Int32?
      header_int("BlackElo")
    end

    def opponent_elo(username : String) : Int32?
      side_of(username) == :white ? black_elo : white_elo
    end

    def opponent_with_elo(username : String) : String
      name = opponent_of(username)
      (elo = opponent_elo(username)) ? "#{name} (#{elo})" : name
    end

    # How the game ended for `username`: won, lost, or drawn.
    def outcome_of(username : String) : Symbol
      result = side_of(username) == :white ? white_result : black_result
      return :win if result == "win"
      return :draw if DRAWS.includes?(result)

      :loss
    end

    private def header_int(key : String) : Int32?
      pattern = Regex.new("\\A\\[#{Regex.escape(key)}\\s+\"([^\"]*)\"\\]")
      pgn.each_line do |line|
        stripped = line.strip
        next if stripped.empty?
        break unless stripped.starts_with?("[")

        if match = stripped.match(pattern)
          return match[1].to_i?
        end
      end
      nil
    end

    # When it was played, as "2026-12-01 21:14". Sources without a
    # moment (0) show only the day's work: the game itself.
    def played_at : String
      return "?" if end_time.zero?

      Time.unix(end_time).to_s("%Y-%m-%d %H:%M")
    end
  end

  # Which of chess.com's classes a time control falls in, by the time a
  # player could have over the game (base + 40×increment). Boundaries
  # follow chess.com: bullet under 3 min, blitz under 10 min (so 10+0 is
  # rapid, as chess.com's API and review both call it), rapid under 30 min.
  module TimeClass
    def self.of(base : Int32, increment : Int32) : String
      total = base + increment * 40
      if total < 180
        "bullet"
      elsif total < 600
        "blitz"
      elsif total < 1800
        "rapid"
      else
        "classical"
      end
    end
  end
end

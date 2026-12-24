module Chessclub
  # Portable game notation: the headers and the movetext a game is saved
  # in. Chess.com writes the clock left after each move into a comment
  # ({[%clk 0:03:12]}); those are kept, as seconds, one per move.
  module Pgn
    class Error < Exception
    end

    record Game, headers : Hash(String, String), moves : Array(String),
      clocks : Array(Float64?)

    HEADER  = /^\[([A-Za-z0-9_]+)\s+"((?:[^"\\]|\\.)*)"\]\s*$/
    RESULTS = {"1-0", "0-1", "1/2-1/2", "*"}
    CLOCK   = /\[%clk (\d+):(\d+)(?::(\d+))?(?:\.(\d+))?\]/

    # The first game in `text`: its headers, the tokens naming its moves,
    # and the clock each move left the mover with (nil where the movetext
    # says nothing about time).
    def self.parse(text : String) : Game
      headers = {} of String => String
      movetext = String::Builder.new
      in_movetext = false
      text.each_line do |line|
        line = line.strip
        # A header after the moves began belongs to the next game.
        break if in_movetext && line.match(HEADER)

        if !in_movetext && (match = line.match(HEADER))
          headers[match[1]] = unescape(match[2])
        else
          in_movetext = true unless line.empty?
          movetext << line << '\n' if in_movetext
        end
      end

      moves, clocks = tokens(movetext.to_s)
      Game.new(headers, moves, clocks)
    end

    # The move tokens of a movetext, without its move numbers, variations,
    # annotation glyphs and result — and the clock each move left, from
    # the [%clk ...] comments chess.com writes after moves. A character
    # state machine over five states; splitting it would hide the flow.
    def self.tokens(movetext : String) : {Array(String), Array(Float64?)} # ameba:disable Metrics/CyclomaticComplexity
      moves = [] of String
      clocks = [] of Float64?
      word = String::Builder.new
      comment = String::Builder.new
      depth = 0
      in_comment = false
      rest_of_line = false

      keep = ->(token : String) do
        # A result ("1-0") is dropped whole: stripping its digits first
        # would turn it into a "-0" that looks like a move.
        return false if RESULTS.includes?(token)
        return false if token.matches?(/^\$\d+/)

        !token.lstrip("0123456789.").empty?
      end

      put = ->(token : String) do
        if keep.call(token)
          moves << token.lstrip("0123456789.")
          clocks << nil
        end
      end

      close_comment = -> do
        # The clock left after the move just parsed belongs to that move.
        if !moves.empty? && (seconds = clock_seconds(comment.to_s))
          clocks[clocks.size - 1] = seconds
        end
        comment = String::Builder.new
      end

      movetext.each_char do |char|
        if rest_of_line
          rest_of_line = false if char == '\n'
          next
        elsif in_comment
          if char == '}'
            in_comment = false
            close_comment.call
          else
            comment << char
          end
          next
        elsif depth > 0
          depth += 1 if char == '('
          depth -= 1 if char == ')'
          next
        end

        case char
        when '{'
          in_comment = true
          put.call(word.to_s)
          word = String::Builder.new
        when '('
          put.call(word.to_s)
          word = String::Builder.new
          depth = 1
        when ';'
          put.call(word.to_s)
          word = String::Builder.new
          rest_of_line = true
        when ' ', '\t', '\n'
          put.call(word.to_s)
          word = String::Builder.new
        else
          word << char
        end
      end
      put.call(word.to_s)
      {moves, clocks}
    end

    # The seconds a comment's [%clk ...] names, if it names one.
    def self.clock_seconds(comment : String) : Float64?
      match = comment.match(CLOCK) || return

      hours = match[1].to_i
      minutes = match[2].to_i
      seconds = match[3]?.try(&.to_i) || 0
      fraction = match[4]?.try { |digits| "0.#{"0" * (digits.size - 1)}#{digits}".to_f } || 0.0
      hours * 3600 + minutes * 60 + seconds + fraction
    end

    # A header value with its escapes read (a quote, a backslash, a line
    # break).
    private def self.unescape(value : String) : String
      value.gsub(/\\(["\\nr])/) do |match|
        case match[1]
        when 'n' then "\n"
        when 'r' then "\r"
        else          match[1]
        end
      end
    end
  end
end

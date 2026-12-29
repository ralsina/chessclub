require "./rules"
require "./pgn"

module Chessclub
  # A game: where it started, its moves, and which one is on the board.
  # The position is walked forward and back as the moves are stepped
  # through; a move played from the board takes the place of the rest of
  # the game.
  class Game
    class InvalidMove < Pgn::Error
    end

    getter headers : Hash(String, String)
    getter moves : Array(String)
    getter start_fen : String
    property ply : Int32 = 0
    # The clock the mover had left after each move, in seconds, when the
    # movetext records it (chess.com's [%clk ...] comments).
    property clocks : Array(Float64?) = [] of Float64?

    @position : Position
    # For each ply, the move that led to it ([0] is nil).
    @played : Array(Move?)

    def initialize(@headers : Hash(String, String) = {} of String => String, @start_fen : String = Position::START)
      @moves = [] of String
      @position = Position.new(start_fen)
      @played = [nil] of Move?
    end

    # The game a PGN describes, on its first move.
    def self.load(text : String) : Game
      parsed = Pgn.parse(text)
      game = new(parsed.headers, parsed.headers["FEN"]? || Position::START)
      game.clocks = parsed.clocks
      parsed.moves.each_with_index do |token, index|
        unless game.play(game.move_or_nil(token))
          raise InvalidMove.new("move #{index + 1} (#{token}) is not legal in that game")
        end
      end
      game.to_start
      game
    end

    # The position at the current move.
    def position : Position
      @position
    end

    # The game's move number `ply` (1 is the first one).
    def move_at(ply : Int32) : Move?
      @played[ply]?
    end

    # The move that led to the position on the board.
    def last_move : Move?
      @played[ply]?
    end

    def size : Int32
      @moves.size
    end

    def to_start : Nil
      @ply = 0
      while @position.undo; end
    end

    def to_end : Nil
      forward(size - ply)
    end

    def goto(ply : Int32) : Nil
      ply = ply.clamp(0, size)
      back(@ply - ply) if ply < @ply
      forward(ply - @ply)
    end

    def forward(steps : Int32 = 1) : Nil
      steps.times do
        break if @ply >= size

        move = @played[@ply + 1]
        if move && @position.play(move)
          @ply += 1
        else
          break
        end
      end
    end

    # Cuts the game back to `ply`, as an undo does: the moves after it
    # are gone, not just off the board.
    def truncate(ply : Int32) : Nil
      return if ply.negative? || ply >= @moves.size

      @moves.delete_at(ply..)
      @played.delete_at(ply + 1..)
      goto(ply)
    end

    def back(steps : Int32 = 1) : Nil
      steps.times do
        break unless @ply > 0 && @position.undo

        @ply -= 1
      end
    end

    # The move that `token` names where the game stands, or nil if none.
    def move_or_nil(token : String) : Move?
      San.find(@position, token)
    end

    # Plays `move` where the game stands, replacing whatever came after it,
    # and returns the move in notation; nil when it is not legal here.
    def play(move : Move?) : String?
      return unless move && (san = San.of(@position, move)) && @position.play(move)

      append(move, san)
      san
    end

    def white : String
      @headers["White"]? || "White"
    end

    # The clock left after the move at `ply`, in seconds.
    def clock_at(ply : Int32) : Float64?
      @clocks[ply - 1]?
    end

    # Whether White made the first move of the game: so in every game
    # but one that starts from a position with Black to move.
    def white_moves_first? : Bool
      @start_fen.split(' ')[1]? != "b"
    end

    # The time control as the player would say it — "5+2 blitz" — when
    # the headers name one (chess.com writes "300+2", "1/259200").
    # The raw TimeControl header ("300+2", "1/259200"), when there is one.
    def time_control : String?
      @headers["TimeControl"]?
    end

    # The opening, as far as the headers know it: "C33 · King's Gambit,
    # Bishop's Gambit". lichess names the opening directly, chess.com
    # only drops its name into the ECOUrl — "three-knights-opening-3...
    # bc5" — where the words between the dashes are the name.
    def opening_label : String?
      name = @headers["Opening"]?
      variation = @headers["Variation"]?
      if name.nil? && (url = @headers["ECOUrl"]?)
        if slug = url.split("/openings/").last?
          slug = slug.split("?").first
          name = slug.gsub("-", " ").strip
        end
      end
      return if name.nil? || name.empty?

      label = name.dup
      label += ", #{variation}" if variation && !variation.empty?
      if eco = @headers["ECO"]?
        label = "#{eco} · #{label}"
      end
      label
    end

    # Nothing to say for a control the headers do not really give:
    # "-" (no clock) and "?" are placeholders, not labels.
    def time_control_label(known_class : String? = nil) : String?
      control = @headers["TimeControl"]? || return
      return "daily" if control.matches?(/^1\//)

      # "300+2", and "600" for a game with no increment.
      if match = control.match(/^(\d+)(?:\+(\d+))?$/)
        base = match[1].to_i
        increment = match[2]?.try(&.to_i) || 0
        label = (base % 60).zero? ? "#{base // 60}+#{increment}" : "#{base}s+#{increment}"
        time_class = if known_class && !known_class.empty? && known_class != "?"
                       known_class
                     else
                       TimeClass.of(base, increment)
                     end
        "#{label} #{time_class}"
      elsif control.matches?(/^[\d.+\-*:]+$/) || control == "?"
        nil
      else
        control
      end
    end

    def black : String
      @headers["Black"]? || "Black"
    end

    # Player ratings from the PGN headers (chess.com and lichess both write
    # WhiteElo/BlackElo; absent or "?" gives nil).
    def white_elo : Int32?
      @headers["WhiteElo"]?.try(&.to_i?)
    end

    def black_elo : Int32?
      @headers["BlackElo"]?.try(&.to_i?)
    end

    def white_with_elo : String
      (elo = white_elo) ? "#{white} (#{elo})" : white
    end

    def black_with_elo : String
      (elo = black_elo) ? "#{black} (#{elo})" : black
    end

    def result : String
      @headers["Result"]? || "*"
    end

    # How the game ended. The board's own verdict once the last move is
    # on the board; endings off the board — flag, resignation,
    # agreement — come from the headers and are known at every move, so
    # the coach can name them while the player browses the start.
    def outcome : String?
      if @ply == size
        if @position.checkmate?
          return "#{@position.side_to_move.opposite} wins by checkmate"
        elsif @position.stalemate?
          return "Draw by stalemate"
        elsif @position.drawn?
          return "Draw by repetition or the fifty-move rule"
        end
      end

      # The board never delivered a verdict: the game ended off it —
      # flag, resignation, agreement. The headers know how.
      termination = @headers["Termination"]?.try(&.strip)
      if termination && !termination.downcase.in?("normal", "")
        return termination
      end

      case @headers["Result"]?
      when "1-0"     then "White wins"
      when "0-1"     then "Black wins"
      when "1/2-1/2" then "Draw"
      end
    end

    private def append(move : Move, san : String) : Nil
      @moves.delete_at(@ply..) if @ply < @moves.size
      @played.delete_at(@ply + 1..) if @ply + 1 < @played.size
      @moves << san
      @played << move
      @ply += 1
    end
  end
end

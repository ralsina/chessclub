module Chessclub
  # The coach's words, split into plain words and the moves they name.
  # A move is a link to the place it was played, so the reader can go
  # there from the sentence. A name that the game never played — a square
  # the coach is talking about, say — stays plain text.
  module MoveLinks
    # One piece of a line: a word, or a move with the ply it is in.
    record Piece, text : String, ply : Int32?

    # A move as the coach writes it, with its number when it has one
    # ("11. Qc5", "13...b5") and whatever punctuation hugs it.
    MOVE_IN_TEXT = /(?:(\d+)(\.{1,3})\s*)?((?:O-O(?:-O)?|[KQBNR][a-h1-8]?x?[a-h][1-8](?:=[QRBN])?|[a-h]x?[a-h][1-8](?:=[QRBN])?|[a-h][1-8])(?:[+#])?)[!?#)*,.;:"']*/

    # Punctuation that opens a move: it belongs to the link, not to the
    # word before it.
    OPENS_MOVE = "([\"'“"

    # The line as pieces: its words, and its moves with the ply each is.
    def self.of(line : String, moves : Array(String), current_ply : Int32 = 0) : Array(Piece)
      found = [] of Piece
      plain = line.gsub("**", "").gsub("`", "")
      position = 0
      while match = MOVE_IN_TEXT.match(plain, position)
        # The match may start after an opening bracket: take it along.
        start = match.begin
        while start > position && OPENS_MOVE.includes?(plain[start - 1])
          start -= 1
        end
        add_words(found, plain[position, start - position])
        label = plain[start, match.end - start]
        hint = if (number = match[1]?) && (dots = match[2]?)
                 dots.starts_with?("..") ? number.to_i * 2 : number.to_i * 2 - 1
               end
        ply = resolve(match[3], hint, moves, current_ply)
        if ply
          found << Piece.new(label, ply)
        else
          # Not a move in this game after all: only words.
          add_words(found, label)
        end
        position = match.end
      end
      add_words(found, plain[position..]?)
      found
    end

    private def self.add_words(found : Array(Piece), text : String?) : Nil
      return if text.nil?

      text.split(/\s+/).each do |word|
        found << Piece.new(word, nil) unless word.empty?
      end
    end

    # The ply a named move is: the one its number says, or else the
    # occurrence nearest the move on the board. Nil when the game has no
    # such move — then it is only words.
    private def self.resolve(san : String, number_hint : Int32?, moves : Array(String),
                             current_ply : Int32) : Int32?
      plain = san.gsub(/[!?+#]/, "")
      if (hint = number_hint) && moves[hint - 1]?.try(&.gsub(/[!?+#]/, "")) == plain
        return hint
      end
      best = nil.as(Int32?)
      best_gap = Int32::MAX
      moves.each_with_index do |played, index|
        next unless played.gsub(/[!?+#]/, "") == plain

        gap = (index + 1 - current_ply).abs
        if gap < best_gap
          best = index + 1
          best_gap = gap
        end
      end
      best
    end
  end
end

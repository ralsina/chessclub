require "./game"

module Chessclub
  # Pure scoresheet row layout: which ply sits in the White cell and which
  # in the Black cell of each row, and the row's label. Columns stay White
  # on the left and Black on the right; a Black-to-move FEN opens with an
  # empty White cell labelled "n..." and the FEN fullmove number for later
  # rows. Pure model — specs exercise it without drawing a window.
  module Scoresheet
    record Row, label : String, white_ply : Int32?, black_ply : Int32?

    def self.rows(game : Game, max_ply : Int32 = game.size) : Array(Row)
      limit = max_ply.clamp(0, game.size)
      white_first = game.white_moves_first?
      start_num = (game.start_fen.split(' ')[5]?.try(&.to_i?) || 1).clamp(1, Int32::MAX)

      rows = [] of Row
      cur_num : Int32? = nil
      w : Int32? = nil
      b : Int32? = nil

      flush = -> do
        if n = cur_num
          label = w.nil? ? "#{n}..." : "#{n}."
          rows << Row.new(label, w, b)
        end
      end

      (1..limit).each do |ply|
        is_white = white_first ? ply.odd? : ply.even?
        num = white_first ? start_num + (ply - 1) // 2 : start_num + ply // 2
        if num != cur_num
          flush.call
          cur_num = num
          w = nil
          b = nil
        end
        if is_white
          w = ply
        else
          b = ply
        end
      end
      flush.call
      rows
    end

    # Index of the row holding `ply` (0 for the starting position), from
    # the same rows the scoresheet draws — for scroll-to-move math.
    def self.row_index_for_ply(rows : Array(Row), ply : Int32) : Int32
      return 0 if ply <= 0

      rows.index { |row| row.white_ply == ply || row.black_ply == ply } || {rows.size - 1, 0}.max
    end
  end
end

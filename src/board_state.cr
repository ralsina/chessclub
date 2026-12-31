require "./game"
require "./engine"

module Chessclub
  # One immutable snapshot of the position a review is showing: the game
  # line or a what-if branch line. Every view that describes the board —
  # strength bar, material bar, badges, score and hint arrows — reads this
  # snapshot rather than separately picking between @game and @branch.
  #
  # Pure model: no engine processes, no coach, no UI. Built by replaying
  # from the game's start FEN through the active line's moves to the cursor
  # so move number, mover, captures and side to move come from one walk.
  class BoardState
    getter fen : String
    # Position identity for matching engine answers to a board: first four
    # FEN fields (pieces, side to move, castling, en passant), so move and
    # halfmove counters cannot make the same position miss a fresh score.
    getter position_key : String
    getter position : Position
    getter side_to_move : Side
    # Side that played the move leading to the cursor (nil at the start).
    getter last_mover : Side?
    getter last_move : Move?
    getter last_move_san : String?
    # FEN right before `last_move` was played (nil at the start position).
    getter previous_fen : String?
    # Half-move number along the active line (branch.ply on a branch).
    getter ply : Int32
    # Total half-moves recorded on the active line.
    getter line_size : Int32
    getter? in_branch : Bool
    # Game ply where a what-if branch forked (nil on the main line).
    getter branch_start_ply : Int32?
    # Equivalent main-game ply for lookups that belong to the game line.
    getter game_ply : Int32
    # Full move number at the cursor (scoresheet numbering: White's move
    # and Black's reply share a number, Black-first starts on its n...).
    getter move_number : Int32
    # Full move number of the last move on the active line: the "of m" in
    # the move badge, so a 134-ply game reads as 67 moves, not 134.
    getter move_total : Int32
    # SAN moves along the active line from the game's start to the cursor.
    getter line_moves : Array(String)
    # SAN moves made on the what-if branch itself (after the fork).
    getter branch_moves : Array(String)
    getter captured_by_white : Array(Kind)
    getter captured_by_black : Array(Kind)
    # White-positive material lead in pawns (piece units, 1 pawn = 1).
    getter material_lead : Int32

    private def initialize(@fen : String, @position_key : String, @position : Position,
                           @side_to_move : Side, @last_mover : Side?, @last_move : Move?,
                           @last_move_san : String?, @previous_fen : String?, @ply : Int32, @line_size : Int32,
                           @in_branch : Bool, @branch_start_ply : Int32?, @game_ply : Int32,
                           @move_number : Int32, @move_total : Int32,
                           @line_moves : Array(String),
                           @branch_moves : Array(String), @captured_by_white : Array(Kind),
                           @captured_by_black : Array(Kind), @material_lead : Int32)
    end

    private def self.fullmove_at(white_first : Bool, start : Int32, ply : Int32) : Int32
      return start if ply <= 0

      white_first ? start + (ply - 1) // 2 : start + ply // 2
    end

    # Identity key for matching evaluations to a position.
    def self.position_key(fen : String) : String
      fen.split.first(4).join(" ")
    end

    # Builds the snapshot for `game` at its current cursor, or for the
    # what-if `branch` forked at `branch_at` when a branch is active.
    def self.of(game : Game, branch : Game? = nil, branch_at : Int32 = game.ply) : BoardState
      position = Position.new(game.start_fen)
      start_fen_fields = position.fen.split(' ')
      start_fullmove = start_fen_fields[5]?.try(&.to_i?) || 1
      start_white_first = start_fen_fields[1]? != "b"

      line_moves = [] of String
      branch_moves = [] of String
      captured_by_white = [] of Kind
      captured_by_black = [] of Kind
      last_mover : Side? = nil
      last_move : Move? = nil
      last_san : String? = nil
      previous_fen : String? = nil

      # On a branch the fork is branch_at on the game line, independent of
      # where the main game cursor currently sits; never clamp to game.ply.
      base_ply = branch ? branch_at.clamp(0, game.size) : game.ply
      in_branch = !branch.nil?
      branch_start = branch ? base_ply : nil

      walk = ->(g : Game, count : Int32) do
        played = 0
        (1..count).each do |ply|
          move = g.move_at(ply)
          break unless move
          side_before = position.side_to_move
          san = San.of(position, move)
          move_before_fen = position.fen
          break unless position.play(move)
          previous_fen = move_before_fen

          played += 1
          last_mover = side_before
          last_move = move
          last_san = san
          line_moves << san
          if captured = move.captured
            if side_before.white?
              captured_by_white << captured
            else
              captured_by_black << captured
            end
          end
        end
        played
      end

      played_base = walk.call(game, base_ply)
      line_size = game.size
      ply = played_base
      if branch
        start = line_moves.size
        branch_played = walk.call(branch, branch.ply)
        branch_moves = line_moves[start..]
        line_size = branch.size
        ply = branch_played
      end

      captured_by_white.sort_by! { |kind| Review::PIECE_VALUES[kind] }
      captured_by_black.sort_by! { |kind| Review::PIECE_VALUES[kind] }
      lead = captured_by_white.sum { |kind| Review::PIECE_VALUES[kind] } -
             captured_by_black.sum { |kind| Review::PIECE_VALUES[kind] }

      line_white_first = start_white_first
      line_start_fullmove = start_fullmove
      if branch
        branch_parts = branch.start_fen.split(' ')
        line_white_first = branch_parts[1]? != "b"
        line_start_fullmove = branch_parts[5]?.try(&.to_i?) || 1
      end

      fen = position.fen
      new(fen: fen, position_key: position_key(fen), position: position,
        side_to_move: position.side_to_move, last_mover: last_mover, last_move: last_move,
        last_move_san: last_san, previous_fen: previous_fen, ply: ply, line_size: line_size, in_branch: in_branch,
        branch_start_ply: branch_start, game_ply: in_branch ? base_ply : game.ply,
        move_number: fullmove_at(line_white_first, line_start_fullmove, ply),
        move_total: fullmove_at(line_white_first, line_start_fullmove, line_size),
        line_moves: line_moves, branch_moves: branch_moves,
        captured_by_white: captured_by_white, captured_by_black: captured_by_black,
        material_lead: lead)
    end
  end
end

require "./rules"

module Chessclub
  # Tactical threats created by one move, as orange arrows from the
  # attacking piece to the enemy piece it newly threatens. Pure geometry
  # over Position, then filtered through libchess legal moves (with the
  # mover's turn given to it) so pinned pieces never fake a threat.
  # Computed once per position by the caller — never per frame.
  module Threats
    MAX_ARROWS = 2

    VALUES = {Kind::Pawn => 1, Kind::Knight => 3, Kind::Bishop => 3,
              Kind::Rook => 5, Kind::Queen => 9, Kind::King => 3}

    KNIGHT_STEPS = [{1, 2}, {2, 1}, {2, -1}, {1, -2}, {-1, -2}, {-2, -1}, {-2, 1}, {-1, 2}]
    KING_STEPS   = [{1, 0}, {1, 1}, {0, 1}, {-1, 1}, {-1, 0}, {-1, -1}, {0, -1}, {1, -1}]
    DIAG_DIRS    = [{1, 1}, {1, -1}, {-1, 1}, {-1, -1}]
    ORTHO_DIRS   = [{1, 0}, {-1, 0}, {0, 1}, {0, -1}]

    # Up to MAX_ARROWS (attacker, target) pairs on the board AFTER `move`
    # is played from `before`. Empty while the opponent is in check.
    def self.created(before : Position, move : Move) : Array(Tuple(Square, Square))
      after = Position.new(before.fen)
      return [] of Tuple(Square, Square) unless after.play(move)
      return [] of Tuple(Square, Square) if after.in_check?

      mover = before.side_to_move
      flipped = turn_flipped_position(after, mover)
      return [] of Tuple(Square, Square) unless flipped
      legal_moves = flipped.legal_moves
      legal_targets = Set(Tuple(Square, Square)).new
      legal_moves.each { |legal_move| legal_targets << {legal_move.from, legal_move.to} }
      before_map = piece_attacks(before, mover)
      after_map = piece_attacks(after, mover)
      defended = defended_squares(after, mover.opposite)

      scored = [] of {Tuple(Square, Square), Float64}
      after_map.each do |from_square, targets|
        targets.each do |target_square|
          piece = after.piece_on(target_square) || next
          next if piece.side == mover
          pair = {from_square, target_square}
          next unless legal_targets.includes?(pair)
          next if old_targets(from_square, move, before_map).includes?(target_square)

          attacker = after.piece_on(from_square) || next
          next unless entry = candidate_entry(flipped, legal_moves, pair, attacker, piece, defended.includes?(target_square))

          scored << {pair, entry}
        end
      end

      rank_candidates(scored)
    end

    # Score for one candidate pair: 100+ if capturing it mates in one,
    # otherwise a material score, or nil when it is not a threat worth
    # drawing (e.g. attacking a defended pawn with a queen).
    private def self.candidate_entry(flipped : Position, legal_moves : Array(Move),
                                     pair : Tuple(Square, Square), attacker : Piece,
                                     target : Piece, defended : Bool) : Float64?
      target_value = VALUES[target.kind]
      attacker_value = VALUES[attacker.kind]
      if mate_capture?(flipped, legal_moves, pair)
        return 100.0 + target_value
      end

      favorable = attacker_value <= target_value || (!defended && target_value >= 3)
      return unless favorable

      target_value * 2.0 + (defended ? 0.0 : 3.0) - attacker_value * 0.5
    end

    # True when `pair` is a legal move on `flipped` that ends the game in
    # checkmate — the exact way Qh5 threatens Qxf7# on f7.
    private def self.mate_capture?(flipped : Position, legal_moves : Array(Move),
                                   pair : Tuple(Square, Square)) : Bool
      candidates = legal_moves.select { |move| move.from == pair[0] && move.to == pair[1] }
      candidates.any? do |move|
        probe = Position.new(flipped.fen)
        probe.play(move) && probe.checkmate?
      end
    end

    # Counts how many qualifying targets each attacker has; attackers
    # hitting two or more (forks) get a bonus so both prongs rank on top.
    private def self.rank_candidates(scored : Array({Tuple(Square, Square), Float64})) : Array(Tuple(Square, Square))
      counts = Hash(Square, Int32).new(0)
      scored.each { |entry| counts[entry[0][0]] += 1 }
      weighted = scored.map do |entry|
        pair, score = entry
        fork_bonus = counts[pair[0]] >= 2 ? 6.0 : 0.0
        {pair, score + fork_bonus}
      end
      weighted.sort! do |left, right|
        cmp = right[1] <=> left[1]
        next cmp unless cmp == 0

        cmp_from = (left[0][0].file * 8 + left[0][0].rank) <=> (right[0][0].file * 8 + right[0][0].rank)
        cmp_from == 0 ? (left[0][1].file * 8 + left[0][1].rank) <=> (right[0][1].file * 8 + right[0][1].rank) : cmp_from
      end
      weighted.first(MAX_ARROWS).map(&.[0])
    end

    private def self.old_targets(from_square : Square, move : Move,
                                 before_map : Hash(Square, Set(Square))) : Set(Square)
      origin = from_square == move.to ? move.from : from_square
      before_map[origin]? || Set(Square).new
    end

    # Squares each piece of `side` geometrically attacks (rays stop at
    # and include their first blocker square).
    def self.piece_attacks(position : Position, side : Side) : Hash(Square, Set(Square))
      pieces = board_pieces(position)
      occupied = Set.new(pieces.keys)
      map = {} of Square => Set(Square)
      pieces.each do |square, piece|
        map[square] = attacks_from(square, piece, occupied) if piece.side == side
      end
      map
    end

    private def self.board_pieces(position : Position) : Hash(Square, Piece)
      found = {} of Square => Piece
      8.times do |file|
        8.times do |rank|
          square = Square.new(file, rank)
          piece = position.piece_on(square)
          found[square] = piece if piece
        end
      end
      found
    end

    private def self.attacks_from(square : Square, piece : Piece, occupied : Set(Square)) : Set(Square)
      case piece.kind
      in .pawn?   then pawn_attacks(square, piece.side)
      in .knight? then step_attacks(square, KNIGHT_STEPS)
      in .king?   then step_attacks(square, KING_STEPS)
      in .bishop? then ray_attacks(square, DIAG_DIRS, occupied)
      in .rook?   then ray_attacks(square, ORTHO_DIRS, occupied)
      in .queen?  then ray_attacks(square, DIAG_DIRS + ORTHO_DIRS, occupied)
      end
    end

    private def self.pawn_attacks(square : Square, side : Side) : Set(Square)
      result = Set(Square).new
      dir = side.white? ? 1 : -1
      {-1, 1}.each do |file_delta|
        file = square.file + file_delta
        rank = square.rank + dir
        result << Square.new(file, rank) if on_board?(file, rank)
      end
      result
    end

    private def self.step_attacks(square : Square, steps : Array(Tuple(Int32, Int32))) : Set(Square)
      result = Set(Square).new
      steps.each do |file_delta, rank_delta|
        file = square.file + file_delta
        rank = square.rank + rank_delta
        result << Square.new(file, rank) if on_board?(file, rank)
      end
      result
    end

    private def self.ray_attacks(square : Square, dirs : Array(Tuple(Int32, Int32)), occupied : Set(Square)) : Set(Square)
      result = Set(Square).new
      dirs.each do |file_delta, rank_delta|
        file = square.file + file_delta
        rank = square.rank + rank_delta
        while on_board?(file, rank)
          step_square = Square.new(file, rank)
          result << step_square
          break if occupied.includes?(step_square)
          file += file_delta
          rank += rank_delta
        end
      end
      result
    end

    private def self.on_board?(file : Int32, rank : Int32) : Bool
      file.in?(0..7) && rank.in?(0..7)
    end

    private def self.defended_squares(position : Position, defender : Side) : Set(Square)
      result = Set(Square).new
      piece_attacks(position, defender).each_value { |targets| targets.each { |target| result << target } }
      result
    end

    # Capture/move pairs the mover could legally play next if given the
    # turn on `after` (pinned pieces excluded by libchess). En-passant is
    # cleared because mover just passed its own previous move.
    private def self.turn_flipped_position(after : Position, mover : Side) : Position?
      fields = after.fen.split(' ')
      fields[1] = mover.white? ? "w" : "b"
      fields[3] = "-"
      Position.new(fields.join(' '))
    rescue ArgumentError
      nil
    end
  end
end

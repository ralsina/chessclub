# MIT License
#
# Copyright (c) 2000 Adrien M. Regimbald
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in
# all copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.

require "./engine"
require "./rules"

module Chessclub
  # The engine to use: stockfish when it can be found, the built-in faile
  # otherwise — so the app analyzes out of the box, with nothing
  # installed. An explicit choice is honored: faile always works; a
  # stockfish that cannot be found raises, so the review can say so.
  class EngineBase
    def self.build(preferred : String = "auto", multipv : Int32 = 3) : EngineBase
      case preferred.downcase
      when "faile"
        FaileEngine.new(multipv: multipv)
      when "stockfish"
        Engine.new(multipv: multipv)
      else
        begin
          Engine.new(multipv: multipv)
        rescue Engine::Error
          FaileEngine.new(multipv: multipv)
        end
      end
    end
  end

  # The built-in engine: a Crystal port of Faile 1.4.4's evaluation and
  # search (Adrien Regimbald's faile, MIT, as above). The board work —
  # move generation, play and take-backs — is left to the libchess
  # Position the whole app already uses; this class keeps a mirror of
  # the board (a piece array, king squares, piece counts) alongside it,
  # which the evaluation reads, and which make/unmake update from the
  # Move deltas. There is no protocol: the window and the analyst call
  # it directly, through the EngineBase contract.
  #
  # It is deliberately simple — 2000-era knowledge, one core — and
  # plays accordingly; it is here so that a review never needs a
  # download, not to replace a real engine.
  class FaileEngine < EngineBase
    NAME = "faile"
    # The honest ceiling: a whole-game review must stay minutes, not
    # hours, in the unoptimized build the app ships as.
    MAX_DEPTH =         8
    INF       = 1_000_000
    # The recursion stops growing here, so mate scores, killers and the
    # pv rows stay bounded.
    MAX_PLY  = 34
    NULL_RED =  2
    # faile's qsearch is entered with this, so it runs until quiet.
    QS_DEPTH  = 30
    MIN_DEPTH =  3
    # The search is time-bound: every position gets this long, however
    # deep that turns out to be, so a whole-game review stays minutes
    # in the unoptimized build the app ships as. The depth above is
    # only a ceiling for the positions time does not stop first.
    TIME_PER_POSITION = 1.0.seconds
    # The transposition table is capped: past this many entries it is
    # cleared, which no reachable depth approaches.
    TT_MAX = 1_500_000

    # faile's piece codes: the mirror array holds these.
    EMPTY =  0
    WP    =  1
    BP    =  2
    WN    =  3
    BN    =  4
    WK    =  5
    BK    =  6
    WR    =  7
    BR    =  8
    WQ    =  9
    BQ    = 10
    WB    = 11
    BB    = 12

    HEAVY_CODES = [WN, BN, WB, BB, WR, BR, WQ, BQ]

    # Ordering values, one per piece code: what capturing it gains.
    CAP_VALUES = [0, 100, 100, 310, 310, 0, 0, 500, 500, 955, 955, 325, 325, 0]

    # The positional tables, transcribed from faile's eval.c. Each is 64
    # entries written rank 1 through rank 8 — the same order the square
    # index runs in — with the columns a through h. The black tables
    # carry their mirroring in the data, not the indexing.
    BISHOP_TABLE = [
      -5, -5, -5, -5, -5, -5, -5, -5,
      -5, 10, 5, 10, 10, 5, 10, -5,
      -5, 5, 3, 12, 12, 3, 5, -5,
      -5, 3, 12, 3, 3, 12, 3, -5,
      -5, 3, 12, 3, 3, 12, 3, -5,
      -5, 5, 3, 12, 12, 3, 5, -5,
      -5, 10, 5, 10, 10, 5, 10, -5,
      -5, -5, -5, -5, -5, -5, -5, -5,
    ]

    KNIGHT_TABLE = [
      -10, -5, -5, -5, -5, -5, -5, -10,
      -5, 0, 0, 3, 3, 0, 0, -5,
      -5, 0, 5, 5, 5, 5, 0, -5,
      -5, 0, 5, 10, 10, 5, 0, -5,
      -5, 0, 5, 10, 10, 5, 0, -5,
      -5, 0, 5, 5, 5, 5, 0, -5,
      -5, 0, 0, 3, 3, 0, 0, -5,
      -10, -5, -5, -5, -5, -5, -5, -10,
    ]

    WHITE_PAWN_TABLE = [
      0, 0, 0, 0, 0, 0, 0, 0,
      0, 0, 0, -5, -5, 0, 0, 0,
      1, 2, 3, 4, 4, 3, 2, 1,
      2, 4, 6, 8, 8, 6, 4, 2,
      3, 6, 9, 12, 12, 9, 6, 3,
      4, 8, 12, 16, 16, 12, 8, 4,
      5, 10, 15, 20, 20, 15, 10, 5,
      0, 0, 0, 0, 0, 0, 0, 0,
    ]

    BLACK_PAWN_TABLE = [
      0, 0, 0, 0, 0, 0, 0, 0,
      5, 10, 15, 20, 20, 15, 10, 5,
      4, 8, 12, 16, 16, 12, 8, 4,
      3, 6, 9, 12, 12, 9, 6, 3,
      2, 4, 6, 8, 8, 6, 4, 2,
      1, 2, 3, 4, 4, 3, 2, 1,
      0, 0, 0, -5, -5, 0, 0, 0,
      0, 0, 0, 0, 0, 0, 0, 0,
    ]

    WHITE_KING_TABLE = [
      2, 10, 4, 0, 0, 7, 10, 2,
      -3, -3, -5, -5, -5, -5, -3, -3,
      -5, -5, -8, -8, -8, -8, -5, -5,
      -8, -8, -13, -13, -13, -13, -8, -8,
      -13, -13, -21, -21, -21, -21, -13, -13,
      -21, -21, -34, -34, -34, -34, -21, -21,
      -34, -34, -55, -55, -55, -55, -34, -34,
      -55, -55, -89, -89, -89, -89, -55, -55,
    ]

    BLACK_KING_TABLE = [
      -55, -55, -89, -89, -89, -89, -55, -55,
      -34, -34, -55, -55, -55, -55, -34, -34,
      -21, -21, -34, -34, -34, -34, -21, -21,
      -13, -13, -21, -21, -21, -21, -13, -13,
      -8, -8, -13, -13, -13, -13, -8, -8,
      -5, -5, -8, -8, -8, -8, -5, -5,
      -3, -3, -5, -5, -5, -5, -3, -3,
      2, 10, 4, 0, 0, 7, 10, 2,
    ]

    END_KING_TABLE = [
      -5, -3, -1, 0, 0, -1, -3, -5,
      -3, 5, 5, 5, 5, 5, 5, -3,
      -1, 5, 10, 10, 10, 10, 5, -1,
      0, 5, 10, 15, 15, 10, 5, 0,
      0, 5, 10, 15, 15, 10, 5, 0,
      -1, 5, 10, 10, 10, 10, 5, -1,
      -3, 5, 5, 5, 5, 5, 5, -3,
      -5, -3, -1, 0, 0, -1, -3, -5,
    ]

    # faile's rev_rank: the rank seen from the other side.
    REV_RANK = [0, 8, 7, 6, 5, 4, 3, 2, 1]

    # The per-phase weights of the opening and middlegame walks, where
    # faile's opn_eval and mid_eval are the same walk with different
    # numbers. The endgame is its own walk.
    record Weights, backwards : Int32, backwards_first : Int32, isolated : Int32,
      exposed_backwards : Int32, exposed_isolated : Int32, doubled : Int32,
      passed : Int32, passed_connected : Int32, rook_seventh : Int32,
      castled : Int32, king_moved : Int32, king_open : Int32,
      shield_near : Int32, shield_wide : Int32, shield_bare : Int32,
      blocked : Int32, storm : Int32, storm_line : Int32, storm_side : Int32

    OPENING = Weights.new(
      backwards: 3, backwards_first: 0, isolated: 2,
      exposed_backwards: 3, exposed_isolated: 5, doubled: 2,
      passed: 1, passed_connected: 10, rook_seventh: 8,
      castled: 12, king_moved: 4, king_open: 6,
      shield_near: 5, shield_wide: 4, shield_bare: 8,
      blocked: 7, storm: 1, storm_line: 6, storm_side: 4)

    MIDDLEGAME = Weights.new(
      backwards: 5, backwards_first: 5, isolated: 3,
      exposed_backwards: 4, exposed_isolated: 8, doubled: 2,
      passed: 2, passed_connected: 15, rook_seventh: 8,
      castled: 20, king_moved: 7, king_open: 8,
      shield_near: 8, shield_wide: 7, shield_bare: 12,
      blocked: 5, storm: 3, storm_line: 8, storm_side: 6)

    ENDOG = Weights.new(
      backwards: 8, backwards_first: 8, isolated: 5,
      exposed_backwards: 3, exposed_isolated: 5, doubled: 3,
      passed: 3, passed_connected: 18, rook_seventh: 12,
      castled: 0, king_moved: 0, king_open: 0,
      shield_near: 0, shield_wide: 0, shield_bare: 0,
      blocked: 0, storm: 0, storm_line: 0, storm_side: 0)

    # A stored transposition-table entry.
    record TtEntry, depth : Int32, score : Int32, flag : Int8, move : Int32
    EXACT   = 2_i8
    U_BOUND = 3_i8
    L_BOUND = 4_i8

    # What the table told the search to do.
    enum Probe
      Nothing
      Exact
      Upper
      Lower
      AvoidNull
    end

    # One root move's verdict while an iteration is collected.
    record RootLine, move : Int32, score : Int32, pv : Array(Int32)

    # Zobrist tables, generated once from a fixed seed so a position
    # always hashes the same.
    ZOBRIST_PIECE = begin
      random = Random.new(0xC0FFEE)
      Array.new(13) { Array.new(64) { random.next_u } }
    end
    ZOBRIST_SIDE   = Random.new(0xC0FFEE).next_u
    ZOBRIST_CASTLE = begin
      random = Random.new(0xBEEF)
      Array.new(4) { random.next_u }
    end
    ZOBRIST_EP = begin
      random = Random.new(0xDADA)
      Array.new(64) { random.next_u }
    end

    # Nodes searched by the last run, for the benchmark.
    def node_count : Int64
      @nodes
    end

    getter name : String = NAME

    # The mirror's view of itself, for the spec suite to check the
    # make/unmake bookkeeping against libchess.
    def state_debug : Array(Int32)
      @squares.dup
    end

    def square_debug(index : Int32) : Int32
      @squares[index]
    end

    def hash_debug : UInt64
      @hash
    end

    def recomputed_hash_debug : UInt64
      compute_hash
    end

    def code_debug(piece : Piece) : Int32
      piece_code(piece)
    end

    def max_depth : Int32
      MAX_DEPTH
    end

    # The port's own identity: bump when the search's answers would
    # change (tables, weights, rule tweaks).
    FINGERPRINT = "faile-builtin-v1"

    def fingerprint : String
      FINGERPRINT
    end

    # The libchess position the mirror walks alongside; `active` is the
    # same position except inside a null-move subtree, where the board
    # is unchanged but the side to move has been flipped by hand.
    @position : Position = Position.new
    @active : Position = Position.new
    # The mirror: one faile piece code per square, index rank * 8 + file.
    @squares : Array(Int32) = Array.new(64, EMPTY)
    @wking : Int32 = 4
    @bking : Int32 = 60
    # Knights, bishops, rooks and queens on the board: faile's phase counter.
    @heavy_count : Int32 = 0
    # Castling rights, read the way faile reads them: king and rook both
    # still on their starting squares. Order: wK, wQ, bK, bQ.
    @rights : Array(Bool) = [true, true, true, true]
    # The square behind a double push, square-indexed, or -1.
    @ep : Int32 = -1
    @hash : UInt64 = 0
    # The halfmove clock, from the fen.
    @fifty : Int32 = 0
    # Every position of the current line, for repetition draws.
    @line_hashes : Array(UInt64) = [] of UInt64

    # Search state, one search at a time per instance.
    @nodes : Int64 = 0
    @ply : Int32 = 0
    @i_depth : Int32 = 0
    # Set on the window's thread, read inside the search.
    @stop : Atomic(Bool) = Atomic(Bool).new(false)
    # When the current think() must stop, however deep it has got.
    @deadline : Time::Instant = Time.instant
    @stop_seen : Bool = false
    @searching_pv : Bool = false
    @root_heavy_count : Int32 = 0
    @history : Array(Array(Int32)) = Array.new(64) { Array.new(64, 0) }
    @pv : Array(Array(Int32)) = Array.new(MAX_PLY + 12) { Array.new(MAX_PLY + 12, -1) }
    @pv_length : Array(Int32) = Array.new(MAX_PLY + 2, 0)
    @killer1 : Array(Int32) = Array.new(MAX_PLY + 12, -1)
    @killer2 : Array(Int32) = Array.new(MAX_PLY + 12, -1)
    @killer3 : Array(Int32) = Array.new(MAX_PLY + 12, -1)
    @killer_scores : Array(Int32) = Array.new(MAX_PLY + 12, -INF)
    @killer_scores2 : Array(Int32) = Array.new(MAX_PLY + 12, -INF)
    @tt : Hash(UInt64, TtEntry) = {} of UInt64 => TtEntry

    # The state an unmake restores.
    @undo_ep : Array(Int32) = [] of Int32
    @undo_fifty : Array(Int32) = [] of Int32
    @undo_hash : Array(UInt64) = [] of UInt64
    @undo_active : Array(Position) = [] of Position
    @undo_moves : Array(Move) = [] of Move

    # The finished evaluation, handed over by poll exactly once.
    @result : Evaluation? = nil
    @failure : String? = nil
    @lock : Mutex = Mutex.new
    @task : Fiber::ExecutionContext::Isolated? = nil
    # Set on the search's thread, read on the window's.
    @running : Atomic(Bool) = Atomic(Bool).new(false)
    @closed : Bool = false

    def initialize(@multipv : Int32 = 3)
      # Searches run on an Isolated context's pooled thread, which returns
      # to the pool when the search finishes (no persistent worker thread).
      @active = @position
    end

    # Rates `fen`, searching `depth` plies deep. A second ask while one
    # is running waits it out, the way Engine#evaluate stops a busy
    # stockfish.
    def evaluate(fen : String, depth : Int32) : Nil
      return if @closed

      wait_search_done
      @lock.synchronize do
        @result = nil
        @failure = nil
      end
      @stop.set(false)
      depth = depth.clamp(1, MAX_DEPTH)
      @running.set(true)
      @task = Fiber::ExecutionContext::Isolated.new("faile") do
        begin
          evaluation = think(fen, depth)
          @lock.synchronize { @result = evaluation }
        rescue ex : Exception
          @lock.synchronize { @failure = ex.message || "the search failed" }
        end
        @running.set(false)
      end
    end

    # The finished evaluation, once; nil while the engine thinks. A
    # failed search surfaces as an Engine::Error, which the window's
    # poll loop already turns into the engine-off alert.
    def poll : Evaluation?
      @lock.synchronize do
        raise Engine::Error.new(@failure) if @failure
        done = @result
        @result = nil
        done
      end
    end

    def close : Nil
      wait_search_done
      @closed = true
    end

    # Clears the transposition table between analyzed games so verdicts
    # match a cold engine's (see Engine#new_game).
    def new_game : Nil
      wait_search_done
      @lock.synchronize { @tt.clear }
    end

    private def wait_search_done : Nil
      @stop.set(true)
      deadline = Time.instant + 30.seconds
      while @running.get && Time.instant < deadline
        sleep 2.milliseconds
      end
      # Join the search fiber so its thread is back in the pool before
      # another search starts.
      @task.try(&.wait)
      @task = nil
    end

    # ------------------------------------------------------------------
    # The board mirror

    # Sets the mirror up from a fen, walking the libchess position.
    def setup(fen : String) : Nil
      @position = Position.new(fen)
      @active = @position
      64.times do |index|
        square = Square.new(index % 8, index // 8)
        @squares[index] = piece_code(@position.piece_on(square))
      end
      @wking = @squares.index(WK) || 4
      @bking = @squares.index(BK) || 60
      @heavy_count = @squares.count { |code| HEAVY_CODES.includes?(code) }
      # faile's start_piece_count is set when the search begins; it is
      # the position's own count outside one.
      @root_heavy_count = @heavy_count
      @rights = rights_from_squares
      @ep = -1
      @fifty = fifty_of(@position.fen)
      @hash = compute_hash
      @line_hashes = [@hash]
    end

    # faile reads the castling rights off the starting squares: a right
    # exists while its king and its rook are both still home.
    private def rights_from_squares : Array(Bool)
      [
        @squares[4] == WK && @squares[7] == WR,
        @squares[4] == WK && @squares[0] == WR,
        @squares[60] == BK && @squares[63] == BR,
        @squares[60] == BK && @squares[56] == BR,
      ]
    end

    private def fifty_of(fen : String) : Int32
      fen.split(' ')[4]?.try(&.to_i?) || 0
    end

    private def piece_code(piece : Piece?) : Int32
      return EMPTY unless piece

      white = piece.side.white?
      case piece.kind
      when .pawn?   then white ? WP : BP
      when .knight? then white ? WN : BN
      when .bishop? then white ? WB : BB
      when .rook?   then white ? WR : BR
      when .queen?  then white ? WQ : BQ
      else               white ? WK : BK
      end
    end

    # A move's compact key: origin, target and promotion in one Int32.
    private def move_key(move : Move) : Int32
      key = (move.from.rank * 8 + move.from.file) |
            ((move.to.rank * 8 + move.to.file) << 6)
      if promotion = move.promotion
        key |= promotion.value << 12
      end
      key
    end

    private def key_origin(key : Int32) : Int32
      key & 63
    end

    private def key_target(key : Int32) : Int32
      (key >> 6) & 63
    end

    private def key_uci(key : Int32) : String
      origin = key_origin(key)
      target = key_target(key)
      from = Square.new(origin % 8, origin // 8)
      to = Square.new(target % 8, target // 8)
      text = "#{from}#{to}"
      code = key >> 12
      text += San::PROMOTION_FILES[Kind.from_value(code)] if code > 0
      text
    end

    # Plays `move` on the active position and the mirror together.
    def make(move : Move) : Nil
      # The position being left is the line's next repetition entry.
      @line_hashes.push(@hash)

      key = move_key(move)
      from = key_origin(key)
      to = key_target(key)
      piece = @squares[from]

      # Everything position-wide comes off the hash first: the old en
      # passant and the old rights.
      @hash ^= ZOBRIST_EP[@ep] if @ep >= 0
      @rights.each_with_index do |right, index|
        @hash ^= ZOBRIST_CASTLE[index] if right
      end

      if move.type.en_passant?
        # The pawn taken sits beside the target, on the mover's own rank.
        victim = move.from.rank * 8 + move.to.file
        @hash ^= ZOBRIST_PIECE[@squares[victim]][victim]
        @squares[victim] = EMPTY
      elsif move.captured
        @hash ^= ZOBRIST_PIECE[@squares[to]][to]
      end

      @squares[from] = EMPTY
      landed = piece
      if promotion = move.promotion
        landed = piece_code(Piece.new(@active.side_to_move, promotion))
        @heavy_count += 1
      end
      @squares[to] = landed
      @hash ^= ZOBRIST_PIECE[piece][from] ^ ZOBRIST_PIECE[landed][to]

      if piece == WK
        @wking = to
      elsif piece == BK
        @bking = to
      end

      # A castling move carries its rook along.
      if move.castling?
        rook_from, rook_to, rook_code = castle_rook(move)
        @squares[rook_from] = EMPTY
        @squares[rook_to] = rook_code
        @hash ^= ZOBRIST_PIECE[rook_code][rook_from] ^ ZOBRIST_PIECE[rook_code][rook_to]
      end

      # The rights die when the king or a corner rook moves, or a corner
      # is captured — faile reads them off the same squares.
      @rights[0] = false if from == 4 || to == 4 || from == 7 || to == 7
      @rights[1] = false if from == 4 || to == 4 || from == 0 || to == 0
      @rights[2] = false if from == 60 || to == 60 || from == 63 || to == 63
      @rights[3] = false if from == 60 || to == 60 || from == 56 || to == 56

      @ep = if move.type.double_push?
              rank = move.from.rank + (@active.side_to_move.white? ? 1 : -1)
              rank * 8 + move.to.file
            else
              -1
            end

      # And the new position-wide state goes back on.
      @hash ^= ZOBRIST_EP[@ep] if @ep >= 0
      @rights.each_with_index do |right, index|
        @hash ^= ZOBRIST_CASTLE[index] if right
      end
      @hash ^= ZOBRIST_SIDE

      @fifty = move.capturing? || piece == WP || piece == BP ? 0 : @fifty + 1
      @active.play(move)
    end

    # The rook's corner, midpoint and code for a castling move.
    private def castle_rook(move : Move) : {Int32, Int32, Int32}
      white = @active.side_to_move.white?
      kingside = move.to.file == 6
      if white
        kingside ? {7, 5, WR} : {0, 3, WR}
      else
        kingside ? {63, 61, BR} : {56, 59, BR}
      end
    end

    # Plays the move, remembering the state an unmake restores.
    def make_tracked(move : Move) : Nil
      @undo_ep.push(@ep)
      @undo_fifty.push(@fifty)
      @undo_hash.push(@hash)
      @undo_active.push(@active)
      @undo_moves.push(move)
      make(move)
    end

    # Takes the last move back, on the active position and the mirror.
    def unmake : Nil
      move = @undo_moves.pop?
      @active.undo
      @ep = @undo_ep.pop
      @fifty = @undo_fifty.pop
      @hash = @undo_hash.pop
      @active = @undo_active.pop
      @line_hashes.pop
      return unless move

      from = move.from.rank * 8 + move.from.file
      to = move.to.rank * 8 + move.to.file
      piece = @squares[to]

      # A promotion undoes to a pawn; anything else moves home as it is.
      @squares[from] = move.promoting? ? (@active.side_to_move.white? ? WP : BP) : piece
      @squares[to] = EMPTY

      if move.type.en_passant?
        victim = move.from.rank * 8 + move.to.file
        @squares[victim] = @active.side_to_move.white? ? BP : WP
      elsif captured = move.captured
        @squares[to] = piece_code(Piece.new(@active.side_to_move.opposite, captured))
      end

      if @squares[from] == WK
        @wking = from
      elsif @squares[from] == BK
        @bking = from
      end

      if move.castling?
        rook_from, rook_to, rook_code = castle_rook(move)
        @squares[rook_from] = rook_code
        @squares[rook_to] = EMPTY
      end

      # A promotion's extra heavy piece comes off again.
      @heavy_count -= 1 if move.promoting?
    end

    # A repetition draw, read the way faile's is_draw reads it: any
    # earlier occurrence of the position in the current line counts —
    # nobody is made worse off by repeating.
    def draw_by_repetition? : Bool
      current = @hash
      seen = 0
      @line_hashes.each do |hash|
        seen += 1 if hash == current
      end
      seen >= 2
    end

    private def compute_hash : UInt64
      hash = 0_u64
      64.times do |index|
        hash ^= ZOBRIST_PIECE[@squares[index]][index] if @squares[index] != EMPTY
      end
      hash ^= ZOBRIST_EP[@ep] if @ep >= 0
      @rights.each_with_index do |right, index|
        hash ^= ZOBRIST_CASTLE[index] if right
      end
      hash ^= ZOBRIST_SIDE if @active.side_to_move.black?
      hash
    end

    # ------------------------------------------------------------------
    # The evaluation

    # The position's score, from the side to move's point of view —
    # faile's convention, which the negamax search speaks natively.
    def eval_position : Int32
      score = if @heavy_count > 11
                phase_eval(OPENING)
              elsif @heavy_count < 5
                end_eval
              else
                phase_eval(MIDDLEGAME)
              end
      @active.side_to_move.white? ? score : -score
    end

    # The pawn file counts and the backmost pawn of each file, shared by
    # all phases. Files are offset by one so the a- and h-files have
    # neighbours; the sentinels stand in for "no pawn on this file".
    private def pawn_analysis : {Array(Int32), Array(Int32), Array(Int32), Array(Int32)}
      white_counts = Array.new(11, 0)
      black_counts = Array.new(11, 0)
      white_back = Array.new(11, 7)
      black_back = Array.new(11, 2)
      64.times do |index|
        code = @squares[index]
        next unless code == WP || code == BP

        file = index % 8 + 1
        rank = index // 8 + 1
        if code == WP
          white_counts[file] += 1
          white_back[file] = rank if rank < white_back[file]
        else
          black_counts[file] += 1
          black_back[file] = rank if rank > black_back[file]
        end
      end
      {white_counts, black_counts, white_back, black_back}
    end

    # faile's opn_eval and mid_eval: the same walk with different
    # weights, both kings still needing cover.
    private def phase_eval(weights : Weights) : Int32
      white_counts, black_counts, white_back, black_back = pawn_analysis
      score = 0

      64.times do |index|
        code = @squares[index]
        next if code == EMPTY

        file = index % 8 + 1
        rank = index // 8 + 1
        case code
        when WP
          score += 100 + WHITE_PAWN_TABLE[index]
          score += pawn_terms(index, rank, file, white: true, weights: weights,
            own: white_counts, enemy: black_counts, own_back: white_back,
            enemy_back: black_back)
        when BP
          score -= 100 + BLACK_PAWN_TABLE[index]
          score -= pawn_terms(index, rank, file, white: false, weights: weights,
            own: black_counts, enemy: white_counts, own_back: black_back,
            enemy_back: white_back)
        when WN
          score += 310 + KNIGHT_TABLE[index]
        when BN
          score -= 310 + KNIGHT_TABLE[index]
        when WB
          score += 325 + BISHOP_TABLE[index]
        when BB
          score -= 325 + BISHOP_TABLE[index]
        when WR
          score += 500
          score += rook_terms(rank, file, white: true, weights: weights,
            own: white_counts, enemy: black_counts)
        when BR
          score -= 500
          score -= rook_terms(rank, file, white: false, weights: weights,
            own: black_counts, enemy: white_counts)
        when WQ
          score += 900
          score -= queen_penalty(index, white: true) if weights == OPENING
        when BQ
          score -= 900
          score += queen_penalty(index, white: false) if weights == OPENING
        when WK
          score += king_terms(index, rank, file, white: true, weights: weights,
            own: white_counts, own_back: white_back)
        when BK
          score -= king_terms(index, rank, file, white: false, weights: weights,
            own: black_counts, own_back: black_back)
        end
      end

      score -= blocked_centers(weights)
      score += pawn_storms(weights, white_back, black_back) if kings_apart?

      # Encourage trading when ahead — faile's material-attraction trick.
      if score > 90 && @root_heavy_count < @heavy_count
        score += 10
      elsif score < 90 && @root_heavy_count < @heavy_count
        score -= 10
      end

      score
    end

    # One pawn's structure terms, white's point of view — the caller
    # adds them for a white pawn and subtracts them for a black one.
    private def pawn_terms(index : Int32, rank : Int32, file : Int32, white : Bool,
                           weights : Weights, own : Array(Int32), enemy : Array(Int32),
                           own_back : Array(Int32), enemy_back : Array(Int32)) : Int32
      score = 0
      backwards = false
      isolated = false

      behind = white ? (own_back[file - 1] > rank && own_back[file + 1] > rank) : (own_back[file - 1] < rank && own_back[file + 1] < rank)
      if behind
        # The opening forgives a backwards pawn still on its start rank.
        start_rank = white ? 2 : 7
        score -= weights.backwards_first if rank == start_rank
        score -= weights.backwards if rank != start_rank
        if own[file - 1].zero? && own[file + 1].zero?
          score -= weights.isolated
          isolated = true
        end
      end

      # Weak and exposed when no enemy pawn opposes the file.
      if enemy[file].zero?
        score -= weights.exposed_backwards if backwards
        score -= weights.exposed_isolated if isolated
      end

      score -= weights.doubled * (own[file] - 1) if own[file] > 1

      # Passed: nothing on the file ahead, and no enemy pawn beside it
      # further on. The bonus rides the table value of the square.
      table = white ? WHITE_PAWN_TABLE[index] : BLACK_PAWN_TABLE[index]
      ahead_of = white ? (rank >= enemy_back[file - 1] && rank >= enemy_back[file + 1]) : (rank <= enemy_back[file - 1] && rank <= enemy_back[file + 1])
      if enemy[file].zero? && ahead_of
        score += weights.passed * table.abs
        score += weights.passed_connected unless isolated
      end

      score
    end

    private def rook_terms(rank : Int32, file : Int32, white : Bool, weights : Weights,
                           own : Array(Int32), enemy : Array(Int32)) : Int32
      score = 0
      seventh = white ? 7 : 2
      score += weights.rook_seventh if rank == seventh
      if own[file].zero?
        score += 5
        score += 3 if enemy[file].zero?
      end
      score
    end

    # A queen out from home while its wings' minors are still home costs
    # a little development tempo (the opening's penalty only).
    private def queen_penalty(index : Int32, white : Bool) : Int32
      home = white ? 3 : 59
      return 0 if index == home

      minors_home = white ? (@squares[1] == WN || @squares[6] == WN ||
                             @squares[2] == WB || @squares[5] == WB) : (@squares[57] == BN || @squares[62] == BN ||
                                                                        @squares[58] == BB || @squares[61] == BB)
      minors_home ? -4 : 0
    end

    private def king_terms(index : Int32, rank : Int32, file : Int32, white : Bool,
                           weights : Weights, own : Array(Int32),
                           own_back : Array(Int32)) : Int32
      score = white ? WHITE_KING_TABLE[index] : BLACK_KING_TABLE[index]

      castled = white ? (index == 6 || index == 2) : (index == 62 || index == 58)
      home = white ? 4 : 60
      if castled
        score += weights.castled
      elsif index != home
        score -= weights.king_moved
        score -= weights.king_open if own[file].zero?
      end

      # The pawn shield: how far the cover sits from the king, or the
      # bare-king penalty. faile weighs the king's own file a little
      # more than its neighbours.
      score += shield_term(rank, file, white, own, own_back, 0, weights.shield_near, weights.shield_bare)
      score += shield_term(rank, file, white, own, own_back, 1, weights.shield_wide, weights.shield_bare)
      score += shield_term(rank, file, white, own, own_back, -1, weights.shield_wide, weights.shield_bare)

      score
    end

    # One file of the pawn shield, `offset` files from the king's. The
    # shield sits behind the king: ahead of white's, behind black's.
    private def shield_term(rank : Int32, file : Int32, white : Bool, own : Array(Int32),
                            own_back : Array(Int32), offset : Int32,
                            weight : Int32, bare : Int32) : Int32
      back = own_back[file + offset]
      covered = white ? rank < back : rank > back
      return -bare unless own[file + offset] > 0 && covered

      distance = white ? back - rank - 1 : rank - back - 1
      -(weight * distance)
    end

    private def blocked_centers(weights : Weights) : Int32
      score = 0
      score -= weights.blocked if @squares[11] == WP && @squares[19] != EMPTY
      score -= weights.blocked if @squares[12] == WP && @squares[20] != EMPTY
      score += weights.blocked if @squares[51] == BP && @squares[43] != EMPTY
      score += weights.blocked if @squares[52] == BP && @squares[44] != EMPTY
      score
    end

    private def kings_apart? : Bool
      (wking_file - bking_file).abs > 2
    end

    private def wking_file : Int32
      @wking % 8 + 1
    end

    private def bking_file : Int32
      @bking % 8 + 1
    end

    private def pawn_storms(weights : Weights, white_back : Array(Int32),
                            black_back : Array(Int32)) : Int32
      _, _, white_counts, black_counts = pawn_analysis
      score = 0

      # Black pawns marching at the white king, white at the black.
      score -= weights.storm * (REV_RANK[black_back[wking_file]] - 2)
      score -= weights.storm * (REV_RANK[black_back[wking_file + 1]] - 2)
      score -= weights.storm * (REV_RANK[black_back[wking_file - 1]] - 2)
      score += weights.storm * (white_back[bking_file] - 2)
      score += weights.storm * (white_back[bking_file + 1] - 2)
      score += weights.storm * (white_back[bking_file - 1] - 2)

      # Lines opened toward each king.
      score -= weights.storm_line if black_counts[wking_file].zero?
      score -= weights.storm_side if black_counts[wking_file + 1].zero?
      score -= weights.storm_side if black_counts[wking_file - 1].zero?
      score += weights.storm_line if white_counts[bking_file].zero?
      score += weights.storm_side if white_counts[bking_file + 1].zero?
      score += weights.storm_side if white_counts[bking_file - 1].zero?

      score
    end

    # The endgame: the king comes out, pawn structure decides.
    private def end_eval : Int32
      white_counts, black_counts, white_back, black_back = pawn_analysis
      weights = ENDOG
      score = 0

      64.times do |index|
        code = @squares[index]
        next if code == EMPTY

        file = index % 8 + 1
        rank = index // 8 + 1
        case code
        when WP
          score += 100 + WHITE_PAWN_TABLE[index]
          score += pawn_terms(index, rank, file, white: true, weights: weights,
            own: white_counts, enemy: black_counts, own_back: white_back,
            enemy_back: black_back)
        when BP
          score -= 100 + BLACK_PAWN_TABLE[index]
          score -= pawn_terms(index, rank, file, white: false, weights: weights,
            own: black_counts, enemy: white_counts, own_back: black_back,
            enemy_back: white_back)
        when WN
          score += 310 + KNIGHT_TABLE[index]
        when BN
          score -= 310 + KNIGHT_TABLE[index]
        when WB
          score += 325 + BISHOP_TABLE[index]
        when BB
          score -= 325 + BISHOP_TABLE[index]
        when WR
          score += 500
          score += rook_terms(rank, file, white: true, weights: weights,
            own: white_counts, enemy: black_counts)
        when BR
          score -= 500
          score -= rook_terms(rank, file, white: false, weights: weights,
            own: black_counts, enemy: white_counts)
        when WQ then score += 900
        when BQ then score -= 900
        when WK then score += END_KING_TABLE[index]
        when BK then score -= END_KING_TABLE[index]
        end
      end

      if score > 90 && @root_heavy_count < @heavy_count
        score += 10
      elsif score < 90 && @root_heavy_count < @heavy_count
        score -= 10
      end

      score
    end

    # ------------------------------------------------------------------
    # The search

    private def stopped? : Bool
      @stop_seen
    end

    private def search(alpha : Int32, beta : Int32, depth : Int32, do_null : Bool) : Int32
      # Out of room, or out of time: a quiet stand-pat, or the abort
      # signal zero that faile uses.
      return eval_position if @ply >= MAX_PLY
      if (@nodes & 4095).zero? && (@stop.get || Time.instant >= @deadline)
        @stop_seen = true
        return 0
      end
      @nodes += 1

      return 0 if draw_by_repetition?

      @pv_length[@ply] = @ply

      # What the transposition table knows about this node.
      table_move, verdict, table_score = probe_tt(alpha, beta, depth)
      return table_score if verdict.exact? || verdict.upper? || verdict.lower?
      do_null = false if verdict.avoid_null?

      i_alpha = alpha
      extensions = 0

      if @active.in_check?
        extensions += 1 if @ply < MAX_PLY + 1
      elsif do_null && @heavy_count >= 5 && depth >= NULL_RED + 1
        null_score = null_move_search(beta, depth)
        return 0 if stopped?
        return beta if null_score >= beta
        # A null-move score near mated means we are threatened: look
        # one move deeper for the defence.
        extensions += 1 if null_score < -INF + 10 * MAX_PLY
      end

      if depth + extensions <= 0
        return qsearch(alpha, beta, QS_DEPTH)
      end

      moves = @active.legal_moves
      ordering = order_moves(moves, table_move)
      run_moves(moves, ordering, alpha, beta, depth, extensions, i_alpha)
    end

    # The move loop of `search`, split out to keep the recursion
    # readable: every legal move tried, cutoffs remembered.
    private def run_moves(moves : Array(Move), ordering : Array(Int32), alpha : Int32,
                          beta : Int32, depth : Int32, extensions : Int32,
                          i_alpha : Int32) : Int32
      any_move = false
      while index = pick_next(ordering)
        move = moves[index]
        make_tracked(move)
        @ply += 1
        score = -search(-beta, -alpha, depth - 1 + extensions, true)
        @ply -= 1
        unmake

        return alpha if stopped?

        any_move = true
        next unless score > alpha

        # A cutoff: remember the refutation.
        origin = move.from.rank * 8 + move.from.file
        target = move.to.rank * 8 + move.to.file
        @history[origin][target] += depth
        if score >= beta
          update_killers(move_key(move), score)
          store_tt(i_alpha, depth, score, L_BOUND, move_key(move))
          return beta
        end
        alpha = score
        copy_pv(move_key(move))
      end

      if any_move
        # The fifty-move rule, checked after mates can still be seen.
        return 0 if @fifty > 100

        if alpha > i_alpha
          store_tt(i_alpha, depth, alpha, EXACT, @pv[@ply][@ply])
        else
          store_tt(i_alpha, depth, alpha, U_BOUND, -1)
        end
        alpha
      else
        # No legal move: mated (as far away as this node) or stalemated.
        alpha = @active.in_check? ? -INF + @ply : 0
        store_tt(i_alpha, depth, alpha, EXACT, -1)
        alpha
      end
    end

    # faile's quiescence search: captures and promotions until quiet,
    # with a stand-pat.
    private def qsearch(alpha : Int32, beta : Int32, depth : Int32) : Int32
      return eval_position if depth <= 0 || @ply >= MAX_PLY

      @nodes += 1
      @pv_length[@ply] = @ply

      standpat = eval_position
      return standpat if standpat >= beta

      alpha = standpat if standpat > alpha

      moves = @active.legal_moves.select { |move| move.capturing? || move.promoting? }
      ordering = order_moves(moves, -1)
      best = standpat
      while index = pick_next(ordering)
        move = moves[index]
        make_tracked(move)
        @ply += 1
        score = -qsearch(-beta, -alpha, depth - 1)
        @ply -= 1
        unmake

        next unless score > alpha

        if score >= beta
          update_killers(move_key(move), score)
          return beta
        end
        alpha = score
        copy_pv(move_key(move))
        best = score
      end

      best
    end

    # faile's order_moves: captures by material gain, then the hash
    # move, the pv move, the killers and the history heuristic.
    private def order_moves(moves : Array(Move), hash_move : Int32) : Array(Int32)
      ordering = moves.map do |move|
        key = move_key(move)
        score = 0
        if move.capturing?
          score = CAP_VALUES[victim_code(move)] - CAP_VALUES[mover_code(move)] + 1000
        end
        pv_move = @searching_pv ? @pv[1][@ply] : -2
        if key == hash_move
          score += @searching_pv ? INF - 10_000 : INF + 1000
        elsif key == pv_move
          @searching_pv = true
          score += INF
        else
          origin = move.from.rank * 8 + move.from.file
          target = move.to.rank * 8 + move.to.file
          score += @history[origin][target] >> @i_depth
          score += 1000 if key == @killer1[@ply]
          score += 500 if key == @killer2[@ply]
          score += 250 if key == @killer3[@ply]
        end
        score
      end
      @searching_pv = false if @searching_pv
      ordering
    end

    # The captured piece, on faile's ordering scale.
    private def victim_code(move : Move) : Int32
      victim = move.captured
      victim ? code_of(@active.side_to_move.opposite, victim) : 13
    end

    private def mover_code(move : Move) : Int32
      code_of(@active.side_to_move, move.piece)
    end

    private def code_of(side : Side, kind : Kind) : Int32
      white = side.white?
      case kind
      when .pawn?   then white ? WP : BP
      when .knight? then white ? WN : BN
      when .bishop? then white ? WB : BB
      when .rook?   then white ? WR : BR
      when .queen?  then white ? WQ : BQ
      else               white ? WK : BK
      end
    end

    # Picks the index of the best remaining move, marking it used.
    private def pick_next(ordering : Array(Int32)) : Int32?
      best = -1
      index : Int32? = nil
      ordering.each_with_index do |value, position|
        if value > best
          best = value
          index = position
        end
      end
      if chosen = index
        ordering[chosen] = -1
      end
      index
    end

    private def update_killers(move : Int32, score : Int32) : Nil
      return if @ply >= MAX_PLY + 2

      if score > @killer_scores[@ply]
        @killer_scores2[@ply] = @killer_scores[@ply]
        @killer_scores[@ply] = score
        @killer3[@ply] = @killer2[@ply]
        @killer2[@ply] = @killer1[@ply]
        @killer1[@ply] = move
      elsif score > @killer_scores2[@ply]
        @killer_scores2[@ply] = score
        @killer3[@ply] = @killer2[@ply]
        @killer2[@ply] = move
      end
    end

    private def copy_pv(move : Int32) : Nil
      @pv[@ply][@ply] = move
      ((@ply + 1)...@pv_length[@ply + 1]).each do |position|
        @pv[@ply][position] = @pv[@ply + 1][position]
      end
      @pv_length[@ply] = @pv_length[@ply + 1]
    end

    # The null move: the side to move passes, searched with a zero
    # window. libchess has no pass, so the board is unchanged and only
    # the side flips — through a fen rebuild — for the subtree.
    private def null_move_search(beta : Int32, depth : Int32) : Int32
      fields = @active.fen.split(' ')
      fields[1] = fields[1] == "w" ? "b" : "w"
      fields[3] = "-"
      @null_position = Position.new(fields.join(' '))

      @undo_ep.push(@ep)
      @undo_fifty.push(@fifty)
      @undo_hash.push(@hash)
      @undo_active.push(@active)
      @line_hashes.push(@hash)
      @ep = -1
      @fifty += 1
      @hash ^= ZOBRIST_EP[@ep] if @ep >= 0
      @hash ^= ZOBRIST_SIDE
      @active = @null_position

      @ply += 1
      score = -search(-beta, -beta + 1, depth - NULL_RED - 1, false)
      @ply -= 1

      @active = @undo_active.pop
      @hash = @undo_hash.pop
      @fifty = @undo_fifty.pop
      @ep = @undo_ep.pop
      @line_hashes.pop
      score
    end

    @null_position : Position = Position.new

    # ------------------------------------------------------------------
    # The transposition table

    # Returns the table's suggested move, what to do with it, and the
    # score when the verdict is a cutoff — mate scores pulled to this
    # node's distance, as faile's chk_hash does.
    private def probe_tt(alpha : Int32, beta : Int32, depth : Int32) : {Int32, Probe, Int32}
      entry = @tt[@hash]?
      return {-1, Probe::Nothing, 0} unless entry

      score = entry.score
      score += score > 0 ? -@ply : @ply if score.abs > INF - 100

      return {entry.move, Probe::Exact, score} if entry.flag == EXACT && entry.depth >= depth
      return {entry.move, Probe::Upper, alpha} if entry.flag == U_BOUND && entry.depth >= depth && score <= alpha
      return {entry.move, Probe::Lower, beta} if entry.flag == L_BOUND && entry.depth >= depth && score >= beta
      if entry.depth >= depth - NULL_RED && score < beta && entry.flag == U_BOUND
        return {entry.move, Probe::AvoidNull, 0}
      end

      {entry.move, Probe::Nothing, 0}
    end

    private def store_tt(alpha : Int32, depth : Int32, score : Int32, flag : Int8,
                         move : Int32) : Nil
      @tt.clear if @tt.size >= TT_MAX

      # Stored mate scores keep their distance from this node.
      stored = score
      stored += stored > 0 ? @ply : -@ply if stored.abs > INF - 100
      @tt[@hash] = TtEntry.new(depth, stored, flag, move)
    end

    # Recovers a line from the table's suggested moves, when the pv row
    # came back empty.
    private def pv_from_tt(depth : Int32) : Array(Int32)
      line = [] of Int32
      steps = 0
      while depth > 0 && (entry = @tt[@hash]?) && entry.move >= 0
        move = @active.legal_moves.find do |candidate|
          move_key(candidate) == entry.move
        end
        break unless move

        make_tracked(move)
        steps += 1
        @ply += 1
        line << move_key(move)
        depth -= 1
        break if draw_by_repetition?
      end
      steps.times do
        @ply -= 1
        unmake
      end
      line
    end

    # ------------------------------------------------------------------
    # The root: iterative deepening, every root move rated exactly

    def think(fen : String, depth : Int32) : Evaluation?
      setup(fen)

      # A finished game: the bare verdict, like a UCI engine's.
      return terminal_evaluation unless @position.legal_moves.present?

      @nodes = 0
      @history = Array.new(64) { Array.new(64, 0) }
      @pv = Array.new(MAX_PLY + 12) { Array.new(MAX_PLY + 12, -1) }
      @pv_length = Array.new(MAX_PLY + 2, 0)

      results = [] of RootLine
      started = Time.instant
      @deadline = started + TIME_PER_POSITION
      1.upto(depth) do |iteration|
        # faile's rule: an iteration that cannot finish in the time left
        # is not started — its results would be thrown away wholesale.
        break if iteration > 1 && (Time.instant - started) > TIME_PER_POSITION * 2 / 3

        @i_depth = iteration
        @stop_seen = false
        @killer_scores.fill(-INF)
        @killer_scores2.fill(-INF)
        current = root_iteration(iteration, results)
        break if @stop_seen || current.empty?

        results = current
      end

      build_evaluation(results)
    end

    # One iteration: every root move searched with a full window, so
    # the app gets exact scores for the second-best and third-best, the
    # way a MultiPV stockfish reports them.
    private def root_iteration(depth : Int32, previous : Array(RootLine)) : Array(RootLine)
      moves = @position.legal_moves
      extensions = @position.in_check? ? 1 : 0
      ordering = root_ordering(moves, previous)
      results = [] of RootLine

      while index = pick_next(ordering)
        move = moves[index]
        @pv[1][1] = move_key(move)
        @searching_pv = true
        make_tracked(move)
        @ply = 1
        score = -search(-INF, INF, depth - 1 + extensions, true)
        @ply = 0
        unmake

        break if stopped?

        line = @pv_length[1] > 1 ? @pv[1][1...@pv_length[1]] : pv_from_tt(depth - 1)
        results << RootLine.new(move_key(move), score, [move_key(move)] + line)
      end
      results.sort_by! { |candidate| -candidate.score }
      results
    end

    # The root moves ordered as faile orders them, with the previous
    # iteration's ranking first so the good moves are searched early.
    private def root_ordering(moves : Array(Move), previous : Array(RootLine)) : Array(Int32)
      heuristics = order_moves(moves, -1)
      scores = Array.new(moves.size, 0)
      moves.each_with_index do |move, index|
        rank = previous.index { |line| line.move == move_key(move) }
        scores[index] = rank ? INF - rank : heuristics[index]
      end
      scores
    end

    private def terminal_evaluation : Evaluation?
      if @position.checkmate?
        mated_white = @position.side_to_move.white?
        score = Score.new(mated_white ? -10_000 : 10_000, 0)
        Evaluation.new(score, [] of Line)
      else
        Evaluation.new(Score.new(0), [] of Line)
      end
    end

    # The engine's answer: white-centric scores, mates counted in full
    # moves, at most @multipv lines (default 3) — the best first. Only
    # opponent practice asks for wider MultiPV candidate pools.
    private def build_evaluation(results : Array(RootLine)) : Evaluation?
      return if results.empty?

      white_view = @position.side_to_move.white?
      lines = results.first(@multipv).map do |candidate|
        score = white_view ? candidate.score : -candidate.score
        Line.new(key_uci(candidate.move), candidate.pv.map { |key| key_uci(key) },
          score_as_score(score), @i_depth)
      end
      Evaluation.new(lines.first.score, lines)
    end

    # One root score as a white-centric Score.
    private def score_as_score(score : Int32) : Score
      if score > INF - 100
        Score.mate((INF - score + 1) // 2)
      elsif score < -(INF - 100)
        Score.mate(-((INF + score + 1) // 2))
      else
        Score.new(score.clamp(-10_000, 10_000))
      end
    end
  end
end

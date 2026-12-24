require "./board"

# The rules of chess, answered by libchess (ext/libchess): which moves are
# legal in a position, what a position looks like after one is played, and
# whether the game is over. On top of that, the notation moves are written
# in (SAN).
module Chessclub
  # The vendored library is compiled right here, at compile time: only
  # when one of its sources changed, so `shards build` works from a clean
  # checkout. The link annotations go before the lib, where Crystal reads
  # them.
  {{ `sh #{__DIR__}/../ext/libchess/build.sh` }}
  # The archive must come before -lstdc++: plain @[Link] flags are
  # emitted before ldflags annotations, and with --static a -lstdc++
  # that precedes the archive is discarded before its symbols are
  # needed. Same rule as libcui.a before -lX11.
  @[Link(ldflags: "#{__DIR__}/../ext/libchess/libchess.a -lstdc++")]

  lib LibLc
    type Position = Void

    fun create = lc_new : Position*
    fun release = lc_free(position : Position*)
    fun set_fen = lc_set_fen(position : Position*, fen : LibC::Char*) : LibC::Int
    fun fen = lc_fen(position : Position*, out : LibC::Char*, cap : LibC::Int) : LibC::Int
    fun turn = lc_turn(position : Position*) : LibC::Int
    fun in_check = lc_in_check(position : Position*) : LibC::Int
    fun checkmate = lc_checkmate(position : Position*) : LibC::Int
    fun stalemate = lc_stalemate(position : Position*) : LibC::Int
    fun draw = lc_draw(position : Position*) : LibC::Int
    fun piece = lc_piece(position : Position*, square : LibC::Int) : LibC::Int
    fun moves = lc_moves(position : Position*, out : UInt32*, cap : LibC::Int) : LibC::Int
    fun find = lc_find(position : Position*, from : LibC::Int, to : LibC::Int, promotion : LibC::Int) : LibC::Int
    fun make = lc_make(position : Position*, index : LibC::Int) : LibC::Int
    fun undo = lc_undo(position : Position*) : LibC::Int
  end

  enum MoveType : UInt8
    Normal
    Capture
    DoublePush
    EnPassant
    KingsideCastle
    QueensideCastle
    Promotion
    PromotionCapture

    def capturing? : Bool
      capture? || en_passant? || promotion_capture?
    end

    def castling? : Bool
      kingside_castle? || queenside_castle?
    end

    def promoting? : Bool
      promotion? || promotion_capture?
    end
  end

  # A legal move in a position. Castling is the king moving two squares
  # (e1g1), which is how it is asked for, written and shown.
  record Move, from : Square, to : Square, type : MoveType, piece : Kind, captured : Kind?, promotion : Kind? do
    def self.from_packed(packed : UInt32) : Move
      square = (packed & 0x3F).to_i
      target = ((packed >> 6) & 0x3F).to_i
      from = Square.new(square % 8, square // 8)
      to = Square.new(target % 8, target // 8)
      type = MoveType.from_value(((packed >> 12) & 0x7).to_u8)
      if type.kingside_castle?
        to = Square.new(6, from.rank)
      elsif type.queenside_castle?
        to = Square.new(2, from.rank)
      end
      Move.new(from, to, type, Kind.from_value(((packed >> 15) & 0x7).to_i),
        kind_or_nil(((packed >> 18) & 0x7).to_i), kind_or_nil(((packed >> 21) & 0x7).to_i))
    end

    private def self.kind_or_nil(code : Int32) : Kind?
      code == 6 ? nil : Kind.from_value(code)
    end

    def capturing? : Bool
      type.capturing?
    end

    def castling? : Bool
      type.castling?
    end

    def promoting? : Bool
      type.promoting?
    end

    # Long algebraic notation ("e2e4", "e7e8q"): what an engine takes.
    def to_s(io : IO) : Nil
      io << from << to
      io << promotion.to_s[0].downcase if promotion
    end
  end

  class Position
    START      = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    MAX_MOVES  = 256
    FEN_LENGTH = 128

    @handle : LibLc::Position*

    def initialize(fen : String = START)
      @handle = LibLc.create
      raise ArgumentError.new("not a position: #{fen}") unless LibLc.set_fen(@handle, fen) == 0
    end

    def finalize : Nil
      LibLc.release(@handle)
    end

    def fen : String
      buffer = Pointer(LibC::Char).malloc(FEN_LENGTH)
      raise "position has no FEN" unless LibLc.fen(@handle, buffer, FEN_LENGTH) == 0
      String.new(buffer)
    end

    def side_to_move : Side
      LibLc.turn(@handle) == 0 ? Side::White : Side::Black
    end

    def in_check? : Bool
      LibLc.in_check(@handle) != 0
    end

    def checkmate? : Bool
      LibLc.checkmate(@handle) != 0
    end

    def stalemate? : Bool
      LibLc.stalemate(@handle) != 0
    end

    # By threefold repetition or the fifty-move rule.
    def drawn? : Bool
      LibLc.draw(@handle) != 0
    end

    def piece_on(square : Square) : Piece?
      code = LibLc.piece(@handle, square.rank * 8 + square.file)
      return if code == 0

      Piece.new(code <= 6 ? Side::White : Side::Black, Kind.from_value((code - 1) % 6))
    end

    def legal_moves : Array(Move)
      buffer = Pointer(UInt32).malloc(MAX_MOVES)
      count = LibLc.moves(@handle, buffer, MAX_MOVES)
      Array(Move).new(count) { |index| Move.from_packed(buffer[index]) }
    end

    # The legal move from one square to another. A promotion is `promotion`
    # when given, and the queen otherwise; nil when there is no such move.
    def move(from : Square, to : Square, promotion : Kind? = nil) : Move?
      candidates = legal_moves.select { |move| move.from == from && move.to == to }
      candidates.find { |move| move.promotion == promotion } ||
        candidates.find { |move| move.promotion == Kind::Queen } || candidates.first?
    end

    # The move named by a UCI string like "e2e4" or "a7a8q", if it is legal
    # here.
    def from_uci(uci : String) : Move?
      return unless uci.size >= 4

      from = Square.parse(uci[0..1])
      to = Square.parse(uci[2..3])
      promotion = uci.size > 4 ? Kind.from_letter(uci[4]) : nil
      move(from, to, promotion)
    end

    # Plays a move; false, and nothing changes, when it is not legal here.
    def play(move : Move) : Bool
      index = index_of(move.from, move.to, move.promotion)
      index >= 0 && LibLc.make(@handle, index) == 0
    end

    # Takes back the last move played; false when there was none.
    def undo : Bool
      LibLc.undo(@handle) == 0
    end

    private def index_of(from : Square, to : Square, promotion : Kind?) : Int32
      code = promotion ? promotion.value : 0
      LibLc.find(@handle, from.rank * 8 + from.file, to.rank * 8 + to.file, code)
    end
  end

  # Standard algebraic notation: how a move is written in a PGN ("Nbd2",
  # "exd5", "e8=Q+", "O-O").
  module San
    LETTERS = {Kind::King => "K", Kind::Queen => "Q", Kind::Rook => "R",
               Kind::Bishop => "B", Kind::Knight => "N"}
    PROMOTION_FILES = {Kind::Queen => "q", Kind::Rook => "r", Kind::Bishop => "b", Kind::Knight => "n"}

    # How `move` is written in `position`.
    def self.of(position : Position, move : Move) : String
      return move.type.kingside_castle? ? "O-O" : "O-O-O" if move.castling?

      String.build do |san|
        if move.piece.pawn?
          san << move.from.to_s[0] << "x" if move.capturing?
        else
          san << LETTERS[move.piece] << disambiguation(position, move)
          san << "x" if move.capturing?
        end
        san << move.to
        san << "=" << LETTERS[move.promotion] if move.promoting?
        san << check_suffix(position, move)
      end
    end

    TOKEN = /^(?<piece>[KQRBN])?(?<file>[a-h])?(?<rank>[1-8])?(?<capture>x)?(?<to>[a-h][1-8])(?:=(?<promotion>[QRBN]))?$/

    # The legal move that `token` names in `position`, if there is one. A
    # token is read by its parts (the piece, where it comes from if it says,
    # whether it captures, where it goes, what it promotes into), so its
    # check and mate marks are not needed, and neither is writing exactly
    # as much disambiguation as the position calls for.
    def self.find(position : Position, token : String) : Move?
      wanted = clean(token)
      return castle(position, wanted) if wanted == "O-O" || wanted == "O-O-O"

      match = wanted.match(TOKEN)
      return unless match

      position.legal_moves.find do |move|
        found?(move, match)
      end
    end

    # A token without its check, mate and annotation marks, with castling
    # in its letter form ("0-0" as "O-O").
    def self.clean(token : String) : String
      token.gsub(/[+#!?]/, "").tr("0", "O")
    end

    private def self.castle(position : Position, token : String) : Move?
      kingside = token == "O-O"
      position.legal_moves.find do |move|
        move.castling? && move.type.kingside_castle? == kingside
      end
    end

    private def self.found?(move : Move, match : Regex::MatchData) : Bool
      return false if move.castling? || move.to.to_s != match["to"]

      same_piece?(move, match) && same_origin?(move, match)
    end

    # Whether `move` is the piece the token names, going where it goes, as
    # the capture and promotion the token writes.
    private def self.same_piece?(move : Move, match : Regex::MatchData) : Bool
      piece = move.piece.pawn? ? "" : LETTERS[move.piece]
      return false unless piece == (match["piece"]? || "")
      return false unless move.capturing? == !match["capture"]?.nil?
      return false unless move.promotion == promotion_kind(match["promotion"]?)

      true
    end

    # Whether `move` starts where the token says it does, when it says.
    private def self.same_origin?(move : Move, match : Regex::MatchData) : Bool
      return false if match["file"]? && move.from.to_s[0].to_s != match["file"]
      return false if match["rank"]? && move.from.to_s[1].to_s != match["rank"]

      true
    end

    private def self.promotion_kind(letter : String?) : Kind?
      return unless letter

      LETTERS.key_for(letter)
    end

    # What tells `move` apart from the other moves of the same piece to the
    # same square: nothing, its file, its rank, or both.
    private def self.disambiguation(position : Position, move : Move) : String
      others = position.legal_moves.select do |other|
        other.piece == move.piece && other.to == move.to && other.from != move.from
      end
      return "" if others.empty?
      return move.from.to_s[0].to_s unless others.any? { |other| other.from.file == move.from.file }
      return move.from.to_s[1].to_s unless others.any? { |other| other.from.rank == move.from.rank }

      move.from.to_s
    end

    private def self.check_suffix(position : Position, move : Move) : String
      return "" unless position.play(move)

      suffix = position.checkmate? ? "#" : (position.in_check? ? "+" : "")
      position.undo
      suffix
    end
  end
end

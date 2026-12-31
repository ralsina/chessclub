require "./cui"
require "./piece_set"

module Chessclub
  # A square of the board: `file` 0..7 is a..h and `rank` 0..7 is 1..8.
  record Square, file : Int32, rank : Int32 do
    def self.parse(name : String) : Square
      raise ArgumentError.new("not a square: #{name}") unless name.matches?(/[a-h][1-8]/)
      new(name[0].ord - 'a'.ord, name[1].ord - '1'.ord)
    end

    def to_s(io : IO) : Nil
      io << ('a'.ord + file).chr << ('1'.ord + rank).chr
    end
  end

  enum Side
    White
    Black

    def opposite : Side
      self == White ? Black : White
    end
  end

  enum Kind
    Pawn
    Knight
    Bishop
    Rook
    Queen
    King

    # The little letter of a UCI promotion: "a7a8q" is a queen.
    def self.from_letter(letter : Char) : Kind?
      case letter
      when 'n' then Knight
      when 'b' then Bishop
      when 'r' then Rook
      when 'q' then Queen
      end
    end
  end

  # A piece on the board. Its FEN letter is upper case for white and lower
  # case for black (P/N/B/R/Q/K).
  record Piece, side : Side, kind : Kind do
    LETTERS = {'P' => Kind::Pawn, 'N' => Kind::Knight, 'B' => Kind::Bishop,
               'R' => Kind::Rook, 'Q' => Kind::Queen, 'K' => Kind::King}

    # The filled chess glyphs (U+265F..): the outline ones are too thin to
    # read at a glance, so both sides use these and differ by color.
    GLYPHS = {Kind::Pawn => "♟", Kind::Knight => "♞", Kind::Bishop => "♝",
              Kind::Rook => "♜", Kind::Queen => "♛", Kind::King => "♚"}

    def self.from_fen(letter : Char) : Piece
      kind = LETTERS[letter.upcase]?
      raise ArgumentError.new("not a piece: #{letter}") unless kind
      new(letter.uppercase? ? Side::White : Side::Black, kind)
    end

    def to_fen(io : IO) : Nil
      letter = LETTERS.key_for(kind)
      io << (side.white? ? letter : letter.downcase)
    end

    def to_fen : String
      String.build { |io| to_fen(io) }
    end

    def glyph : String
      GLYPHS[kind]
    end

    # The name of the piece's image in a set ("wK", "bP").
    def image_name : String
      "#{side.white? ? "w" : "b"}#{LETTERS.key_for(kind)}"
    end

    # The piece an image of a set is named after.
    def self.from_image_name(name : String) : Piece
      kind = name.size == 2 ? LETTERS[name[1]]? : nil
      raise ArgumentError.new("not a piece image: #{name}") unless kind && (name[0] == 'w' || name[0] == 'b')

      new(name[0] == 'w' ? Side::White : Side::Black, kind)
    end
  end

  # A move being animated: a piece gliding from one square to another.
  # The board already shows the position after the move (before it, when
  # `backwards`), so the flight only says where to draw the piece instead.
  record Flight, move : Move, piece : Piece, captured : Piece?, backwards : Bool, started : Time::Instant do
    # How far the piece is, from 0 (leaving its square) to 1 (arrived), at
    # `now`.
    def progress(now : Time::Instant) : Float64
      elapsed = (now - started).total_seconds
      return 1.0 if elapsed >= Board::FLIGHT_DURATION

      # Eased out: fast at first, settling onto the square.
      remaining = 1.0 - elapsed / Board::FLIGHT_DURATION
      1.0 - remaining * remaining * remaining
    end
  end

  # The board: where the pieces are, what is highlighted, and how it is
  # drawn and clicked. It knows nothing about the rules of chess; whoever
  # moves pieces decides what is legal.
  class Board
    # How long a move takes to glide across the board, in seconds.
    FLIGHT_DURATION = 0.16
    # What asks CUI for frames while a piece is in flight.
    MOTION_ID  = "chessclub.board.motion"
    PLAIN      = LibCui::Color.new(r: 255_u8, g: 255_u8, b: 255_u8, a: 255_u8)
    HINT       = LibCui::Color.new(r: 90_u8, g: 190_u8, b: 90_u8, a: 150_u8)
    TIP        = LibCui::Color.new(r: 90_u8, g: 190_u8, b: 90_u8, a: 210_u8)
    THREAT     = LibCui::Color.new(r: 235_u8, g: 145_u8, b: 40_u8, a: 155_u8)
    THREAT_TIP = LibCui::Color.new(r: 235_u8, g: 145_u8, b: 40_u8, a: 220_u8)

    START = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"

    LIGHT         = LibCui::Color.new(r: 240_u8, g: 217_u8, b: 181_u8, a: 255_u8)
    DARK          = LibCui::Color.new(r: 181_u8, g: 136_u8, b: 99_u8, a: 255_u8)
    SELECT        = LibCui::Color.new(r: 205_u8, g: 210_u8, b: 80_u8, a: 140_u8)
    LAST          = LibCui::Color.new(r: 205_u8, g: 210_u8, b: 80_u8, a: 80_u8)
    WHITE_FILL    = LibCui::Color.new(r: 250_u8, g: 248_u8, b: 240_u8, a: 255_u8)
    WHITE_OUTLINE = LibCui::Color.new(r: 50_u8, g: 45_u8, b: 40_u8, a: 255_u8)
    BLACK_FILL    = LibCui::Color.new(r: 65_u8, g: 60_u8, b: 55_u8, a: 255_u8)
    BLACK_OUTLINE = LibCui::Color.new(r: 235_u8, g: 229_u8, b: 215_u8, a: 255_u8)
    MARK          = LibCui::Color.new(r: 90_u8, g: 190_u8, b: 90_u8, a: 110_u8)
    CAPTURE       = LibCui::Color.new(r: 90_u8, g: 190_u8, b: 90_u8, a: 170_u8)
    HINT_SQUARE   = LibCui::Color.new(r: 90_u8, g: 190_u8, b: 90_u8, a: 110_u8)
    NOTHING       = LibCui::Color.new(r: 0_u8, g: 0_u8, b: 0_u8, a: 0_u8)

    # The fonts that have the chess glyphs, most legible first.
    PIECE_FONTS = {
      "/usr/share/fonts/TTF/DejaVuSans.ttf",
      "/usr/share/fonts/truetype/dejavau/DejaVuSans.ttf",
      "/usr/share/fonts/dejavu/DejaVuSans.ttf",
      "/usr/share/fonts/truetype/noto/NotoSansSymbols2-Regular.ttf",
    }

    @@piece_font : Int32? = nil

    getter pieces = {} of Square => Piece
    property side : Side = Side::White
    property? flipped : Bool = false
    property selected : Square? = nil
    property last_move : Tuple(Square, Square)? = nil
    # Squares marked with a dot, like the places the selected piece can go.
    property marks : Array(Square) = [] of Square
    # The images the pieces are drawn from; without one, they are glyphs.
    property piece_set : PieceSet? = nil
    # The move being animated, if any.
    property flight : Flight? = nil
    # A move to point out, like the one the engine would have played: an
    # arrow from one square to the other.
    property hint : Tuple(Square, Square)? = nil
    # Square ring/tint highlight (e.g. puzzle hint stage 1), independent
    # of the hint arrow so review arrows don't light up origin squares.
    property hint_square : Square? = nil
    # The hint arrows' textures, cached by move and board size and owned
    # by whoever keeps the board longer (the window): a board lives one
    # frame, and a texture uploaded per frame leaks until the driver
    # refuses new ones. Capped: the oldest arrow is destroyed when the
    # cache outgrows its budget. Key includes color so green best-move
    # and orange threat arrows never share textures.
    ARROW_CACHE_MAX = 32
    property arrow_cache = Hash(Tuple(Square, Square, Int32, UInt32), LibCui::Texture).new
    # Orange arrows from attacking piece to threatened enemy piece.
    property threat_arrows : Array(Tuple(Square, Square)) = [] of Tuple(Square, Square)

    def initialize(fen : String = START)
      reset(fen)
    end

    def piece_at(square : Square) : Piece?
      pieces[square]?
    end

    # Moves a piece whether or not the move is legal, and returns the piece
    # captured, if any.
    def move(from : Square, to : Square) : Piece?
      moving = pieces.delete(from)
      return unless moving

      captured = pieces[to]?
      pieces[to] = moving
      self.last_move = {from, to}
      captured
    end

    # Sets up the piece placement of a FEN (only its first field) in place
    # of whatever was on the board.
    def reset(fen : String) : Nil
      placement = fen.split(' ').first
      rows = placement.split('/')
      raise ArgumentError.new("not a FEN placement: #{fen}") unless rows.size == 8

      pieces.clear
      rows.each_with_index do |row, row_index|
        rank = 7 - row_index
        file = 0
        row.each_char do |letter|
          if letter.number?
            file += letter - '0'
          else
            pieces[Square.new(file, rank)] = Piece.from_fen(letter)
            file += 1
          end
        end
      end
    end

    def to_fen(io : IO) : Nil
      7.downto(0) do |rank|
        empty = 0
        8.times do |file|
          if piece = piece_at(Square.new(file, rank))
            io << empty if empty > 0
            piece.to_fen(io)
            empty = 0
          else
            empty += 1
          end
        end
        io << empty if empty > 0
        io << '/' unless rank == 0
      end
    end

    def to_fen : String
      String.build { |io| to_fen(io) }
    end

    # The row of the square from the top of the drawn board: the eighth
    # rank when white is at the bottom.
    def row_of(square : Square) : Int32
      flipped? ? square.rank : 7 - square.rank
    end

    # The column of the square from the left of the drawn board.
    def column_of(square : Square) : Int32
      flipped? ? 7 - square.file : square.file
    end

    # The square at a point, given relative to the top left of a canvas of
    # `width` by `height` points. Nil outside the board.
    def square_at(x : Float32, y : Float32, width : Float32, height : Float32) : Square?
      return unless x >= 0 && y >= 0 && x < width && y < height

      cell = cell_size(width, height)
      column = ((x - (width - cell * 8) / 2) / cell).to_i
      row = ((y - (height - cell * 8) / 2) / cell).to_i
      return unless column.in?(0..7) && row.in?(0..7)

      if flipped?
        Square.new(7 - column, row)
      else
        Square.new(column, 7 - row)
      end
    end

    def cell_size(width : Float32, height : Float32) : Float32
      {width, height}.min / 8
    end

    # Draws the board in a canvas of `size` by `size` points and returns the
    # square clicked this frame, if any. Several boards on one screen
    # each need an `id` of their own.
    def draw(screen : Cui::Frame, size : Int32 = 640, id : String = "board") : Square?
      paint = ->(ui : Pointer(Void), rect : LibCui::Rect, user : Void*) {
        board = Box(Board).unbox(user)
        board.paint(ui, rect)
      }
      result = screen.canvas(id, size, size, paint, Box.box(self))
      return unless result.clicked != 0

      square_at(result.mouse.x, result.mouse.y, result.rect.w, result.rect.h)
    end

    protected def paint(ui : Pointer(Void), rect : LibCui::Rect) : Nil
      corners = LibCui::Corners.new
      cell = cell_size(rect.w, rect.h)
      left = rect.x + (rect.w - cell * 8) / 2
      top = rect.y + (rect.h - cell * 8) / 2
      progress = track_flight(ui)
      flying = flight

      8.times do |row|
        8.times do |column|
          square = flipped? ? Square.new(7 - column, row) : Square.new(column, 7 - row)
          area = LibCui::Rect.new(x: left + column * cell, y: top + row * cell, w: cell, h: cell)
          draw_square(ui, square, area, corners, (row + column).even?)
        end
      end
      draw_labels(ui, cell, left, top)
      mover_area = draw_pieces(ui, flying, progress, cell, left, top)

      # The captured piece stays on its square for the first half of the
      # glide, under the one taking it.
      if flying && (captured = flying.captured) && progress < 0.5
        to = flying.move.to
        draw_piece(ui, captured, square_area(to, cell, left, top))
      end
      draw_piece(ui, flying.piece, mover_area) if flying && mover_area

      threat_arrows.each do |pair|
        draw_arrow(ui, cell * 8, left, top, pair[0], pair[1], THREAT, THREAT_TIP)
      end
      if pointed = hint
        draw_arrow(ui, cell * 8, left, top, pointed[0], pointed[1], HINT, TIP)
      end
    end

    private def draw_rect(ui : Pointer(Void), area : LibCui::Rect, corners : LibCui::Corners, color : LibCui::Color) : Nil
      LibCui.draw_rect(ui, area, corners, color)
    end

    # How far the glide is (1.0 when there is none), asking CUI for the
    # frames it still needs: CUI redraws on its own only while something
    # reports that it is moving.
    private def track_flight(ui : Pointer(Void)) : Float64
      flying = flight
      return 1.0 unless flying

      progress = flying.progress(Time.instant)
      if progress < 1.0
        motion = LibCui.make_id(ui, MOTION_ID)
        LibCui.animate_spring(ui, motion, 1.0_f32 - progress.to_f32, 0.05_f32, 0.0_f32)
      else
        self.flight = nil
      end
      progress
    end

    private def draw_square(ui : Pointer(Void), square : Square, area : LibCui::Rect,
                            corners : LibCui::Corners, light : Bool) : Nil
      LibCui.draw_rect(ui, area, corners, light ? LIGHT : DARK)

      if hsq = hint_square
        if square == hsq
          LibCui.draw_rect(ui, area, corners, HINT_SQUARE)
          ring = LibCui::Corners.new(tl: area.w * 0.12, tr: area.w * 0.12, br: area.w * 0.12, bl: area.w * 0.12)
          LibCui.draw_rect_border(ui, area, ring, NOTHING, CAPTURE, area.w * 0.07)
        end
      end

      if square == selected
        LibCui.draw_rect(ui, area, corners, SELECT)
      elsif last = last_move
        LibCui.draw_rect(ui, area, corners, LAST) if square.in?(last)
      end

      return unless square.in?(marks)

      center_x = area.x + area.w / 2
      center_y = area.y + area.h / 2
      if enemy_on?(square)
        # A capture: a ring around the piece, the way chess.com draws
        # it, so the eye finds it even under the piece's own texture.
        inset = area.w * 0.06
        round = LibCui::Corners.new(tl: area.w * 0.14, tr: area.w * 0.14, br: area.w * 0.14, bl: area.w * 0.14)
        LibCui.draw_rect_border(ui, LibCui::Rect.new(
          x: area.x + inset, y: area.y + inset, w: area.w - inset * 2, h: area.h - inset * 2,
        ), round, NOTHING, CAPTURE, area.w * 0.075)
      else
        # A quiet move: a fat translucent dot.
        radius = area.w * 0.30
        round = LibCui::Corners.new(tl: radius, tr: radius, br: radius, bl: radius)
        LibCui.draw_rect(ui, LibCui::Rect.new(
          x: center_x - radius, y: center_y - radius, w: radius * 2, h: radius * 2,
        ), round, MARK)
      end
    end

    # Whether the square holds a piece of the other side from the one
    # the player is moving.
    private def enemy_on?(square : Square) : Bool
      return false unless from = selected
      return false unless mover = piece_at(from)

      piece = piece_at(square)
      !piece.nil? && piece.side != mover.side
    end

    # Draws the pieces of the position, except the one in flight (which is
    # drawn where its glide has got to instead, last); returns where.
    private def draw_pieces(ui : Pointer(Void), flying : Flight?, progress : Float64,
                            cell : Float32, left : Float32, top : Float32) : LibCui::Rect?
      mover_area = nil
      8.times do |row|
        8.times do |column|
          square = flipped? ? Square.new(7 - column, row) : Square.new(column, 7 - row)
          piece = piece_at(square)
          next unless piece

          if flying && flying.piece == piece && square == (flying.backwards ? flying.move.from : flying.move.to)
            mover_area = flying_area(flying, progress, cell, left, top)
            next
          end
          draw_piece(ui, piece, LibCui::Rect.new(x: left + column * cell, y: top + row * cell, w: cell, h: cell))
        end
      end
      mover_area
    end

    # The coordinates: a file letter in the bottom-right corner of every
    # square of the board's first row, a rank number in the top-left
    # corner of every square of its first column, each in the square's
    # other color so it reads on both.
    private def draw_labels(ui : Pointer(Void), cell : Float32, left : Float32, top : Float32) : Nil
      font = Board.piece_font(ui)
      size = (cell / 5).clamp(9.0, 14.0)
      inset = (cell / 8).clamp(2.0, 6.0)

      8.times do |row|
        8.times do |column|
          square = flipped? ? Square.new(7 - column, row) : Square.new(column, 7 - row)
          light = (row + column).even?
          color = light ? DARK : LIGHT
          x = left + column * cell
          y = top + row * cell

          if row == 7
            # The glyph box: ascent plus the descent's absolute value (the
            # metrics carry it as a negative), so even the g's tail fits
            # above the square's bottom edge.
            letter = square.to_s[0].to_s
            metrics = LibCui.measure_text(ui, font, size, letter, -1)
            height = metrics.ascent + metrics.descent.abs
            LibCui.draw_text(ui, font, size, LibCui::Vec2.new(
              x: x + cell - metrics.width - inset,
              y: y + cell - height - inset / 2,
            ), color, letter, -1)
          end

          if column == 0
            number = square.to_s[1].to_s
            LibCui.draw_text(ui, font, size, LibCui::Vec2.new(
              x: x + inset,
              y: y + inset / 2,
            ), color, number, -1)
          end
        end
      end
    end

    # The better-move hint as an arrow from the origin square to the
    # destination. CUI has no line primitive, so the arrow is rasterized
    # once, anti-aliased, into a texture sized to the board in 16pt
    # buckets (as the piece textures are), and drawn over the squares in
    # one call. A chain of translucent squares looked like a staircase.
    private def draw_arrow(ui : Pointer(Void), board : Float32, left : Float32, top : Float32,
                           from : Square, to : Square, shaft : LibCui::Color = HINT,
                           tip : LibCui::Color = TIP) : Nil
      return if from == to

      bucket = ((board / 16.0).ceil.to_i * 16).clamp(16, 1024)
      key = {from, to, bucket, color_code(shaft)}
      cache = @arrow_cache

      texture = cache[key]?
      unless texture
        texture = LibCui.image_create(ui, bucket, bucket, render_arrow(bucket, from, to, shaft, tip))
        cache[key] = texture
        while cache.size > ARROW_CACHE_MAX
          oldest = cache.first_key
          LibCui.image_destroy(ui, cache[oldest])
          cache.delete(oldest)
        end
      end

      LibCui.draw_image(ui, texture,
        LibCui::Rect.new(x: left, y: top, w: board, h: board),
        LibCui::Rect.new(x: 0, y: 0, w: 1, h: 1), LibCui::Corners.new, PLAIN)
    end

    # The arrow's pixels: a straight shaft from the middle of `from`
    # towards `to`, ending under a triangular head whose apex is a
    # little past the middle of `to`. Anti-aliasing is arithmetic — the
    # distance to the shaft's line and to the head's edges — so the
    # edges come out smooth at any board size.
    private def color_code(color : LibCui::Color) : UInt32
      (color.r.to_u32 << 24) | (color.g.to_u32 << 16) | (color.b.to_u32 << 8) | color.a.to_u32
    end

    private def render_arrow(size : Int32, from : Square, to : Square,
                             shaft : LibCui::Color = HINT, tip : LibCui::Color = TIP) : Bytes
      pixels = Bytes.new(size * size * 4)
      cell = size / 8.0
      origin = square_area(from, cell.to_f32, 0.0_f32, 0.0_f32)
      target = square_area(to, cell.to_f32, 0.0_f32, 0.0_f32)
      fx = origin.x + origin.w / 2
      fy = origin.y + origin.h / 2
      tx = target.x + target.w / 2
      ty = target.y + target.h / 2
      dx = tx - fx
      dy = ty - fy
      distance = Math.sqrt(dx * dx + dy * dy)
      return pixels if distance < cell

      ux = dx / distance
      uy = dy / distance
      half = cell * 0.07
      head_len = cell * 0.34
      head_half = cell * 0.17
      base_x = tx - ux * head_len * 0.9
      base_y = ty - uy * head_len * 0.9
      shaft_len = Math.sqrt((base_x - fx) ** 2 + (base_y - fy) ** 2)
      apex_x = tx + ux * cell * 0.06
      apex_y = ty + uy * cell * 0.06

      margin = head_half + 2.0
      x0 = ({fx, base_x, apex_x}.min - margin).clamp(0.0, size.to_f32)
      x1 = ({fx, base_x, apex_x}.max + margin).clamp(0.0, size.to_f32)
      y0 = ({fy, base_y, apex_y}.min - margin).clamp(0.0, size.to_f32)
      y1 = ({fy, base_y, apex_y}.max + margin).clamp(0.0, size.to_f32)
      return pixels if x1 <= 0 || y1 <= 0 || x0 >= size || y0 >= size

      feather = 1.0_f32
      y = y0.to_i
      while y <= y1.to_i && y < size
        py = y.to_f32 + 0.5
        x = x0.to_i
        while x <= x1.to_i && x < size
          px = x.to_f32 + 0.5

          # The shaft, as a capsule: the distance to its segment.
          along = ((px - fx) * ux + (py - fy) * uy).clamp(0.0, shaft_len)
          near_x = fx + ux * along
          near_y = fy + uy * along
          shaft_d = Math.sqrt((px - near_x) ** 2 + (py - near_y) ** 2)
          a_shaft = (half + feather * 0.5 - shaft_d).clamp(0.0, 1.0)

          # The head, in its own frame: s along the arrow past its base,
          # v across it, half width tapering away to the apex.
          s = (px - base_x) * ux + (py - base_y) * uy
          v = (px - base_x) * -uy + (py - base_y) * ux
          taper = head_half * (1.0 - s / head_len).clamp(0.0, 1.0)
          a_head = (s / feather + 1.0).clamp(0.0, 1.0) *
                   ((head_len - s) / feather).clamp(0.0, 1.0) *
                   (taper - v.abs + feather * 0.5).clamp(0.0, 1.0)

          a = a_head * tip.a + a_shaft * (1.0 - a_head) * shaft.a
          index = (y * size + x) * 4
          pixels[index] = shaft.r
          pixels[index + 1] = shaft.g
          pixels[index + 2] = shaft.b
          pixels[index + 3] = a.round.to_u8
          x += 1
        end
        y += 1
      end
      pixels
    end

    private def square_area(square : Square, cell : Float32, left : Float32, top : Float32) : LibCui::Rect
      LibCui::Rect.new(x: left + column_of(square) * cell, y: top + row_of(square) * cell, w: cell, h: cell)
    end

    # The square the gliding piece is over, between the ends of its move.
    private def flying_area(flying : Flight, progress : Float64, cell : Float32, left : Float32, top : Float32) : LibCui::Rect
      from = flying.backwards ? flying.move.to : flying.move.from
      to = flying.backwards ? flying.move.from : flying.move.to
      column = column_of(from) + (column_of(to) - column_of(from)) * progress
      row = row_of(from) + (row_of(to) - row_of(from)) * progress
      LibCui::Rect.new(x: left + column * cell, y: top + row * cell, w: cell, h: cell)
    end

    # The font the pieces are drawn with: the first of PIECE_FONTS that
    # loads, found once per process. Without one it is CUI's body font,
    # which may lack the glyphs.
    def self.piece_font(ui : Pointer(Void)) : Int32
      font = @@piece_font
      return font if font

      font = -1
      PIECE_FONTS.each do |path|
        if File.exists?(path)
          loaded = LibCui.font_load_file(ui, path)
          if loaded >= 0
            font = loaded
            break
          end
        end
      end
      @@piece_font = font
    end

    private def draw_piece(ui : Pointer(Void), piece : Piece, area : LibCui::Rect) : Nil
      if (set = piece_set) && (texture = set.image(piece, ui, area.w)) && !texture.zero?
        whole = LibCui::Rect.new(x: 0, y: 0, w: 1, h: 1)
        LibCui.draw_image(ui, texture, area, whole, LibCui::Corners.new, PLAIN)
        return
      end

      draw_glyph(ui, piece, area)
    end

    private def draw_glyph(ui : Pointer(Void), piece : Piece, area : LibCui::Rect) : Nil
      font = Board.piece_font(ui)
      size = area.w * 0.78
      glyph = piece.glyph
      metrics = LibCui.measure_text(ui, font, size, glyph, -1)
      x = area.x + (area.w - metrics.width) / 2
      y = area.y + (area.h - (metrics.ascent + metrics.descent)) / 2
      fill, outline = piece.side.white? ? {WHITE_FILL, WHITE_OUTLINE} : {BLACK_FILL, BLACK_OUTLINE}

      # A text glyph has no outline of its own, so one is made by drawing
      # the glyph again all around itself: a white piece on a light square
      # and a black one on a dark square would otherwise blend in.
      spread = area.w * 0.03
      {-1.0_f32, 0.0_f32, 1.0_f32}.each do |down|
        {-1.0_f32, 0.0_f32, 1.0_f32}.each do |across|
          next if down == 0 && across == 0

          LibCui.draw_text(ui, font, size, LibCui::Vec2.new(x: x + across * spread, y: y + down * spread), outline, glyph, -1)
        end
      end
      LibCui.draw_text(ui, font, size, LibCui::Vec2.new(x: x, y: y), fill, glyph, -1)
    end
  end
end

require "./cui"

module Chessclub
  # The game's evaluation as a picture: one bar per move, rising from the
  # middle while White is better and sinking while Black is, with a
  # marker on the moves that turned the game. A click on the picture is
  # the move it lands on.
  class EvalGraph
    HEIGHT = 96
    # What the picture takes off the move list: its card, its caption
    # and the gaps around them.
    ROOM = 96 + 52

    # The picture scales itself to the game it shows: a game that stays
    # within a pawn is drawn against a pawn, not against the six a
    # runaway game needs — otherwise every quiet game is a flat line
    # with the dots floating around it. These bound the scale.
    MIN_SCALE = 0.75
    MAX_SCALE =  6.0

    # The moves that turned the game: the worst this many of the
    # player's own losses, none under this size.
    MAX_MARKERS   =    8
    MIN_TURN_LOSS = 0.12

    # The edges of the picture the bars keep clear of.
    INSET = 4

    PAINT = ->(ui : Pointer(Void), rect : LibCui::Rect, user : Void*) {
      Box(EvalGraph).unbox(user).paint(ui, rect)
    }

    # The object as the paint callback sees it. Taken at the end of
    # construction, when the object sits where it will stay: taken in
    # an initializer it pointed at a copy that was gone before the first
    # frame was painted.
    @box : Void* = Pointer(Void).null

    def initialize
      @box = Box.box(self)
    end

    # What the engine thinks of the position after each ply, in pawns
    # from White's side, and which of them turned the game. One buffer,
    # filled in place: the picture is painted after the frame's build
    # code is gone, so nothing it reads may be a fresh object the
    # collector could take back under it.
    property scores : Slice(Float64) = Slice.new(CAPACITY, 0.0)
    @turned : Slice(UInt8) = Slice.new(CAPACITY, 0_u8)
    # How many plies the picture holds, and which is on the board.
    property count : Int32 = 0
    # How many pawns either way fill the picture, as this game needs.
    property scale : Float64 = MIN_SCALE
    property current : Int32 = 0

    # The colours of the last frame, for the paint callback, and where
    # the bars lay, for a click.
    @white_area : LibCui::Color = LibCui::Color.new(r: 255_u8, g: 255_u8, b: 255_u8, a: 170_u8)
    @black_area : LibCui::Color = LibCui::Color.new(r: 255_u8, g: 255_u8, b: 255_u8, a: 45_u8)
    @marker : LibCui::Color = LibCui::Color.new(r: 245_u8, g: 158_u8, b: 11_u8, a: 255_u8)
    @base : LibCui::Color = LibCui::Color.new(r: 255_u8, g: 255_u8, b: 255_u8, a: 40_u8)

    # The longest game the picture holds; a longer one is cut off.
    CAPACITY = 1024

    # Fills the picture from the verdicts: the score after each ply,
    # and a mark on the plies given.
    def show(verdicts : Hash(Int32, Verdict), turns : Array(Int32)) : Nil
      @count = Math.min(verdicts.keys.max || 0, CAPACITY)
      verdicts.each do |ply, verdict|
        @scores[ply] = verdict.score.pawns if ply >= 1 && ply <= @count
      end
      # The scale: the game's own range, so its swings fill the picture.
      # Not its peak: a mate at the end is twenty pawns, and a scale
      # taken from it would flatten everything before it.
      magnitudes = (1..@count).map { |ply| @scores[ply].abs }
      magnitudes.sort!
      typical = magnitudes.empty? ? 0.0 : magnitudes[(magnitudes.size * 9) // 10]
      @scale = typical.clamp(MIN_SCALE, MAX_SCALE)
      @turned.fill(0_u8)
      turns.each do |ply|
        @turned[ply] = 1_u8 if ply >= 1 && ply <= @count
      end
    end

    # Reads the game's judgements: the moves to mark, worst first, in
    # move order.
    def self.turning_points(judgements : Hash(Int32, Judgement), limit : Int32 = MAX_MARKERS,
                            minimum : Float64 = MIN_TURN_LOSS) : Array(Int32)
      judgements.values
        .select { |judgement| judgement.loss >= minimum }
        .sort_by! { |judgement| -judgement.loss }
        .first(limit)
        .map(&.ply)
        .sort!
    end

    # Where a score sits: 0 at the middle, the scale at the edges.
    def self.height_for(pawns : Float64, height : Number, scale : Float64) : Float64
      return 0.0 if scale <= 0.0

      pawns.clamp(-scale, scale) / scale * (height.to_f64 / 2 - INSET)
    end

    # The middle of the bar for `ply` across `width`, `count` plies in all.
    def self.x_for(ply : Int32, count : Int32, width : Number) : Float64
      return width.to_f64 / 2 if count < 1

      INSET + (ply - 0.5) * (width.to_f64 - INSET * 2) / count
    end

    # The ply a click at `x` (from the picture's left) means.
    def self.ply_at(x : Number, count : Int32, width : Number) : Int32?
      return if count < 1

      # A hair past the half, so a click on a bar's own middle — a
      # float that lands a whisker under it — rounds to that bar.
      ply = ((x.to_f64 - INSET) / (width.to_f64 - INSET * 2) * count + 0.5 + 1e-6).floor.to_i
      ply >= 1 && ply <= count ? ply : nil
    end

    # The picture, `width` wide. Returns the ply clicked on, if any.
    def draw(screen : Cui::Frame, width : Int32, foreground : LibCui::Color,
             marker : LibCui::Color) : Int32?
      @white_area = LibCui::Color.new(r: foreground.r, g: foreground.g, b: foreground.b, a: 170_u8)
      @black_area = LibCui::Color.new(r: foreground.r, g: foreground.g, b: foreground.b, a: 45_u8)
      @marker = marker
      @base = LibCui::Color.new(r: foreground.r, g: foreground.g, b: foreground.b, a: 40_u8)
      result = screen.canvas("eval-graph", width, HEIGHT, PAINT, @box)
      return unless result.clicked != 0

      EvalGraph.ply_at(result.mouse.x, @count, result.rect.w)
    end

    protected def paint(ui : Pointer(Void), rect : LibCui::Rect) : Nil
      middle = rect.h / 2
      LibCui.draw_rect(ui, LibCui::Rect.new(x: rect.x, y: rect.y + middle - 0.5, w: rect.w, h: 1),
        LibCui::Corners.new, @base)
      return if @count < 1

      step = (rect.w - INSET * 2) / @count
      bar = {step - 1, 2}.max.clamp(2, 12)

      @count.times do |index|
        ply = index + 1
        next unless ply < @scores.size

        pawns = @scores[ply]
        height = EvalGraph.height_for(pawns, rect.h, @scale)
        # A level position still shows its tick on the line.
        drawn = height.abs < 2 ? 2 : height.abs
        top = height >= 0 ? middle - drawn : middle + drawn - 2
        LibCui.draw_rect(ui, LibCui::Rect.new(
          x: rect.x + EvalGraph.x_for(ply, @count, rect.w) - bar / 2,
          y: rect.y + top, w: bar, h: drawn),
          LibCui::Corners.new, pawns >= 0 ? @white_area : @black_area)
      end

      # The turning points, as dots on their bars; the move on the board
      # gets a bigger one.
      @count.times do |index|
        ply = index + 1
        dot(ui, rect, ply, @scores[ply], 4.0) if @turned[ply] == 1_u8
      end
      dot(ui, rect, Math.min(current, @count), @scores[Math.min(current, @count)], 5.5) if @count > 0
    end

    private def dot(ui : Pointer(Void), rect : LibCui::Rect, ply : Int32, pawns : Float64,
                    radius : Float64) : Nil
      middle = rect.h / 2
      y = middle - EvalGraph.height_for(pawns, rect.h, @scale)
      LibCui.draw_rect(ui, LibCui::Rect.new(
        x: rect.x + EvalGraph.x_for(ply, @count, rect.w) - radius,
        y: rect.y + y - radius, w: radius * 2, h: radius * 2),
        LibCui::Corners.new(tl: radius, tr: radius, br: radius, bl: radius), @marker)
    end
  end
end

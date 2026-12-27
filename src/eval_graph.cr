require "./cui"

module Chessclub
  # The game's evaluation as a picture: one bar per move, filled from the
  # bottom. The chart is twenty pawns tall, from ten below equal to ten
  # above it, and a bar's height is the valuation plus ten: an even
  # position fills half the picture, a pawn down a little under half,
  # a pawn up a little over. A dot marks the moves that turned the
  # game, and a click on the picture is the move it lands on.
  class EvalGraph
    HEIGHT = 96
    # What the picture takes off the move list: its card, its caption
    # and the gaps around them.
    ROOM = 96 + 52

    # The range the picture covers, in pawns either way of equal.
    RANGE = 10.0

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
    # code is gone, and one made per frame would be reclaimed under it.
    property scores : Slice(Float64) = Slice.new(CAPACITY, 0.0)
    @turned : Slice(UInt8) = Slice.new(CAPACITY, 0_u8)
    # How many plies the picture holds, and which move is on the board.
    property count : Int32 = 0
    property current : Int32 = 0

    # The colours of the last frame: the bars, the line at the even
    # point, and the dots.
    @bar : LibCui::Color = LibCui::Color.new(r: 255_u8, g: 255_u8, b: 255_u8, a: 200_u8)
    @base : LibCui::Color = LibCui::Color.new(r: 255_u8, g: 255_u8, b: 255_u8, a: 40_u8)
    @marker : LibCui::Color = LibCui::Color.new(r: 245_u8, g: 158_u8, b: 11_u8, a: 255_u8)

    # The longest game the picture holds; a longer one is cut off.
    CAPACITY = 1024

    # Fills the picture from the verdicts, and marks the turns.
    def show(verdicts : Hash(Int32, Verdict), turns : Array(Int32)) : Nil
      @count = Math.min(verdicts.keys.max || 0, CAPACITY)
      verdicts.each do |ply, verdict|
        @scores[ply] = verdict.score.pawns if ply >= 1 && ply <= @count
      end
      @turned.fill(0_u8)
      turns.each do |ply|
        @turned[ply] = 1_u8 if ply >= 1 && ply <= @count
      end
    end

    # The moves that turned the game: the worst this many of the
    # player's own losses, none under this size.
    def self.turning_points(judgements : Hash(Int32, Judgement), limit : Int32 = MAX_MARKERS,
                            minimum : Float64 = MIN_TURN_LOSS) : Array(Int32)
      judgements.values
        .select { |judgement| judgement.loss >= minimum }
        .sort_by! { |judgement| -judgement.loss }
        .first(limit)
        .map(&.ply)
        .sort!
    end

    # How tall a bar for this valuation is, as a fraction of the
    # picture: an even position fills half of it.
    def self.fill_for(pawns : Float64) : Float64
      (pawns.clamp(-RANGE, RANGE) + RANGE) / (RANGE * 2)
    end

    # The middle of the bar for `ply` across `width`, `count` plies in all.
    def self.x_for(ply : Int32, count : Int32, width : Number) : Float64
      return width.to_f64 / 2 if count < 1

      INSET + (ply - 0.5) * (width.to_f64 - INSET * 2) / count
    end

    # The ply a click at `x` (from the picture's left) means.
    def self.ply_at(x : Number, count : Int32, width : Number) : Int32?
      return if count < 1

      ply = ((x.to_f64 - INSET) / (width.to_f64 - INSET * 2) * count + 0.5 + 1e-6).floor.to_i
      ply >= 1 && ply <= count ? ply : nil
    end

    # The picture, `width` wide. Returns the ply clicked on, if any.
    def draw(screen : Cui::Frame, width : Int32, bar : LibCui::Color,
             line : LibCui::Color, marker : LibCui::Color) : Int32?
      @bar = bar
      @base = line
      @marker = marker

      result = screen.canvas("eval-graph", width, HEIGHT, PAINT, @box)
      return unless result.clicked != 0

      EvalGraph.ply_at(result.mouse.x, @count, result.rect.w)
    end

    protected def paint(ui : Pointer(Void), rect : LibCui::Rect) : Nil
      # The picture is drawn in its own height, from the top of the
      # canvas: the layout may stretch the canvas, and the bars should
      # not wander out of the card that holds them.
      usable = HEIGHT - INSET * 2
      floor = rect.y + HEIGHT - INSET

      # The even point, half way up.
      middle = rect.y + HEIGHT / 2
      LibCui.draw_rect(ui, LibCui::Rect.new(x: rect.x, y: middle - 0.5, w: rect.w, h: 1),
        LibCui::Corners.new, @base)
      return if @count < 1

      step = (rect.w - INSET * 2) / @count
      @count.times do |index|
        ply = index + 1
        next unless ply < @scores.size

        height = EvalGraph.fill_for(@scores[ply]) * usable
        next if height <= 0.5

        LibCui.draw_rect(ui, LibCui::Rect.new(
          x: rect.x + INSET + index * step,
          y: floor - height, w: step, h: height),
          LibCui::Corners.new, @bar)
      end

      # The dots, on the top of their own bars.
      @count.times do |index|
        ply = index + 1
        next unless ply < @scores.size && @turned[ply] == 1_u8

        dot(ui, rect, ply, 4.0)
      end
      # The move on the board, marked bigger. Not at the start: there
      # is no bar there to sit on.
      if current >= 1 && current <= @count
        dot(ui, rect, current, 5.5)
      end
    end

    # A dot on the top of the bar for `ply`.
    private def dot(ui : Pointer(Void), rect : LibCui::Rect, ply : Int32, radius : Float64) : Nil
      height = EvalGraph.fill_for(@scores[ply]) * (HEIGHT - INSET * 2)
      y = rect.y + HEIGHT - INSET - height
      LibCui.draw_circle(ui, LibCui::Vec2.new(
        x: rect.x + EvalGraph.x_for(ply, @count, rect.w),
        y: y), radius.to_f32, @marker)
    end
  end
end

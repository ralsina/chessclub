module Chessclub
  # The moves that decided a game: the mistakes worth regretting and the
  # moves worth keeping. The review shows them as chips that jump to the
  # move, and the N and P keys walk between them.
  module KeyMoments
    # One moment: where it is, what it was, and how bad (or good) it was.
    record Moment, ply : Int32, san : String, mark : String, tone : LibCui::Tone, weight : Float64

    # How many moments the strip shows at most, and how small a moment
    # has to be to be worth one.
    MAX_MOMENTS  =   5
    MOMENT_FLOOR = 0.2

    # The moments of a game, worst first and then in move order: the
    # strip reads in order, so the game reads in order.
    def self.of(judgements : Hash(Int32, Judgement), moves : Array(String),
                limit : Int32 = MAX_MOMENTS, floor : Float64 = MOMENT_FLOOR) : Array(Moment)
      picked = [] of Moment
      judgements.each_value do |judgement|
        mark = case judgement.label
               when Label::Brilliant  then "!!"
               when Label::Great      then "!"
               when Label::Miss       then "✗"
               when Label::Inaccuracy then "?!"
               when Label::Mistake    then "?"
               when Label::Blunder    then "??"
               else
                 next
               end
        # A move that improved the position counts as much as one that
        # spoiled it, a little less.
        weight = judgement.loss >= 0 ? judgement.loss : -judgement.loss * 0.8
        next if weight < floor
        san = moves[judgement.ply - 1]? || next
        tone = case judgement.label
               when Label::Brilliant, Label::Great then LibCui::Tone::Success
               when Label::Blunder, Label::Mistake then LibCui::Tone::Danger
               else                                     LibCui::Tone::Warning
               end
        picked << Moment.new(judgement.ply, san, mark, tone, weight)
      end
      picked.sort_by! { |moment| -moment.weight }
      picked.first(limit).sort_by!(&.ply)
    end

    # The moment in that direction from `current`, among `plies` in
    # move order: nil when there is none, so the buttons can dim and
    # the keys do nothing.
    def self.next(plies : Array(Int32), current : Int32, steps : Int32) : Int32?
      return if plies.empty?

      steps > 0 ? plies.find { |ply| ply > current } : plies.reverse.find { |ply| ply < current }
    end
  end
end

require "./engine"

module Chessclub
  # Elo-parameterized opponent move policy: chooses among scored root
  # candidate lines (MultiPV) using search depth, softmax temperature
  # over centipawn/pawn score loss, and an Elo-scaled blunder rate. Used
  # only for opponent play (practice), never for game analysis/grading.
  module OpponentPolicy
    record Profile, elo : Int32, depth : Int32, temperature : Float64, blunder_rate : Float64

    # Calibrated anchor profiles: temperature in pawns. Fitted from
    # round-robin games against Maia-3 SelfElo anchors (Temperature 1.0)
    # and Stockfish UCI_Elo anchors (tools/calibrate_elo.cr) smoothed on a
    # (depth, ln(temp), blunder) response surface (R^2 0.97), then
    # verified directly head-to-head (24 games per adjacent pair):
    # every higher band beat its lower neighbor (scores 0.67 to 0.88),
    # the 500 band tied Maia SelfElo 500 12-12, and the 2000 band scored
    # 62.5% against Stockfish UCI_Elo 1320. Labels are approximate target
    # Elo on that calibration scale. Depth stays <= 3 so faile opponent
    # moves stay fast.
    BANDS = [
      Profile.new(500, 1, 2.6, 0.262),
      Profile.new(800, 1, 1.1, 0.196),
      Profile.new(1100, 2, 0.85, 0.185),
      Profile.new(1400, 2, 0.5, 0.078),
      Profile.new(1700, 3, 0.38, 0.069),
      Profile.new(2000, 3, 0.17, 0.0),
    ]

    # Profile for an arbitrary target Elo: linear interpolation between
    # anchor bands, clamped to end parameters outside the band range.
    def self.profile_for(target_elo : Int32) : Profile
      lo = BANDS.first
      hi = BANDS.last
      return Profile.new(target_elo, lo.depth, lo.temperature, lo.blunder_rate) if target_elo <= lo.elo
      return Profile.new(target_elo, hi.depth, hi.temperature, hi.blunder_rate) if target_elo >= hi.elo

      BANDS.each_cons(2) do |pair|
        a, b = pair[0], pair[1]
        next if target_elo < a.elo || target_elo > b.elo

        t = (target_elo - a.elo).to_f64 / (b.elo - a.elo)
        depth = (a.depth + (b.depth - a.depth) * t).round.to_i.clamp(1, 30)
        temp = a.temperature + (b.temperature - a.temperature) * t
        blunder = a.blunder_rate + (b.blunder_rate - a.blunder_rate) * t
        return Profile.new(target_elo, depth, temp, blunder)
      end
      Profile.new(target_elo, hi.depth, hi.temperature, hi.blunder_rate)
    end

    # Picks a move among engine lines for the side to move in `position`.
    # `Line#score` is White-positive and converted per side to move.
    def self.choose(position : Position, lines : Array(Line), profile : Profile,
                    random : Random) : Move?
      side = position.side_to_move
      candidates = [] of Tuple(Move, Float64)
      lines.each do |line|
        if move = position.from_uci(line.move)
          candidates << {move, line.score.for(side).pawns}
        end
      end
      choose_from(candidates, profile, random)
    end

    # Pure choice over {move, mover-side value in pawns} candidates.
    def self.choose_from(candidates : Array(Tuple(Move, Float64)), profile : Profile,
                         random : Random) : Move?
      return if candidates.empty?
      if profile.temperature <= 0.001
        return candidates.max_by { |_, value| value }[0]
      end

      ordered = candidates.sort_by { |_, value| -value }
      if profile.blunder_rate > 0 && ordered.size > 1 && random.rand < profile.blunder_rate
        weak_count = {ordered.size // 2, 1}.max
        weak = ordered[(ordered.size - weak_count)..]
        return weak[random.rand(weak.size)][0]
      end

      best_value = ordered.first[1]
      t = profile.temperature
      weights = ordered.map do |_, value|
        Math.exp(-((best_value - value) / t).clamp(0.0, 60.0))
      end
      total = weights.sum
      return ordered.first[0] if total <= 0.0

      roll = random.rand * total
      ordered.each_with_index do |pair, index|
        roll -= weights[index]
        return pair[0] if roll <= 0.0
      end
      ordered.last[0]
    end
  end
end

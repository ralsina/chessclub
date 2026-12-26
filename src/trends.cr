require "./engine"
require "./summary"
require "./game"
require "./lang"

# What a batch of a player's games says about them: computed, exact and
# instant once the engine's verdicts are in the cache. The numbers stand
# on their own; `Digest` boils them down for the coach.
module Chessclub
  module Trends
    enum Phase
      Opening
      Middlegame
      Endgame
    end

    # Non-pawn material on the board at the start of an ordinary game:
    # both sides' minors, rooks and queens, in pawns.
    START_MATERIAL = 62

    # The phases are told apart by how far the game has gone and how
    # much is still on the board.
    OPENING_PLY      = 20
    ENDGAME_MATERIAL = 26

    # A player's own move past this ply count without castling counts as
    # "never castled" when the game was long enough to matter.
    CASTLING_PLY = 24

    # A game shorter than this, in the player's own moves, is an abort
    # or an early resignation: it counts in the score, not in the averages.
    MIN_MOVES = 6

    # Time trouble: under this share of the clock, or this many seconds,
    # whichever is more; in bullet the absolute figure is lower.
    TROUBLE_SHARE  = 0.10
    TROUBLE_FLOOR  = 30.0
    TROUBLE_BULLET = 15.0

    # The digest handed to the coach stays under this many characters.
    DIGEST_MAX = 3500

    record PhaseStats, moves : Int32, accuracy : Float64?, blunders : Int32,
      mistakes : Int32, inaccuracies : Int32, misses : Int32 do
      def self.empty : PhaseStats
        new(0, nil, 0, 0, 0, 0)
      end
    end

    # A move worth showing: the player's, by common consent a bad one.
    record Moment, game : Int32, opponent : String, played_at : String, side : Side,
      ply : Int32, san : String, best_san : String?, label : Label, loss : Float64,
      clock_left : Float64?, phase : Phase

    record GameStats, index : Int32, summary : Summary, side : Side, outcome : Symbol,
      time_class : String, opening : String?, moves : Int32, accuracy : Float64?,
      opponent_accuracy : Float64?, phases : Hash(Phase, PhaseStats),
      labels : Hash(Label, Int32), avg_loss : Float64, trouble_errors : Int32,
      trouble_moves : Int32, calm_errors : Int32, calm_moves : Int32,
      castled_ply : Int32?, worst : Array(Moment), has_clocks : Bool

    record OpeningBucket, label : String, games : Int32, wins : Int32, draws : Int32,
      losses : Int32, accuracy : Float64?, blunders : Int32

    # The error rate in time trouble and out of it: mistakes and worse,
    # over the moves made in each.
    record TimePressure, trouble_errors : Int32, trouble_moves : Int32,
      calm_errors : Int32, calm_moves : Int32 do
      def trouble_rate : Float64?
        rate(trouble_errors, trouble_moves)
      end

      def calm_rate : Float64?
        rate(calm_errors, calm_moves)
      end

      private def rate(errors : Int32, moves : Int32) : Float64?
        moves.zero? ? nil : errors.to_f64 / moves
      end
    end

    record Report, user : String, from : String, to : String, games : Int32,
      counted : Int32, wins : Int32, draws : Int32, losses : Int32,
      accuracy : Float64?, white_accuracy : Float64?, black_accuracy : Float64?,
      phases : Hash(Phase, PhaseStats), labels : Hash(Label, Int32),
      openings : Array(OpeningBucket), pressure : TimePressure?,
      uncastled_losses : Int32, uncastled_of : Int32, worst : Array(Moment),
      classes : Hash(String, Int32), game_list : Array(GameStats)

    # Counts, per phase, while a game is walked through.
    private class Tally
      property moves = 0
      property blunders = 0
      property mistakes = 0
      property inaccuracies = 0
      property misses = 0
      # The accuracies of every move counted, added up: the mean is this
      # over the moves, so a long game weighs more than a short one.
      property points = 0.0

      def take(label : Label, accuracy : Float64) : Nil
        @moves += 1
        @points += accuracy
        case label
        when .blunder?    then @blunders += 1
        when .mistake?    then @mistakes += 1
        when .miss?       then @misses += 1
        when .inaccuracy? then @inaccuracies += 1
        end
      end

      # Another game's phase, already counted: its mean accuracy stands
      # for each of its moves.
      def merge(stats : PhaseStats) : Nil
        @moves += stats.moves
        @points += (stats.accuracy || 0.0) * stats.moves
        @blunders += stats.blunders
        @mistakes += stats.mistakes
        @inaccuracies += stats.inaccuracies
        @misses += stats.misses
      end

      def stats : PhaseStats
        accuracy = @moves.zero? ? nil : @points / @moves
        PhaseStats.new(@moves, accuracy, @blunders, @mistakes, @inaccuracies, @misses)
      end
    end

    module Stats
      extend self

      # One game, from the player's side of it.
      def of(index : Int32, summary : Summary, game : Game, verdicts : Hash(Int32, Verdict), user : String) : GameStats
        side = summary.side_of(user) == :white ? Side::White : Side::Black
        white_first = game.white_moves_first?
        walk = Walk.new(index, summary, side, Review.of(game, verdicts),
          trouble_limit(game, summary.time_class, side, white_first), user)
        material = START_MATERIAL.to_f64

        (1..game.size).each do |ply|
          move = game.move_at(ply) || break
          if Review.mover_of(ply, white_first) == side
            walk.own(ply, game.moves[ply - 1], game.clock_at(ply), phase_of(ply, material))
          end

          if captured = move.captured
            material -= Review::PIECE_VALUES[captured] unless captured.pawn?
          end
          if promotion = move.promotion
            material += Review::PIECE_VALUES[promotion]
          end
        end

        totals = Accuracy.game(walk.judgements, game.size, white_first)
        own = side.white? ? totals.try(&.white) : totals.try(&.black)
        theirs = side.white? ? totals.try(&.black) : totals.try(&.white)
        moves_made = walk.tallies.values.sum(&.moves)
        accuracy = own || (moves_made.zero? ? nil : walk.tallies.values.sum(&.points) / moves_made)
        GameStats.new(
          index: index, summary: summary, side: side, outcome: summary.outcome_of(user),
          time_class: summary.time_class, opening: opening_name(game), moves: walk.own_moves,
          accuracy: accuracy, opponent_accuracy: theirs,
          phases: Phase.values.to_h { |phase| {phase, walk.tallies[phase].stats} },
          labels: walk.labels, avg_loss: walk.losses.empty? ? 0.0 : walk.losses.sum / walk.losses.size,
          trouble_errors: walk.counters.trouble_errors, trouble_moves: walk.counters.trouble_moves,
          calm_errors: walk.counters.calm_errors, calm_moves: walk.counters.calm_moves,
          castled_ply: walk.castled, worst: walk.moments.sort_by { |moment| -moment.loss }.first(3),
          has_clocks: walk.clocks?,
        )
      end

      # What one game collects about the player's own moves, filled in as
      # the game is walked through.
      class Walk
        getter judgements : Hash(Int32, Judgement)
        getter tallies = Hash(Phase, Tally).new { |hash, phase| hash[phase] = Tally.new }
        getter labels = Hash(Label, Int32).new(0)
        getter losses = [] of Float64
        getter moments = [] of Moment
        getter counters = Counters.new
        getter own_moves = 0
        property castled : Int32? = nil
        property? clocks = false

        def initialize(@index : Int32, @summary : Summary, @side : Side, @judgements : Hash(Int32, Judgement),
                       @trouble_after : Float64, @user : String)
        end

        # One of the player's moves: count it, and its judgement.
        def own(ply : Int32, san : String, clock : Float64?, phase : Phase) : Nil
          @own_moves += 1
          @castled = ply if @castled.nil? && san.starts_with?("O-O")
          @clocks = true unless clock.nil?
          judgement = @judgements[ply]? || return

          @tallies[phase].take(judgement.label, Accuracy.move(judgement.before, judgement.after, @side))
          @labels[judgement.label] += 1
          @losses << judgement.loss
          if judgement.label.in?(Label::Miss, Label::Inaccuracy, Label::Mistake, Label::Blunder)
            @moments << Moment.new(@index, @summary.opponent_of(@user), @summary.played_at, @side,
              ply, san, judgement.best_san, judgement.label, judgement.loss, clock, phase)
          end
          @counters.take(judgement.label, clock <= @trouble_after) if clock
        end
      end

      # Errors made with the clock against the player, and with time to spare.
      class Counters
        property trouble_errors = 0
        property trouble_moves = 0
        property calm_errors = 0
        property calm_moves = 0

        def take(label : Label, in_trouble : Bool) : Nil
          error = label.in?(Label::Miss, Label::Inaccuracy, Label::Mistake, Label::Blunder)
          if in_trouble
            @trouble_moves += 1
            @trouble_errors += 1 if error
          else
            @calm_moves += 1
            @calm_errors += 1 if error
          end
        end
      end

      # When time trouble starts: the control's base time, or the first
      # clock the player was shown with, or a minute.
      private def trouble_limit(game : Game, time_class : String, side : Side, white_first : Bool) : Float64
        return TROUBLE_BULLET if time_class == "bullet"

        base = game.time_control.try(&.match(/^(\d+)(?:\+\d+)?$/)).try(&.[1].to_f64)
        base ||= first_clock(game, side, white_first) || 60.0
        Math.max(base * TROUBLE_SHARE, TROUBLE_FLOOR)
      end

      private def first_clock(game : Game, side : Side, white_first : Bool) : Float64?
        (1..game.size).each do |ply|
          next unless Review.mover_of(ply, white_first) == side

          clock = game.clock_at(ply)
          return clock if clock
        end
        nil
      end

      # Opening while few moves are made and plenty is on the board;
      # endgame once little is left; middlegame between them.
      def phase_of(ply : Int32, material : Float64) : Phase
        return Phase::Opening if ply <= OPENING_PLY && material > ENDGAME_MATERIAL
        return Phase::Endgame if material <= ENDGAME_MATERIAL

        Phase::Middlegame
      end

      # The opening's name, as far as the headers know it.
      def opening_name(game : Game) : String?
        label = game.opening_label || return
        name = label.split('·', 2)[1]? || return

        name.split(',').first.strip
      end

      # Which bucket a game's opening goes to: for White the line's
      # name, for Black what it answers.
      def bucket_name(stats : GameStats, game : Game) : String
        name = stats.opening || Lang.t("Unlabelled")
        return "White: #{name}" if stats.side.white?

        answer = game.white_moves_first? ? game.moves[0]? : game.moves[1]?
        answer ? "Black vs #{answer}: #{name}" : "Black: #{name}"
      end

      private def mean(values : Array(Float64)) : Float64?
        values.empty? ? nil : values.sum / values.size
      end
    end

    module ReportBuilder
      extend self

      def of(user : String, stats : Array(GameStats), games : Array(Game)) : Report?
        return if stats.empty?

        counted = stats.select { |stat| stat.moves >= MIN_MOVES }
        phases = Hash(Phase, Tally).new { |hash, phase| hash[phase] = Tally.new }
        labels = Hash(Label, Int32).new(0)
        buckets = {} of String => Array(GameStats)
        trouble = Stats::Counters.new
        uncastled_losses = 0
        uncastled_of = 0
        stats.each do |stat|
          game = games[stat.index]?
          label = game ? Stats.bucket_name(stat, game) : (stat.opening || Lang.t("Unlabelled"))
          (buckets[label] ||= [] of GameStats) << stat
          if stat.moves >= MIN_MOVES
            stat.phases.each { |phase, phase_stats| phases[phase].merge(phase_stats) }
            stat.labels.each { |name, count| labels[name] += count }
          end
          trouble.trouble_moves += stat.trouble_moves
          trouble.trouble_errors += stat.trouble_errors
          trouble.calm_moves += stat.calm_moves
          trouble.calm_errors += stat.calm_errors
          if stat.outcome == :loss && stat.moves * 2 > CASTLING_PLY
            uncastled_of += 1
            uncastled_losses += 1 if stat.castled_ply.nil?
          end
        end
        phase_stats = phases.to_h { |phase, tally| {phase, tally.stats} }

        with_clocks = stats.count(&.has_clocks)
        pressure = nil
        if with_clocks * 2 >= stats.size && (trouble.trouble_moves + trouble.calm_moves) > 0
          pressure = TimePressure.new(trouble.trouble_errors, trouble.trouble_moves,
            trouble.calm_errors, trouble.calm_moves)
        end

        openings = buckets.map do |label, members|
          OpeningBucket.new(label, members.size,
            members.count { |member| member.outcome == :win },
            members.count { |member| member.outcome == :draw },
            members.count { |member| member.outcome == :loss },
            mean(members.select { |member| member.moves >= MIN_MOVES }.compact_map(&.accuracy)),
            members.sum(&.labels.fetch(Label::Blunder, 0)))
        end.sort_by! { |bucket| -bucket.games }

        Report.new(
          user: user, from: stats.last.summary.played_at, to: stats.first.summary.played_at,
          games: stats.size, counted: counted.size,
          wins: stats.count { |stat| stat.outcome == :win },
          draws: stats.count { |stat| stat.outcome == :draw },
          losses: stats.count { |stat| stat.outcome == :loss },
          accuracy: mean(counted.compact_map(&.accuracy)),
          white_accuracy: mean(counted.select(&.side.white?).compact_map(&.accuracy)),
          black_accuracy: mean(counted.select(&.side.black?).compact_map(&.accuracy)),
          phases: phase_stats, labels: labels, openings: openings, pressure: pressure,
          uncastled_losses: uncastled_losses, uncastled_of: uncastled_of,
          worst: stats.flat_map(&.worst).sort_by! { |moment| -moment.loss }.first(10),
          classes: stats.group_by(&.time_class).transform_values(&.size), game_list: stats,
        )
      end

      private def mean(values : Array(Float64)) : Float64?
        values.empty? ? nil : values.sum / values.size
      end
    end

    # The report as the coach reads it: short, exact, and nothing in it
    # that the numbers do not say.
    module Digest
      extend self

      def of(report : Report, engine : String, depth : Int32) : String
        text = String.build do |io|
          io << "Trends for @#{report.user} across #{report.games} recent games (#{report.from} to #{report.to})\n"
          io << "Time classes: #{report.classes.to_a.sort_by { |_, count| -count }.map { |name, count| "#{count} #{name}" }.join(", ")}. "
          io << "Engine: #{engine} depth #{depth}.\n"
          io << "Overall: #{report.wins}W / #{report.draws}D / #{report.losses}L"
          io << " | avg accuracy #{pct(report.accuracy)}" if report.accuracy
          io << " (White: #{pct(report.white_accuracy)}, Black: #{pct(report.black_accuracy)})" if report.white_accuracy && report.black_accuracy
          io << "\n"
          io << "Errors (player only): #{report.labels.fetch(Label::Blunder, 0)} blunders, "
          io << "#{report.labels.fetch(Label::Mistake, 0)} mistakes, #{report.labels.fetch(Label::Miss, 0)} misses, "
          io << "#{report.labels.fetch(Label::Inaccuracy, 0)} inaccuracies\n"
          io << "By phase:\n"
          {Phase::Opening => "Opening (first 10 moves)", Phase::Middlegame => "Middlegame", Phase::Endgame => "Endgame"}.each do |phase, name|
            stats = report.phases[phase]
            io << "- #{name}: #{pct(stats.accuracy)} acc, #{stats.blunders} blunders, #{stats.mistakes} mistakes, #{stats.misses} misses\n"
          end
          if pressure = report.pressure
            io << "Time trouble: #{pressure.trouble_errors} errors in #{pressure.trouble_moves} moves (#{pct(pressure.trouble_rate)}) "
            io << "vs #{pressure.calm_errors} errors in #{pressure.calm_moves} calm moves (#{pct(pressure.calm_rate)})\n"
          end
          io << "Castling: never castled in #{report.uncastled_losses} of #{report.uncastled_of} losses (games lasting more than 12 moves).\n"
          io << "Openings:\n"
          report.openings.first(6).each do |bucket|
            io << "- #{bucket.label} (#{bucket.games} games): #{bucket.wins}W-#{bucket.draws}D-#{bucket.losses}L, #{pct(bucket.accuracy)} acc, #{bucket.blunders} blunders\n"
          end
          io << "Worst moments:\n"
          report.worst.first(6).each_with_index do |moment, index|
            io << "#{index + 1}. #{moment.played_at} vs #{moment.opponent} (#{moment.side}, move #{(moment.ply + 1) // 2}, #{moment.san}: #{moment.label.label_name}, "
            io << "-#{"%.1f" % moment.loss}, best: #{moment.best_san || "?"}, #{moment.phase.to_s.downcase}, "
            clock = moment.clock_left
            io << (clock ? "#{"%.0f" % clock}s left" : "no clock") << ")\n"
          end
        end
        clipped(text)
      end

      # The digest, never longer than the cap and never cut mid-character.
      private def clipped(text : String) : String
        return text if text.bytesize <= DIGEST_MAX

        cut = DIGEST_MAX
        while (text.byte_at(cut) & 0xC0) == 0x80
          cut -= 1
        end
        text.byte_slice(0, cut)
      end

      private def pct(value : Float64?) : String
        value ? "#{"%.1f" % (value * 100)}%" : "n/a"
      end
    end
  end
end

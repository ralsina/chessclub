require "./game"
require "process"

module Chessclub
  # An evaluation from white's point of view: positive is good for white.
  # When `mate_in` is set, one side mates in that many moves, and the sign
  # of `centipawns` says which (a mate in 0 is the side to move being
  # mated already, a checkmate).
  record Score, centipawns : Int32, mate_in : Int32? = nil do
    # What a mate counts as in pawns, less the further away it is, so that
    # a nearer mate is worth more than a farther one and losing a mate
    # reads as a big loss.
    MATE_PAWNS = 20.0

    # A mate in `moves`, as the engine states it: for the side to move when
    # positive, against it when zero or negative.
    def self.mate(moves : Int32) : Score
      new(moves > 0 ? 10_000 : -10_000, moves.abs)
    end

    def pawns : Float64
      if moves = mate_in
        ahead = MATE_PAWNS - moves * 0.05
        centipawns >= 0 ? ahead : -ahead
      else
        centipawns / 100.0
      end
    end

    # The position as expected score on an Elo logistic, 0..1: 1 is
    # winning, 0.5 even, 0 lost (expected score, not win probability).
    # A mated position is 0, a mating one 1; else an Elo logistic curve.
    def expected : Float64
      if mate_in
        return centipawns >= 0 ? 1.0 : 0.0
      end

      odds = 1.0 / (1.0 + 10.0 ** (-centipawns / 400.0))
      odds.clamp(0.005, 0.995)
    end

    # From the point of view of `side`.
    def for(side : Side) : Score
      side.white? ? self : flipped
    end

    def flipped : Score
      Score.new(-centipawns, mate_in)
    end

    # As shown next to a board: "+1.25", "-0.40", "M5" (white mates in 5),
    # "M-3" (black mates in 3).
    def to_s(io : IO) : Nil
      if moves = mate_in
        io << (centipawns >= 0 ? "M" : "M-") << moves
      else
        pawns = (centipawns / 100.0).abs
        io << (centipawns >= 0 ? "+" : "-") << ("%.2f" % pawns)
      end
    end
  end

  # One line of the engine's thinking: the move it starts with, the moves
  # it expects to follow, and how it rates the outcome for white.
  record Line, move : String, pv : Array(String), score : Score, depth : Int32

  # A finished evaluation of a position: how good it is for white, and the
  # engine's lines of play from it, the best first.
  record Evaluation, score : Score, lines : Array(Line)

  # What every engine answers to, whichever one is under the hood: the
  # window and the analyst drive the built-in faile and a UCI stockfish
  # exactly the same way.
  abstract class EngineBase
    # Rates `fen`, searching `depth` plies deep. A second ask while one
    # is running replaces it, the way a UCI engine obeys `stop`.
    abstract def evaluate(fen : String, depth : Int32) : Nil

    # The finished evaluation, once; nil while the engine is thinking.
    abstract def poll : Evaluation?

    # Stops a running search and frees whatever the engine holds.
    abstract def close : Nil

    # The engine's name, as the interface shows it.
    abstract def name : String

    # The deepest search the engine can be trusted with; a deeper
    # setting is clamped to this.
    abstract def max_depth : Int32

    # Identifies the engine down to everything its answers depend on —
    # which program, which build — so cached results are only reused
    # when they would be the same again.
    abstract def fingerprint : String

    # Starts a fresh game for analysis: clears transposition-table state
    # so a game's verdicts do not depend on what ran on this engine
    # before it (cold TT in reviews and batches alike).
    def new_game : Nil
    end
  end

  # Stockfish (or any UCI engine), asked to evaluate positions one at a
  # time. The engine works in a process of its own; #poll takes in whatever
  # it has printed so far and never waits, so a window can call it on each
  # frame without freezing on a long search.
  class Engine < EngineBase
    class Error < Exception
    end

    getter path : String

    # The engine's name, as the interface shows it: the command's own.
    def name : String
      File.basename(path.split(' ').first)
    end

    # A UCI engine takes any depth the interface offers.
    def max_depth : Int32
      20
    end

    # The program and its build: an upgraded stockfish rates
    # differently, so its cached answers do not carry over. Known from
    # the command alone, so a cache can be checked before the engine
    # is ever started.
    def self.fingerprint(command : String = locate) : String
      binary = command.split(' ').first
      info = File.info?(binary)
      stamp = info ? "#{info.modification_time.to_unix}-#{info.size}" : "unknown"
      "#{File.basename(binary)}-#{stamp}"
    end

    def fingerprint : String
      Engine.fingerprint(path)
    end

    @process : Process
    @pump_task : Fiber::ExecutionContext::Isolated
    @input : IO
    @output : IO::FileDescriptor
    @pending : String
    # Unfinished tail of the last pump batch, kept until its newline arrives.
    @carry : String = ""
    @lines : Hash(Int32, Line)
    # The rating of a position with no line of play (a checkmate), if any.
    @bare_score : Score?
    @white_to_move : Bool
    # Read on the window's thread, written on the pump's.
    @dead : Atomic(Bool) = Atomic(Bool).new(false)
    @closed : Atomic(Bool) = Atomic(Bool).new(false)
    @searching : Atomic(Bool) = Atomic(Bool).new(false)

    # Live engines only: closed ones leave the set so closed instances
    # (and their pipes and buffers) can be collected, while one process
    # exit hook still closes any engine nobody closed. `at_exit` blocks
    # pin whatever they capture until exit, so a per-instance
    # `at_exit { close }` would retain every engine ever opened.
    @@live_engines = Set(Engine).new
    @@live_lock = Mutex.new
    @@exit_hook_installed = false
    @@exit_hook_lock = Mutex.new

    def self.live_count : Int32
      @@live_lock.synchronize { @@live_engines.size }
    end

    def self.track(engine : Engine) : Nil
      first = @@exit_hook_lock.synchronize do
        unless @@exit_hook_installed
          @@exit_hook_installed = true
          true
        end
      end
      if first
        at_exit do
          pending = @@live_lock.synchronize { @@live_engines.to_a }
          pending.each(&.close)
        end
      end
      @@live_lock.synchronize { @@live_engines.add(engine) }
    end

    # Where the engine is: $CHESSCLUB_STOCKFISH, or `stockfish` on the path.
    def self.locate : String
      ENV["CHESSCLUB_STOCKFISH"]? || Process.find_executable("stockfish") ||
        raise Error.new("no stockfish found: install it, or set CHESSCLUB_STOCKFISH to where it is")
    end

    # `multipv` is how many different first moves the engine rates in each
    # position, the best first. `command` is the engine to run, which may
    # carry arguments after it.
    #
    # The engine gets one core: asked for a depth, Stockfish with more
    # threads searches many times more nodes to get there, and takes
    # longer, not less.
    def initialize(command : String = Engine.locate, multipv : Int32 = 3, threads : Int32 = 1)
      # The command may carry arguments; they go to the program itself,
      # not through a shell that would read spaces and metacharacters.
      program, *arguments = Process.parse_arguments(command)
      unless Process.find_executable(program)
        raise Error.new("cannot run #{command}: it is not there")
      end

      @path = command
      @process = begin
        Process.new(program, arguments, input: :pipe, output: :pipe, error: :close)
      rescue ex : File::NotFoundError
        raise Error.new("cannot run #{command}: #{ex.message}")
      end
      @input = @process.input.as(IO)
      @output = @process.output
      @pending = String.new
      @lock = Mutex.new
      @lines = {} of Int32 => Line
      @white_to_move = true
      @searching.set(false)
      # The pump runs on its own thread from the shared thread pool via an
      # Isolated context: a plain spawned fiber would starve while the UI
      # sits in the event loop, and unlike a Parallel context an Isolated
      # one RETURNS its thread to the pool when the pump exits (Parallel
      # contexts keep their parked thread forever and have no shutdown).
      @pump_task = Fiber::ExecutionContext::Isolated.new("engine-pump") { pump }
      self.class.track(self)
      begin
        send("uci")
        send("setoption name Threads value #{threads}")
        send("setoption name MultiPV value #{multipv}")
        send("isready")
      rescue ex
        close
        raise ex
      end
    end

    # Starts rating `fen`, searching `depth` plies deep. A second ask
    # while one is running stops the first: two searches sharing an
    # engine interleave their info lines and answer with nonsense.
    # `ucinewgame` tells UCI engines to drop transposition-table state.
    # Stockfish's UCI loop handles it synchronously before reading the
    # `position` and `go` that follow on the same pipe.
    def new_game : Nil
      send("ucinewgame")
    end

    def evaluate(fen : String, depth : Int32) : Nil
      stop_searching
      @lines.clear
      @bare_score = nil
      @white_to_move = fen.split(' ')[1]? == "w"
      send("position fen #{fen}")
      send("go depth #{depth}")
      @searching.set(true)
    end

    # Waits out a running search, if there is one. The pump keeps
    # gathering while the engine obeys the stop.
    private def stop_searching : Nil
      return unless @searching.get

      send("stop")
      deadline = Time.instant + 5.seconds
      while Time.instant < deadline && @searching.get
        read_lines
        sleep 5.milliseconds unless @searching.get
      end
      @searching.set(false)
    end

    # Takes in what the engine has printed. Returns the finished
    # evaluation (with no lines where there is no move, as in a checkmate),
    # or nil while it is still thinking.
    def poll : Evaluation?
      raise Error.new("the engine stopped (#{@path})") if @dead.get

      return unless read_lines

      lines = @lines.keys.sort!.map { |index| @lines[index] }
      Evaluation.new(lines.first?.try(&.score) || @bare_score || Score.new(0), lines)
    end

    # Asks the engine to quit and waits for it to go — briefly. An
    # engine that ignores the quit is terminated, then killed, so that
    # closing a review never hangs on it.
    def close : Nil
      return if @closed.get

      @closed.set(true)
      @@live_lock.synchronize { @@live_engines.delete(self) }
      begin
        send("quit")
      rescue IO::Error | Error
        # Already gone: the pipe broke on the way out.
      end
      wait_for_exit(2.seconds)
      unless @process.terminated?
        @process.terminate
        wait_for_exit(1.second)
        @process.terminate(graceful: false) unless @process.terminated?
        @process.wait
      end
      finish_pump
    end

    # Joins the pump fiber so its pooled thread returns to the thread pool
    # before close returns (and before the next engine is opened).
    private def finish_pump : Nil
      task = @pump_task
      deadline = Time.instant + 1.second
      while task.running? && Time.instant < deadline
        sleep 5.milliseconds
      end
      unless task.running?
        task.wait
        return
      end

      # Something is still holding the write end open: closing our read end
      # breaks the pump's read so the fiber can exit.
      begin
        @output.close
      rescue IO::Error
      end
      task.wait
    rescue
      # Pump already gone or join failed: nothing left to do on close.
    end

    private def wait_for_exit(limit : Time::Span) : Nil
      deadline = Time.instant + limit
      until @process.terminated? || Time.instant >= deadline
        sleep 20.milliseconds
      end
    end

    # Writes one UCI command; a pipe the engine has stopped reading is
    # reported as Engine::Error like every other engine failure, never
    # as a raw IO::Error (which callers' `rescue Engine::Error` misses).
    private def send(command : String) : Nil
      @input << command << '\n'
      @input.flush
    rescue IO::Error
      raise Error.new("the engine stopped (#{@path})")
    end

    # The engine's output arrives through a pump fiber: a plain read on
    # a quiet pipe suspends the calling fiber, and the caller is the UI
    # thread, which must never wait on the engine. The fiber may suspend
    # as it pleases; everything it gathers crosses to the UI through
    # the lock.
    private def pump : Nil
      buffer = Bytes.new(4096)
      loop do
        count = @output.read(buffer)
        break if count.zero?

        @lock.synchronize { @pending += String.new(buffer[0, count]) }
      end
    rescue
      # The pipe broke: the engine is gone.
    ensure
      @dead.set(true)
    end

    # Moves whatever complete lines the pump has gathered through the
    # parser, holding back any tail without a newline until it finishes.
    # Lines after `bestmove` in the same batch are drained without being
    # mixed into this search's results. True once `bestmove` arrived.
    private def read_lines : Bool
      batch = @lock.synchronize { moved = @pending; @pending = String.new; moved }

      bytes = (@carry + batch).to_slice
      cut = -1
      bytes.each_with_index { |byte, i| cut = i if byte == 10_u8 }
      return false if cut < 0

      complete = String.new(bytes[0, cut + 1])
      @carry = String.new(bytes[cut + 1, bytes.size - cut - 1])

      finished = false
      complete.each_line do |line|
        next if finished
        finished = true if take(line.strip)
      end
      finished
    end

    # Takes one line of output; true when it is the end of the evaluation.
    private def take(line : String) : Bool
      take_info(line) if line.starts_with?("info ")
      if line.starts_with?("bestmove")
        @searching.set(false)
        return true
      end

      false
    end

    private def take_info(line : String) : Nil
      words = line.split
      return unless words.includes?("score")
      # A score the search has only bounded, from below or above, is not a
      # rating yet.
      return if words.includes?("lowerbound") || words.includes?("upperbound")

      score_at = words.index("score") || return
      score = take_score(words, score_at + 1)
      return unless score

      if pv_at = words.index("pv")
        pv = words[(pv_at + 1)..]
        return if pv.empty?
      else
        @bare_score = score.for(@white_to_move ? Side::White : Side::Black)
        return
      end
      depth = words.index("depth").try { |position| words[position + 1]?.try &.to_i32? } || 0
      index = words.index("multipv").try { |position| words[position + 1]?.try &.to_i32? } || 1

      # UCI rates a position for the side to move; the app keeps white's view.
      @lines[index] = Line.new(pv.first, pv, score.for(@white_to_move ? Side::White : Side::Black), depth)
    end

    private def take_score(words : Array(String), at : Int32) : Score?
      kind = words[at]?
      amount = words[at + 1]?.try &.to_i32?
      return unless amount

      case kind
      when "cp"   then Score.new(amount)
      when "mate" then Score.mate(amount)
      end
    end
  end

  # What the engine made of one position of the game: its rating, and the
  # best move in it.
  record Verdict, ply : Int32, score : Score, best : Move?, best_san : String?, alternatives : Array(Line)

  # Has the engine rate every position of a game, from the first to the
  # last, one at a time: #start begins and #poll takes the next result in.
  class Analyst
    getter total : Int32
    getter verdicts = {} of Int32 => Verdict
    # Set when the engine dies or fails mid-run; the analyst closes the
    # engine and marks itself finished rather than raising into screens.
    getter error : String? = nil

    def initialize(@game : Game, @engine : EngineBase, @depth : Int32)
      @total = game.size
      @position = Position.new(game.start_fen)
      @ply = 0
    end

    def started? : Bool
      @started == true
    end

    def running? : Bool
      started? && !finished?
    end

    # True once every position has been rated.
    def finished? : Bool
      @finished == true
    end

    def start : Nil
      return if started?

      @started = true
      begin
        @engine.new_game
        @engine.evaluate(@position.fen, @depth)
      rescue ex : Engine::Error
        fail_run(ex.message)
      end
    end

    def poll : Nil
      return unless running?
      begin
        return unless evaluation = @engine.poll

        record(@ply, evaluation)
        if @ply < @total && (move = @game.move_at(@ply + 1))
          @position.play(move)
          @ply += 1
          @engine.evaluate(@position.fen, @depth)
        else
          @finished = true
        end
      rescue ex : Engine::Error
        fail_run(ex.message)
      end
    end

    private def fail_run(message : String?) : Nil
      @error = message || "the engine failed"
      @finished = true
      @engine.close
    end

    private def record(ply : Int32, evaluation : Evaluation) : Nil
      best = evaluation.lines.first?.try { |line| move_in_position(line) }
      verdicts[ply] = Verdict.new(ply, evaluation.score, best, best.try { |move| San.of(@position, move) }, evaluation.lines)
    end

    # The move a line of the engine starts with, in the position being rated.
    private def move_in_position(line : Line) : Move?
      @position.from_uci(line.move)
    end
  end

  # The moves, graded the way chess.com's review grades them: buckets by
  # expected points lost, plus the rule-based ones (Great, Brilliant,
  # Miss) on top.
  enum Label
    Brilliant
    Great
    Best
    Excellent
    Good
    Miss
    Inaccuracy
    Mistake
    Blunder

    # The mark in the move list, in the style of the standard annotation
    # symbols.
    def mark : String
      case self
      when Brilliant  then "!!"
      when Great      then "!"
      when Best       then "★"
      when Excellent  then "!"
      when Good       then "✓"
      when Miss       then "✗"
      when Inaccuracy then "?!"
      when Mistake    then "?"
      when Blunder    then "??"
      else                 ""
      end
    end

    def label_name : String
      to_s.downcase
    end
  end

  # What the engine thought of one move of the game: how much it gave up
  # compared with what it rated the position before it, and what it would
  # have played instead.
  record Judgement, ply : Int32, move : Move, before : Score, after : Score, loss : Float64,
    best : Move?, best_san : String?, label : Label do
    # The better move, when there is one worth pointing at.
    def better? : Move?
      best if label.in?(Label::Miss, Label::Inaccuracy, Label::Mistake, Label::Blunder) && best
    end

    def to_s(io : IO) : Nil
      io << label.label_name << " (" << ("%.2f" % loss) << ")"
    end
  end

  # Turns the engine's ratings of a game's positions into a judgement of
  # each of its moves, on chess.com's published Expected Points bands:
  # Best 0, Excellent 0.02, Good 0.05, Inaccuracy 0.10, Mistake 0.20,
  # Blunder past that — measured on `Score#expected`, a rating-free Elo
  # logistic proxy (chess.com's own Expected Points curve is private and
  # rating-dependent). With the rule-based grades on top — Great for the
  # only good move or a decisive swing, Brilliant for a good piece
  # sacrifice, Miss for failing to keep a winning position. Accuracy is
  # measured separately in `Accuracy` on Lichess's Win% model.
  module Review
    # The buckets, as expected points lost.
    EXCELLENT  = 0.02
    GOOD       = 0.05
    INACCURACY = 0.10
    MISTAKE    = 0.20
    # How much worse the engine's second line must be, in expected
    # points, for its best move to count as the only good one.
    ONLY_GOOD_GAP = 0.20
    # From here on the mover was winning; failing to keep it is a Miss.
    WINNING = 0.70

    # A judgement for each move whose position before and after are both
    # rated, by move number. The position walks forward alongside, so the
    # special grades can look at the actual board.
    def self.of(game : Game, verdicts : Hash(Int32, Verdict)) : Hash(Int32, Judgement)
      judgements = {} of Int32 => Judgement
      position = Position.new(game.start_fen)
      (1..game.size).each do |ply|
        before = verdicts[ply - 1]?
        after = verdicts[ply]?
        move = game.move_at(ply)
        next unless before && after && move

        judgements[ply] = judge(move, before, after, ply, position, game.white_moves_first?)
        position.play(move)
      end
      judgements
    end

    def self.judge(move : Move, before : Verdict, after : Verdict, ply : Int32,
                   position : Position, white_first : Bool = true) : Judgement
      mover = mover_of(ply, white_first)
      loss = before.score.for(mover).pawns - after.score.for(mover).pawns
      was_best = before.best == move
      only_good = only_good_move?(before, mover)
      ep_before = before.score.for(mover).expected
      ep_after = after.score.for(mover).expected
      top = before.alternatives.first?.try(&.score.for(mover).expected) || ep_before
      pv = before.alternatives.first?.try(&.pv) || [] of String
      # "Best" covers the engine's own choice and anything as good as it:
      # every move that delivers a mate there is one of the best.
      near_best = was_best || ep_after >= top - 0.01
      label = classify(ep_before - ep_after, near_best, only_good,
        sacrifice?(position, move, pv), ep_before, ep_after)
      Judgement.new(ply, move, before.score, after.score, loss, before.best, before.best_san, label)
    end

    def self.classify(ep_loss : Float64, near_best : Bool, only_good : Bool,
                      sacrifice : Bool, ep_before : Float64, ep_after : Float64) : Label
      if ep_loss <= EXCELLENT || near_best
        # The rule-based grades: the only good move or a decisive swing is
        # Great, and a good sacrifice on top of that is Brilliant.
        special(ep_loss, only_good, sacrifice, ep_before, ep_after) ||
          (near_best ? Label::Best : Label::Excellent)
      elsif ep_before >= WINNING && ep_loss >= INACCURACY
        # The mover was winning and let it slip: a Miss, whatever the
        # plain bucket would have called it.
        Label::Miss
      else
        bucket(ep_loss)
      end
    end

    private def self.special(ep_loss : Float64, only_good : Bool, sacrifice : Bool,
                             ep_before : Float64, ep_after : Float64) : Label?
      return unless ep_loss <= EXCELLENT

      swing = (ep_before <= 0.50 && ep_after >= 0.65) ||
              (ep_before <= 0.35 && ep_after >= 0.50)
      return unless only_good || swing

      return Label::Brilliant if sacrifice && ep_before <= 0.85 && ep_after >= 0.50

      Label::Great
    end

    # The plain buckets by expected points lost.
    private def self.bucket(ep_loss : Float64) : Label
      return Label::Good if ep_loss <= GOOD
      return Label::Inaccuracy if ep_loss <= INACCURACY
      return Label::Mistake if ep_loss <= MISTAKE

      Label::Blunder
    end

    # True when the engine's second line is clearly worse than its first:
    # its best move was the only good one.
    def self.only_good_move?(before : Verdict, mover : Side) : Bool
      lines = before.alternatives
      return false unless lines.size >= 2

      lines.first.score.for(mover).expected - lines[1].score.for(mover).expected >= ONLY_GOOD_GAP
    end

    # A good piece sacrifice: the move gives up material worth at least a
    # pawn over what it captures, and the engine's own best line has the
    # opponent taking the moved piece. An approximation of chess.com's
    # "good sacrifice", which their model judges more deeply.
    def self.sacrifice?(position : Position, move : Move, pv : Array(String)) : Bool
      gained = move.captured.try { |kind| PIECE_VALUES[kind] } || 0
      at_risk = PIECE_VALUES[move.piece] - gained
      return false unless at_risk >= 1
      return false unless pv.size >= 2

      # The reply is looked up after the move, on the board as it will be.
      position.play(move)
      reply = pv[1].try { |uci| position.from_uci(uci) }
      position.undo
      return false unless reply

      reply.to == move.to && reply.captured == move.piece
    end

    PIECE_VALUES = {Kind::Pawn => 1, Kind::Knight => 3, Kind::Bishop => 3,
                    Kind::Rook => 5, Kind::Queen => 9, Kind::King => 0}

    # The side that played the move number `ply`: white on odd numbers,
    # unless the game started from a position with Black to move.
    def self.mover_of(ply : Int32, white_first : Bool = true) : Side
      (ply.odd? == white_first) ? Side::White : Side::Black
    end
  end

  # Move and game accuracy on Lichess's published Win% model
  # (https://lichess.org/page/accuracy): Win% comes from a logistic
  # calibrated by Lichess on real game outcomes, and a move's accuracy
  # decays exponentially with the Win% it loses. Lichess's exact game
  # aggregation is a volatility-weighted / harmonic blend; Chessclub
  # averages per-move accuracies for game, colour and phase scores so
  # phase and colour subsets use the same aggregation as the game.
  #
  # Labels in `Review` deliberately do NOT use this curve: they follow
  # chess.com's Expected Points bands on `Score#expected` (an Elo logistic),
  # and chess.com's own accuracy (CAPS2) is private. Two named models, not
  # two curves pretending to be one.
  module Accuracy
    CURVE      = 0.00368208 # Lichess Win% logistic slope, in inverse centipawns
    ACC_SCALE  =   103.1668 # published per-move accuracy curve constants
    ACC_DECAY  =    0.04354
    ACC_OFFSET =     3.1669

    # Each side's accuracy over the whole game; a side that did not move
    # at all (or whose moves are not all judged) has none.
    record Totals, white : Float64?, black : Float64?

    # The chance of winning a position, 0..100, from `mover`'s point of
    # view: a mate is certainty, anything else a logistic curve over the
    # centipawns.
    def self.win_percent(score : Score, mover : Side) : Float64
      score = score.for(mover)
      return score.centipawns >= 0 ? 100.0 : 0.0 if score.mate_in

      100.0 / (1.0 + Math.exp(-CURVE * score.centipawns))
    end

    # One move's accuracy on Lichess's published per-move curve:
    #   103.1668 * exp(-0.04354 * (Win% before - Win% after)) - 3.1669
    # A move that loses no winning chance scores 100; the curve clamps
    # to 0..100. Dropping one pawn from equality (~9.1 Win% points) is
    # about 66; missing a mate in one (~50 points) is about 8.5.
    def self.move(before : Score, after : Score, mover : Side) : Float64
      drop = (win_percent(before, mover) - win_percent(after, mover)).clamp(0.0, 100.0)
      return 100.0 if drop <= 0.0

      (ACC_SCALE * Math.exp(-ACC_DECAY * drop) - ACC_OFFSET).clamp(0.0, 100.0)
    end

    # Both sides' accuracy over a game once every one of its moves is
    # judged; nil while the analysis is short.
    def self.game(judgements : Hash(Int32, Judgement), size : Int32, white_first : Bool = true) : Totals?
      return unless judgements.size >= size && size > 0

      white_sum = 0.0
      white_moves = 0
      black_sum = 0.0
      black_moves = 0
      judgements.each_value do |judgement|
        mover = Review.mover_of(judgement.ply, white_first)
        value = move(judgement.before, judgement.after, mover)
        if mover.white?
          white_sum += value
          white_moves += 1
        else
          black_sum += value
          black_moves += 1
        end
      end
      Totals.new(mean(white_sum, white_moves), mean(black_sum, black_moves))
    end

    private def self.mean(sum : Float64, count : Int32) : Float64?
      count > 0 ? sum / count : nil
    end
  end
end

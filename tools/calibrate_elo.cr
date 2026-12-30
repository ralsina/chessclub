require "option_parser"
require "json"
require "../src/faile"
require "../src/opponent_policy"

# Offline opponent-strength calibration runner (not shipped in app code).
# Plays symmetric player-vs-player round-robin matches between policy
# profiles on built-in faile and external UCI engines (Stockfish or Maia-3).
#
# Player spec forms:
#   policy:depth:temperature:blunder[:multipv]   (faile candidates + policy)
#   maia:SelfElo[:temperature]                  (external Maia-3 UCI)
#   stockfish:Elo                               (UCI_LimitStrength UCI_Elo)
#
# Build and run:
#   crystal build tools/calibrate_elo.cr -o bin/calibrate-elo
#   bin/calibrate-elo --pairs "maia:800@maia:1100,policy:2:0.7:0.07@maia:800" \
#     --games 12 --jobs 10
module CalibrateElo
  STOCKFISH_CMD = ENV["CHESSCLUB_STOCKFISH"]? || "stockfish"
  MAIA_CMD      = ENV["MAIA3_CMD"]? || "#{ENV["HOME"]}/.cache/maia3-venv/bin/maia3-5m --device cpu --no-use-amp"
  MAX_PLIES     = 100

  alias Score = NamedTuple(a_wins: Int32, draws: Int32, b_wins: Int32, games: Int32)

  class UciProcess
    @process : Process
    @in : IO
    @lines : Channel(String)

    def initialize(command : String)
      program, *args = Process.parse_arguments(command)
      env = {"OMP_NUM_THREADS" => "1", "MKL_NUM_THREADS" => "1", "OPENBLAS_NUM_THREADS" => "1"}
      @process = Process.new(program, args, input: :pipe, output: :pipe, error: :close, env: env)
      @in = @process.input
      out_io = @process.output
      @lines = Channel(String).new(512)
      ch = @lines
      spawn do
        while line = out_io.gets
          ch.send(line)
        end
      rescue IO::Error
      ensure
        ch.close
      end
    end

    def init_uci(setup : Hash(String, String)) : Nil
      send("uci")
      read_until("uciok", 60.0)
      apply_options(setup)
    end

    def apply_options(setup : Hash(String, String)) : Nil
      setup.each { |key, value| send("setoption name #{key} value #{value}") }
      send("isready")
      read_until("readyok", 60.0)
    end

    def new_game : Nil
      send("ucinewgame")
      send("isready")
      read_until("readyok", 30.0)
    end

    def best_move(moves : Array(String), go : String, timeout : Float64 = 30.0) : String?
      cmd = "position startpos"
      cmd += " moves #{moves.join(" ")}" unless moves.empty?
      send(cmd)
      send("go #{go}")
      line = read_until("bestmove", timeout)
      line.try { |text| text.split[1]? }
    end

    def close : Nil
      begin
        send("quit")
      rescue
      end
      deadline = Time.instant + 1.second
      while !@process.terminated? && Time.instant < deadline
        sleep 20.milliseconds
      end
      @process.terminate unless @process.terminated?
      @process.wait rescue nil
      @in.close rescue nil
    end

    private def send(line : String) : Nil
      @in << line << '\n'
      @in.flush
    end

    private def read_until(prefix : String, timeout : Float64) : String?
      deadline = Time.instant + timeout.seconds
      loop do
        remaining = deadline - Time.instant
        return if remaining <= Time::Span.zero

        select
        when line = @lines.receive?
          return unless line
          return line if line.strip.starts_with?(prefix)
        when timeout(remaining)
          return
        end
      end
    end
  end

  abstract class Player
    abstract def label : String
    abstract def move_uci(position : Chessclub::Position, history : Array(String)) : String?

    def new_game : Nil
    end

    def close : Nil
    end

    def self.build(spec : String, seed : Int32) : Player
      kind, rest = spec.split(":", 2)
      parts = rest.split(":")
      case kind
      when "policy"
        raise "policy spec needs depth:temp:blunder" if parts.size < 3
        multipv = parts[3]?.try(&.to_i) || 6
        profile = Chessclub::OpponentPolicy::Profile.new(0, parts[0].to_i, parts[1].to_f64, parts[2].to_f64)
        PolicyPlayer.new(profile, multipv, Random.new(seed))
      when "maia"
        temp = parts[1]? || "1.0"
        player = MaiaPlayer.new
        player.setup(parts[0], temp)
        player
      when "stockfish"
        player = StockfishPlayer.new
        player.setup(parts[0])
        player
      else
        raise "unknown player spec #{spec}"
      end
    end
  end

  class PolicyPlayer < Player
    @engine : Chessclub::FaileEngine

    def initialize(@profile : Chessclub::OpponentPolicy::Profile, multipv : Int32, @rng : Random)
      @engine = Chessclub::FaileEngine.new(multipv: multipv)
    end

    def label : String
      "policy"
    end

    def new_game : Nil
      @engine.new_game
    end

    def move_uci(position : Chessclub::Position, history : Array(String)) : String?
      @engine.evaluate(position.fen, @profile.depth)
      deadline = Time.instant + 30.seconds
      loop do
        if ev = @engine.poll
          move = Chessclub::OpponentPolicy.choose(position, ev.lines, @profile, @rng)
          return move.try(&.to_s) || position.legal_moves.first?.try(&.to_s)
        end
        raise "faile timeout" if Time.instant > deadline
        sleep 2.milliseconds
      end
    end

    def close : Nil
      @engine.close
    end
  end

  class MaiaPlayer < Player
    @uci : UciProcess?
    @go = "nodes 1"

    def setup(elo : String, temp : String) : Nil
      uci = UciProcess.new(MAIA_CMD)
      uci.init_uci({"SelfElo" => elo, "OppoElo" => "1500", "Temperature" => temp})
      @uci = uci
      @elo_label = elo
    end

    def label : String
      "maia"
    end

    def new_game : Nil
      @uci.try(&.new_game)
    end

    def move_uci(position : Chessclub::Position, history : Array(String)) : String?
      @uci.try(&.best_move(history, @go))
    end

    def close : Nil
      @uci.try(&.close)
    end
  end

  class StockfishPlayer < Player
    @uci : UciProcess?

    def setup(elo : String) : Nil
      uci = UciProcess.new(STOCKFISH_CMD)
      uci.init_uci({"UCI_LimitStrength" => "true", "UCI_Elo" => elo, "Threads" => "1"})
      @uci = uci
    end

    def label : String
      "stockfish"
    end

    def new_game : Nil
      @uci.try(&.new_game)
    end

    def move_uci(position : Chessclub::Position, history : Array(String)) : String?
      @uci.try(&.best_move(history, "movetime 100"))
    end

    def close : Nil
      @uci.try(&.close)
    end
  end

  def self.piece_value(kind : Chessclub::Kind) : Int32
    case kind
    when .pawn?   then 100
    when .knight? then 320
    when .bishop? then 330
    when .rook?   then 500
    when .queen?  then 900
    else               0
    end
  end

  def self.material_balance(position : Chessclub::Position) : Int32
    total = 0
    8.times do |rank|
      8.times do |file|
        if piece = position.piece_on(Chessclub::Square.new(file, rank))
          value = piece_value(piece.kind)
          total += piece.side.white? ? value : -value
        end
      end
    end
    total
  end

  # Returns {final position, plies played, explicit mate result or nil}.
  def self.play_moves(player_a : Player, player_b : Player, a_white : Bool) : {Chessclub::Position, Int32, Int32?}
    position = Chessclub::Position.new(Chessclub::Position::START)
    history = [] of String
    plies = 0
    while plies < MAX_PLIES && !position.checkmate? && !position.stalemate? && !position.drawn?
      turn_a = position.side_to_move.white? == a_white
      mover = turn_a ? player_a : player_b
      uci = mover.move_uci(position, history)
      return {position, plies, 0} unless uci
      move = position.from_uci(uci)
      return {position, plies, 0} unless move
      history << uci
      position.play(move)
      plies += 1
      if position.checkmate?
        white_won = !position.side_to_move.white?
        return {position, plies, white_won == a_white ? 1 : -1}
      end
    end
    {position, plies, nil}
  end

  # Returns 1 (A win), 0 (draw) or -1 (B win) where A played `a_white`.
  def self.play_game(player_a : Player, player_b : Player, a_white : Bool, rng : Random) : Int32
    player_a.new_game
    player_b.new_game
    position, plies, result = play_moves(player_a, player_b, a_white)
    return result if result

    return 0 if plies < MAX_PLIES
    diff = material_balance(position)
    a_diff = a_white ? diff : -diff
    return 1 if a_diff > 200
    return -1 if a_diff < -200
    0
  end

  def self.play_match(spec_a : String, spec_b : String, games : Int32, seed : Int32) : Score
    rng = Random.new(seed)
    player_a = Player.build(spec_a, seed)
    player_b = Player.build(spec_b, seed + 1)
    a_wins = 0
    draws = 0
    b_wins = 0
    played = 0
    begin
      games.times do |game_index|
        a_white = game_index.even?
        begin
          result = play_game(player_a, player_b, a_white, rng)
        rescue IO::Error
          # Dropped reference process on one game: skip it, keep the rest.
          next
        end
        played += 1
        if result == 1
          a_wins += 1
        elsif result == -1
          b_wins += 1
        else
          draws += 1
        end
      end
    ensure
      player_a.close
      player_b.close
    end
    {a_wins: a_wins, draws: draws, b_wins: b_wins, games: played}
  end

  class Options
    property? worker : Bool = false
    property spec_a : String = ""
    property spec_b : String = ""
    property pairs_arg : String = ""
    property games : Int32 = 12
    property jobs : Int32 = 10
    property out_path : String = ""
    property results_path : String = ""
    property seed : Int32 = 42
  end

  def self.parse_options : Options
    options = Options.new
    OptionParser.parse(ARGV) do |parser|
      parser.on("--worker", "run single pairing") { options.worker = true }
      parser.on("--a SPEC", "player A spec") { |val| options.spec_a = val }
      parser.on("--b SPEC", "player B spec") { |val| options.spec_b = val }
      parser.on("--pairs LIST", "comma-separated specA@specB") { |val| options.pairs_arg = val }
      parser.on("--games N", "games per pairing") { |val| options.games = val.to_i }
      parser.on("--jobs J", "parallel workers") { |val| options.jobs = val.to_i }
      parser.on("--out PATH", "worker JSON output path") { |val| options.out_path = val }
      parser.on("--results PATH", "append results as JSONL on completion") { |val| options.results_path = val }
      parser.on("--seed N", "base random seed") { |val| options.seed = val.to_i }
    end
    options
  end

  def self.run_jobs(options : Options, pairs : Array({String, String})) : Array(JSON::Any)
    total_tasks = pairs.size
    queue = Channel({Int32, String, String}).new(total_tasks + 16)
    results = [] of JSON::Any
    results_lock = Mutex.new
    temp_dir = Dir.tempdir

    pairs.each_with_index do |(spec_a, spec_b), idx|
      queue.send({idx, spec_a, spec_b})
    end

    done_channel = Channel(Bool).new(options.jobs)
    options.jobs.times do |worker_id|
      spawn do
        loop do
          task = begin
            queue.receive
          rescue Channel::ClosedError
            break
          end
          pair_idx, spec_a, spec_b = task
          task_seed = options.seed + pair_idx * 100
          out_file = File.join(temp_dir, "calib-#{Process.pid}-#{worker_id}-#{pair_idx}.json")
          File.delete?(out_file)
          exec_cmd = PROGRAM_NAME.ends_with?(".cr") ? ["crystal", "run", File.expand_path(PROGRAM_NAME), "--"] : [File.expand_path(PROGRAM_NAME)]
          args = exec_cmd[1..] + ["--worker", "--a", spec_a, "--b", spec_b,
                                  "--games", options.games.to_s, "--seed", task_seed.to_s, "--out", out_file]
          status = Process.run(exec_cmd[0], args, output: Process::Redirect::Close, error: Process::Redirect::Inherit)
          parsed = if status.success? && File.file?(out_file)
                     JSON.parse(File.read(out_file)) rescue nil
                   end
          File.delete?(out_file)
          if entry = parsed
            results_lock.synchronize do
              results << entry
              if path = options.results_path.presence
                File.open(path, "a") { |file| file.puts(entry.to_json); file.flush }
              end
              STDERR.puts "completed #{results.size}/#{total_tasks}: #{spec_a} vs #{spec_b} A#{entry["a_wins"]} D#{entry["draws"]} B#{entry["b_wins"]} (#{entry["games"]})"
            end
          else
            STDERR.puts "worker failed for #{spec_a} vs #{spec_b}"
          end
        end
        done_channel.send(true)
      end
    end
    queue.close
    options.jobs.times { done_channel.receive }
    results
  end

  def self.to_json_array(results : Array(JSON::Any)) : String
    JSON.build do |json|
      json.array do
        results.each do |entry|
          json.object do
            %w[a b a_wins draws b_wins games].each do |key|
              if key == "a" || key == "b"
                json.field key, entry[key].as_s
              else
                json.field key, entry[key].as_i
              end
            end
          end
        end
      end
    end
  end
end

options = CalibrateElo.parse_options
if options.worker?
  res = CalibrateElo.play_match(options.spec_a, options.spec_b, options.games, options.seed)
  json = {a: options.spec_a, b: options.spec_b, a_wins: res[:a_wins], draws: res[:draws], b_wins: res[:b_wins], games: res[:games]}.to_json
  options.out_path.empty? ? puts(json) : File.write(options.out_path, json)
  exit 0
end

pairs = options.pairs_arg.split(",").reject(&.empty?).map do |pair_str|
  spec_a, spec_b = pair_str.split("@", 2)
  {spec_a, spec_b}
end
if pairs.empty?
  STDERR.puts "usage: --pairs 'specA@specB,...' [--games N] [--jobs J]"
  exit 2
end

puts CalibrateElo.to_json_array(CalibrateElo.run_jobs(options, pairs))

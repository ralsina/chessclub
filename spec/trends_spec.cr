require "spec"
require "../src/trends"
require "../src/preheat"

# A player's games with the engine's word on every position, made up so
# the arithmetic can be checked by hand.
module Chessclub
  # A player's games with the engine's word on every position, made up so
  # the arithmetic can be checked by hand.
  module TrendFixtures
    PLAYER = "ralsina"

    # Every position's rating: even, except where `drops` names a ply
    # whose mover gives up that many centipawns.
    def self.verdicts(game : Game, drops : Hash(Int32, Int32) = {} of Int32 => Int32) : Hash(Int32, Verdict)
      score = 0
      result = {0 => Verdict.new(0, Score.new(0), nil, nil, [] of Line)}
      white_first = game.white_moves_first?
      (1..game.size).each do |ply|
        if drop = drops[ply]?
          score += Review.mover_of(ply, white_first).white? ? -drop : drop
        end
        result[ply] = Verdict.new(ply, Score.new(score), nil, nil, [] of Line)
      end
      result
    end

    def self.summary(white : String, black : String, result : String,
                     time_class : String = "blitz") : Summary
      won = result == "1-0"
      lost = result == "0-1"
      Summary.new(
        url: "https://example.test/#{white}-#{black}", white: white, black: black,
        white_result: won ? "win" : (lost ? "loss" : "draw"),
        black_result: lost ? "win" : (won ? "loss" : "draw"),
        time_class: time_class, rated: true, end_time: 1_769_000_000_i64, pgn: "",
      )
    end

    # Two short games, as the games list hands them over.
    def self.batch_summaries : Array(Summary)
      pgns = ["1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0", "1. e4 e5 2. Nf3 Nc6 *"]
      pgns.each_with_index.map do |pgn, index|
        Summary.new("https://example.test/#{index}", "ralsina", "Opp#{index}", "win", "loss", "blitz", true,
          1_769_000_000_i64 + index, pgn)
      end.to_a
    end

    # Pulls a batch along until it is done, as the screen's frames would
    # — with a breath between frames for the engine process to answer.
    def self.drive(batch : Trends::Batch, frames : Int32 = 20_000) : Nil
      frames.times do
        batch.poll
        return if batch.done?

        sleep 1.millisecond
      end
    end

    # A game with a clock on every move — four minutes and change left,
    # whatever `clock_at` says for a ply — under the given control.
    CLOCK = "0:04:3%d"

    def self.game(white : String, black : String, result : String = "*",
                  control : String = "300", clock_at : Hash(Int32, String) = {} of Int32 => String) : Game
      moves = "1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 7. Bb3 d6 8. c3 O-O"
      text = String.build do |io|
        io << %([Event "?"]\n[Site "?"]\n[White "#{white}"]\n[Black "#{black}"]\n[Result "#{result}"]\n)
        io << %([TimeControl "#{control}"]\n[ECO "C77"]\n[Opening "Ruy Lopez"]\n\n)
        ply = 0
        moves.split(' ').each do |token|
          io << token << ' '
          next if token.ends_with?('.')

          ply += 1
          io << "{[%clk #{clock_at[ply]? || CLOCK % (ply % 10)}]} "
        end
        io << result
      end
      Game.load(text)
    end
  end

  describe "Trends::Stats" do
    it "tells the phases apart by the board and the move count" do
      Trends::Stats.phase_of(10, 62.0).should eq(Trends::Phase::Opening)
      Trends::Stats.phase_of(25, 40.0).should eq(Trends::Phase::Middlegame)
      Trends::Stats.phase_of(10, 20.0).should eq(Trends::Phase::Endgame)
      Trends::Stats.phase_of(40, 18.0).should eq(Trends::Phase::Endgame)
    end

    it "counts a blunder under the clock as time trouble, by the control's base" do
      game = TrendFixtures.game("Ana", "ralsina", control: "300", clock_at: {6 => "0:00:10"})
      drops = {6 => 600}
      stats = Trends::Stats.of(0, TrendFixtures.summary("Ana", "ralsina", "*"),
        game, TrendFixtures.verdicts(game, drops), TrendFixtures::PLAYER)

      stats.side.should eq(Side::Black)
      stats.moves.should eq(8)
      stats.trouble_moves.should eq(1)
      stats.trouble_errors.should eq(1)
      stats.worst.first?.try(&.ply).should eq(6)
      stats.worst.first?.try(&.clock_left).should eq(10.0)
      # Black castled on move 8.
      stats.castled_ply.should eq(16)
    end

    it "takes a bullet game's trouble line as 15 seconds" do
      game = TrendFixtures.game("ralsina", "Ben", control: "60", clock_at: {1 => "0:00:20"})
      stats = Trends::Stats.of(0, TrendFixtures.summary("ralsina", "Ben", "*", time_class: "bullet"),
        game, TrendFixtures.verdicts(game), TrendFixtures::PLAYER)

      # 20 seconds is plenty in a 60-second game, by the bullet line.
      stats.trouble_moves.should eq(0)
    end

    it "credits a player who starts with Black to move" do
      fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"
      game = Game.load(%([FEN "#{fen}"]\n[SetUp "1"]\n\n1... e5 2. Nf3))
      verdicts = TrendFixtures.verdicts(game, {1 => 500})
      stats = Trends::Stats.of(0, Summary.new("u", "White", "ralsina", "loss", "win", "blitz", true, 1_i64, ""),
        game, verdicts, TrendFixtures::PLAYER)

      stats.side.should eq(Side::Black)
      stats.moves.should eq(1)
      stats.worst.size.should eq(1)
      stats.worst.first?.try(&.ply).should eq(1)
    end

    it "notes a game with no clocks at all" do
      game = Game.load("1. d4 d5 2. c4 e6 3. Nc3 Nf6 4. Bg5 Be7 5. e3 O-O 6. Nf3 h6 7. Bh4 b6 8. Bd3 Bb7 *")
      stats = Trends::Stats.of(0, TrendFixtures.summary("ralsina", "Ben", "*"),
        game, TrendFixtures.verdicts(game), TrendFixtures::PLAYER)

      stats.has_clocks.should be_false
    end
  end

  describe "Trends::ReportBuilder" do
    it "adds games up, leaves short ones out of the averages, and names the openings" do
      games = [] of Game
      stats = [] of Trends::GameStats
      {
        0 => {"ralsina", "Kika", "1-0", "300"},
        1 => {"Ad", "ralsina", "1-0", "300"},
        2 => {"ralsina", "Peau", "1/2-1/2", "300"},
      }.each do |index, (white, black, result, control)|
        game = TrendFixtures.game(white, black, result, control)
        games << game
        summary = TrendFixtures.summary(white, black, result)
        drops = index == 1 ? {6 => 500} : {} of Int32 => Int32
        stats << Trends::Stats.of(index, summary, game, TrendFixtures.verdicts(game, drops), TrendFixtures::PLAYER)
      end
      short = Game.load("[White \"ralsina\"]\n[Black \"Neo\"]\n[Result \"0-1\"]\n\n1. e4 e5 2. f4 *")
      games << short
      stats << Trends::Stats.of(3, TrendFixtures.summary("ralsina", "Neo", "0-1"), short,
        TrendFixtures.verdicts(short, {3 => 500}), TrendFixtures::PLAYER)

      report = Trends::ReportBuilder.of(TrendFixtures::PLAYER, stats, games).should_not be_nil

      report.games.should eq(4)
      report.counted.should eq(3)
      report.wins.should eq(1)
      report.draws.should eq(1)
      # The short game was lost: it counts in the score, not in the averages.
      report.losses.should eq(2)
      report.openings.map(&.label).should contain("White: Ruy Lopez")
      report.openings.map(&.label).should contain("Black vs e4: Ruy Lopez")
      report.openings.find(&.label.starts_with?("Black")).try(&.games).should eq(1)
      report.worst.first?.try(&.game).should eq(1)
      # The opening's moves: the three judged games, and the short one's.
      report.phases[Trends::Phase::Opening].moves.should eq(26)
      report.phases[Trends::Phase::Opening].accuracy.should_not be_nil
      # The short game's blunder is still a blunder the player made: it
      # counts everywhere but the accuracy averages, which leave it out.
      report.labels.fetch(Label::Blunder, 0).should eq(2)
      report.phases[Trends::Phase::Opening].blunders.should eq(2)
      report.counted.should eq(3)
    end

    it "says nothing about time pressure when the clocks are mostly missing" do
      game = Game.load("1. d4 d5 2. c4 e6 3. Nc3 Nf6 4. Bg5 Be7 5. e3 O-O 6. Nf3 h6 7. Bh4 b6 8. Bd3 Bb7 *")
      stats = Trends::Stats.of(0, TrendFixtures.summary("ralsina", "Ben", "*"),
        game, TrendFixtures.verdicts(game), TrendFixtures::PLAYER)

      report = Trends::ReportBuilder.of(TrendFixtures::PLAYER, [stats], [game]).should_not be_nil
      report.pressure.should be_nil
    end
  end

  describe "Trends::Digest" do
    it "boils the report down under the cap, with the facts in it" do
      game = TrendFixtures.game("Kika", "ralsina", "0-1", clock_at: {6 => "0:00:12"})
      stats = Trends::Stats.of(0, TrendFixtures.summary("Kika", "ralsina", "0-1"),
        game, TrendFixtures.verdicts(game, {6 => 700}), TrendFixtures::PLAYER)
      report = Trends::ReportBuilder.of(TrendFixtures::PLAYER, [stats], [game]).should_not be_nil

      digest = Trends::Digest.of(report, "stockfish", 10)
      digest.bytesize.should be <= Trends::DIGEST_MAX
      # Accuracies are on a scale of a hundred already; rates are fractions.
      accuracy = report.accuracy.should_not be_nil
      digest.should contain("#{"%.1f" % accuracy}%")
      digest.should contain("1 errors in 1 moves (100.0%) vs 0 errors in 7 calm moves (0.0%)")
      digest.should contain("1 blunders")
      digest.should contain("Trends for @ralsina across 1 recent games")
      digest.should contain("Engine: stockfish depth 10.")
      digest.should contain("Time trouble: 1 errors in 1 moves")
      digest.should contain("Worst moments:")
    end
  end

  describe "Trends::Batch" do
    it "names the engine before starting it" do
      Trends::Identity.of("faile").try(&.name).should eq("faile")
      Trends::Identity.of("faile").try(&.fingerprint).should eq(FaileEngine::FINGERPRINT)
    end

    it "judges what the cache lacks with one engine, and nothing the second time" do
      python = Process.find_executable("python3") || Process.find_executable("python")
      pending! "needs python for the fake engine" unless python
      sandbox = File.join(Dir.tempdir, "chessclub-trends-#{Random::Secure.hex(4)}")
      Dir.mkdir_p(sandbox)
      ENV["XDG_CACHE_HOME"] = sandbox
      ENV["CHESSCLUB_STOCKFISH"] = "#{python} #{File.join(__DIR__, "fake_engine.py")}"

      begin
        batch = Trends::Batch.new(TrendFixtures.batch_summaries, "ralsina", "auto", 10)
        batch.running?.should be_true
        TrendFixtures.drive(batch)
        batch.done?.should be_true
        batch.analyzed.should eq(2)
        batch.from_cache.should eq(0)
        batch.report.should_not be_nil
        batch.report.try(&.games).should eq(2)
        batch.verdicts_at(0).try(&.size).should eq(8)

        again = Trends::Batch.new(TrendFixtures.batch_summaries, "ralsina", "auto", 10)
        again.done?.should be_true
        again.from_cache.should eq(2)
        again.analyzed.should eq(0)
        again.report.try(&.games).should eq(2)
      ensure
        ENV["XDG_CACHE_HOME"] = nil
        ENV["CHESSCLUB_STOCKFISH"] = nil
        system("rm -rf #{sandbox.inspect}")
      end
    end
  end
end

module Chessclub
  describe "Batch / preheat mid-run engine death (#31)" do
    it "finishes the batch with a note and exits 1 from preheat instead of raising" do
      script = File.join(Dir.tempdir, "dying_engine_#{Process.pid}_#{rand(99999)}.py")
      File.write(script, <<-PY)
        import sys, os
        for raw in sys.stdin:
            w = raw.split()
            if not w:
                continue
            if w[0] == "uci":
                print("uciok", flush=True)
            elif w[0] == "isready":
                print("readyok", flush=True)
            elif w[0] == "go":
                # Dies mid-search, after one partial info line and no bestmove.
                print("info depth 3 multipv 1 score cp 2", end="", flush=True)
                os._exit(1)
        PY
      python = Process.find_executable("python3") || "python3"
      old = ENV["CHESSCLUB_STOCKFISH"]?
      ENV["CHESSCLUB_STOCKFISH"] = "#{python} #{script}"

      summaries = [
        Summary.new("https://example.test/1", "ralsina", "A", "win", "loss", "blitz", true, 1_769_000_000_i64, "1. e4 e5 1-0"),
        Summary.new("https://example.test/2", "ralsina", "B", "win", "loss", "blitz", true, 1_769_000_000_i64, "1. d4 d5 1-0"),
      ]
      output = IO::Memory.new
      code = Preheat.run(summaries, "ralsina", "stockfish", 8, output)
      code.should eq(1)
      output.to_s.should contain("could not judge the games")
    ensure
      ENV["CHESSCLUB_STOCKFISH"] = old
      File.delete?(script) if script
    end
  end
end

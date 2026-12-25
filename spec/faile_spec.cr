require "spec"
require "../src/faile"

module Chessclub
  MATE_FEN = "r1bqkbnr/pppp1ppp/2n5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4"

  describe FaileEngine do
    it "is chosen on request, whatever stockfish situation is" do
      FaileEngine.new.name.should eq("faile")
      EngineBase.build("faile").name.should eq("faile")

      # An explicit stockfish that is not there is an error, and auto
      # falls back quietly.
      ENV["CHESSCLUB_STOCKFISH"] = "/nowhere/stockfish"
      begin
        expect_raises(Engine::Error) { EngineBase.build("stockfish") }
        EngineBase.build("auto").name.should eq("faile")
      ensure
        ENV.delete("CHESSCLUB_STOCKFISH")
      end
    end

    it "scores the start position level, whichever side moves" do
      engine = FaileEngine.new
      engine.setup(Position::START)
      engine.eval_position.should eq(0)

      black = FaileEngine.new
      black.setup("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - 0 1")
      black.eval_position.should eq(0)
    end

    it "reads material: a pawn is about a pawn, a queen about nine" do
      pawn_up = FaileEngine.new
      pawn_up.setup("rnbqkbnr/pppp1ppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")
      pawn_up.eval_position.should be_close(103, 6)

      queen_up = FaileEngine.new
      queen_up.setup("rnb1kbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")
      queen_up.eval_position.should be > 850
    end

    it "keeps the mirror and the hash true through a real game" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5")
      engine = FaileEngine.new
      engine.setup(Position::START)

      initial = engine.state_debug
      hashes = [engine.hash_debug]
      game.to_start
      game.size.times do
        game.forward
        move = game.last_move || raise "the game move was legal"
        engine.make_tracked(move)
        # The mirror agrees with libchess on every square.
        64.times do |index|
          square = Square.new(index % 8, index // 8)
          code = engine.square_debug(index)
          piece = game.position.piece_on(square)
          expected = piece ? engine.code_debug(piece) : FaileEngine::EMPTY
          code.should eq(expected)
        end
        # The incremental hash agrees with a fresh computation.
        engine.hash_debug.should eq(engine.recomputed_hash_debug)
        hashes << engine.hash_debug
      end

      # And everything rewinds to the start.
      game.size.times { engine.unmake }
      engine.state_debug.should eq(initial)
      engine.hash_debug.should eq(hashes.first)
    end

    it "sees a repetition when the position comes round again" do
      engine = FaileEngine.new
      engine.setup(Position::START)
      position = Position.new(Position::START)
      %w[g1f3 g8f6 f3g1 f6g8].each do |uci|
        move = position.from_uci(uci) || raise "#{uci} was legal"
        position.play(move)
        engine.make_tracked(move)
      end
      engine.draw_by_repetition?.should be_true
    end

    it "finds the scholar's mate, mates and all" do
      engine = FaileEngine.new
      evaluation = engine.think(MATE_FEN, 6) || raise "the position has moves"

      best = evaluation.lines.first? || raise "the mate has a line"
      best.move.should eq("h5f7")
      best.score.mate_in.should eq(1)

      # MultiPV: three lines, the best first, no line above the best.
      evaluation.lines.size.should eq(3)
      white_view = evaluation.lines.map(&.score.expected)
      (1...white_view.size).each do |index|
        white_view[index].should be <= white_view[index - 1]
      end
    end

    it "replies with a legal pv that plays through" do
      game = Game.load("1. d4 Nf6 2. c4 e6 3. Nf3 b6 4. g3 Bb7")
      engine = FaileEngine.new
      evaluation = engine.think(game.position.fen, 6) || raise "the position has moves"

      line = evaluation.lines.first
      position = Position.new(game.position.fen)
      line.pv.each do |uci|
        move = position.from_uci(uci) || raise "#{uci} was legal in the line"
        position.play(move)
      end
    end

    it "rates a finished game like a UCI engine would" do
      game = Game.load("1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0")
      engine = FaileEngine.new
      (0...game.size).each do |ply|
        game.goto(ply)
        evaluation = engine.think(game.position.fen, 4) || raise "the position has moves"
        evaluation.lines.size.should be >= 1
        evaluation.score.centipawns.should be <= 10_000
      end
      # The mated final position: the bare verdict, no lines.
      game.to_end
      evaluation = engine.think(game.position.fen, 4) || raise "checked"
      evaluation.lines.should be_empty
      evaluation.score.mate_in.should eq(0)
    end

    it "answers on its own execution context, through evaluate and poll" do
      engine = FaileEngine.new
      engine.evaluate(MATE_FEN, 4)
      evaluation : Evaluation? = nil
      200.times do
        sleep 25.milliseconds
        evaluation = engine.poll
        break if evaluation
      end
      evaluation = evaluation || raise "the search answered"
      evaluation.lines.first.move.should eq("h5f7")
    end
  end
end

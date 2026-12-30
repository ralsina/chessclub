require "spec"
require "../src/chessclub"

module Chessclub
  class Window
    def test_open_branch_state(branch : Game?, at : Int32) : Nil
      @branch = branch
      @branch_at = at
    end

    def test_branch_open? : Bool
      !@branch.nil?
    end

    def test_to_the_game(where : Symbol) : Nil
      to_the_game(where)
    end

    def test_step_back : Nil
      step_back
    end

    def test_step_forward : Nil
      step_forward
    end

    def test_moves_height_for(moves_h : Int32) : Int32
      moves_height_for(moves_h)
    end

    def test_click_moment_chip(ply : Int32) : Nil
      open_moment(ply)
    end

    def test_branch_open_raw? : Bool
      !@branch.nil?
    end

    def test_set_verdicts(verdicts : Hash(Int32, Verdict)) : Nil
      @verdicts = verdicts
    end

    def test_open_branch(game : Game, branch : Game, at : Int32, eval : Evaluation?, eval_key : String?) : Nil
      @game = game
      @branch = branch
      @branch_at = at
      @branch_eval = eval
      @branch_eval_key = eval_key
      @board_state_cache = nil
    end

    def test_active_score : Score?
      active_score(board_state)
    end

    def test_captured_material : {Array(Kind), Array(Kind), Int32}
      update_captured
      {@captured_w.kinds, @captured_b.kinds, @material_lead}
    end
  end

  module BoardStateSpecHelpers
    def self.play_uci(game : Game, *ucis : String) : Nil
      ucis.each do |uci|
        move = game.position.from_uci(uci) || raise "illegal uci #{uci}"
        game.play(move).should_not be_nil
      end
    end
  end

  describe BoardState do
    it "summarizes the main line cursor from one replay" do
      game = Game.load("1. e4 d5 2. exd5 Qxd5 *")
      game.goto(3)
      state = BoardState.of(game)
      state.in_branch?.should be_false
      state.ply.should eq(3)
      state.line_size.should eq(4)
      state.game_ply.should eq(3)
      state.branch_start_ply.should be_nil
      state.last_mover.should eq(Side::White)
      state.side_to_move.should eq(Side::Black)
      state.move_number.should eq(2)
      state.last_move_san.should eq("exd5")
      state.line_moves.should eq(["e4", "d5", "exd5"])
      state.branch_moves.should be_empty
      state.captured_by_white.should eq([Kind::Pawn])
      state.captured_by_black.should be_empty
      state.material_lead.should eq(1)
      state.position_key.should eq(BoardState.position_key(game.position.fen))

      game.to_end
      end_state = BoardState.of(game)
      end_state.material_lead.should eq(0)
      end_state.last_mover.should eq(Side::Black)
    end

    it "summarizes the what-if branch line instead of the game's continuation" do
      game = Game.load("1. e4 d5 2. exd5 Qxd5 *")
      game.goto(2)
      branch = Game.new(start_fen: game.position.fen)
      BoardStateSpecHelpers.play_uci(branch, "g1f3", "d5e4")

      state = BoardState.of(game, branch, 2)
      state.in_branch?.should be_true
      state.branch_start_ply.should eq(2)
      state.game_ply.should eq(2)
      state.ply.should eq(2)
      state.line_size.should eq(2)
      state.last_mover.should eq(Side::Black)
      state.side_to_move.should eq(Side::White)
      state.move_number.should eq(2)
      state.last_move_san.should eq("dxe4")
      state.line_moves.should eq(["e4", "d5", "Nf3", "dxe4"])
      state.branch_moves.should eq(["Nf3", "dxe4"])
      state.captured_by_white.should be_empty
      state.captured_by_black.should eq([Kind::Pawn])
      state.material_lead.should eq(-1)
      state.position_key.should eq(BoardState.position_key(branch.position.fen))

      # Stepping back along the branch updates cursor and material together.
      branch.back
      back = BoardState.of(game, branch, 2)
      back.ply.should eq(1)
      back.last_move_san.should eq("Nf3")
      back.last_mover.should eq(Side::White)
      back.material_lead.should eq(0)
      back.captured_by_black.should be_empty
      back.branch_moves.should eq(["Nf3"])
      back.line_moves.should eq(["e4", "d5", "Nf3"])
    end

    it "attributes moves and move numbers from a Black-to-move FEN" do
      pgn = %([FEN "4k3/8/8/3p4/4P3/8/8/4K3 b - - 0 7"]\n[SetUp "1"]\n\n1... dxe4 *)
      game = Game.load(pgn)
      game.to_end
      state = BoardState.of(game)
      state.move_number.should eq(7)
      state.last_mover.should eq(Side::Black)
      state.side_to_move.should eq(Side::White)
      state.last_move_san.should eq("dxe4")
      state.captured_by_black.should eq([Kind::Pawn])
      state.material_lead.should eq(-1)
    end

    it "reports full move numbers for the badge rather than half-move plies" do
      # 67 full moves = 134 half-moves; a 67-move draw ends on move 67, not 134.
      ucis = [] of String
      67.times do
        ucis << "g1f3" << "g8f6" << "f3g1" << "f6g8"
      end
      ucis = ucis.first(134)
      game = Game.new
      ucis.each { |uci| BoardStateSpecHelpers.play_uci(game, uci) }
      game.to_end

      end_state = BoardState.of(game)
      end_state.line_size.should eq(134)
      end_state.move_number.should eq(67)
      end_state.move_total.should eq(67)

      game.goto(0)
      start_state = BoardState.of(game)
      start_state.move_number.should eq(1)
      start_state.move_total.should eq(67)

      # Halfway through White's 40th move (ply 79): still on move 40.
      game.goto(79)
      BoardState.of(game).move_number.should eq(40)

      # Branch forked at ply 4 (White to move on move 3): numbering follows
      # the branch's own FEN fullmove counter, never game-start 1.
      game.goto(4)
      branch = Game.new(start_fen: game.position.fen)
      BoardStateSpecHelpers.play_uci(branch, "g1f3", "g8f6")
      b_state = BoardState.of(game, branch, 4)
      b_state.move_number.should eq(3)
      b_state.move_total.should eq(3)
      branch.back
      BoardState.of(game, branch, 4).move_number.should eq(3)
      empty_branch = Game.new(start_fen: game.position.fen)
      BoardState.of(game, empty_branch, 4).move_number.should eq(3)
    end

    it "keys positions by placement, side to move, castling and ep, not move counters" do
      a = "8/8/8/8/8/8/4K3/4k3 w - - 0 1"
      b = "8/8/8/8/8/8/4K3/4k3 w - - 37 42"
      BoardState.position_key(a).should eq(BoardState.position_key(b))
      BoardState.position_key(a).should_not eq(BoardState.position_key(a.sub(" w ", " b ")))
    end
  end

  describe "Window BoardState integration" do
    it "keeps the eval bar, score badge and captured material off stale positions on a what-if" do
      game = Game.load("1. e4 d5 2. exd5 Qxd5 *")
      game.goto(2)
      verdicts = (0..game.size).to_h do |ply|
        {ply, Verdict.new(ply, Score.new(100 + ply), nil, nil, [] of Line)}
      end

      window = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 0, nil, engine: "faile")
      begin
        window.test_set_verdicts(verdicts)
        window.test_active_score.should eq(Score.new(102))

        branch = Game.new(start_fen: game.position.fen)
        BoardStateSpecHelpers.play_uci(branch, "e4d5")

        # At the fork origin (branch ply 0, game cursor still at the fork)
        # the game's verdict belongs to this exact FEN, so it shows.
        origin = Game.new(start_fen: game.position.fen)
        window.test_open_branch(game, origin, 2, nil, nil)
        window.test_active_score.should eq(Score.new(102))
        window.test_captured_material.should eq({[] of Kind, [] of Kind, 0})

        # One move into the branch, nothing from the main game leaks in —
        # and neither does a stale eval from another position (wrong key).
        stale = Evaluation.new(Score.new(-777), [Line.new("d8d5", [] of String, Score.new(-777), 8)])
        window.test_open_branch(game, branch, 2, stale, "some-other-position-key")
        window.test_active_score.should be_nil
        window.test_captured_material.should eq({[Kind::Pawn], [] of Kind, 1})

        # A matching what-if evaluation drives the score.
        fresh = Evaluation.new(Score.new(250), [] of Line)
        branch_key = BoardState.position_key(branch.position.fen)
        window.test_open_branch(game, branch, 2, fresh, branch_key)
        window.test_active_score.should eq(Score.new(250))

        # Playing another move on the branch makes that eval stale again.
        BoardStateSpecHelpers.play_uci(branch, "d8d5")
        window.test_open_branch(game, branch, 2, fresh, branch_key)
        window.test_active_score.should be_nil
        window.test_captured_material.should eq({[Kind::Pawn], [Kind::Pawn], 0})
      ensure
        window.close
      end
    end
  end

  class PracticeScreen
    def test_board_state : BoardState
      board_state
    end

    def test_load_game(game : Game) : Nil
      @game = game
    end
  end

  class PuzzlesScreen
    def test_board_state : BoardState
      board_state
    end

    def test_set_puzzle_game(game : Game) : Nil
      @puzzle_game = game
    end
  end

  describe "what-if navigation visibility and controls" do
    it "skip to start/end acts on the branch while open and leaves the game alone" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 *")
      game.goto(6)
      branch = Game.new(start_fen: game.position.fen)
      BoardStateSpecHelpers.play_uci(branch, "c4b5", "a7a6", "b5a4")

      window = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 0, nil, engine: "faile")
      begin
        window.test_open_branch_state(branch, 6)
        window.test_to_the_game(:end)
        branch.ply.should eq(3)
        window.test_branch_open?.should be_true
        game.ply.should eq(6)

        window.test_to_the_game(:start)
        branch.ply.should eq(0)
        window.test_branch_open?.should be_true

        window.test_step_forward
        branch.ply.should eq(1)
        window.test_step_back
        branch.ply.should eq(0)
        # Stepping back from branch start returns to the game cursor.
        window.test_step_back
        window.test_branch_open?.should be_false
        game.ply.should eq(6)

        window.test_to_the_game(:end)
        game.ply.should eq(6)
        window.test_to_the_game(:start)
        game.ply.should eq(0)
      ensure
        window.close
      end
    end

    it "budgets moves scroll height to leave room for the what-if strip" do
      window = Window.new(Game.load("1. e4 e5 *"), PieceSet.open(PieceSet::BUNDLED), 0, nil, engine: "faile")
      begin
        normal_h = window.test_moves_height_for(300)
        window.test_open_branch_state(Game.load("1. e4 e5 *"), 2)
        branch_h = window.test_moves_height_for(300)
        branch_h.should be < normal_h
        window.test_moves_height_for(140).should be >= 110
      ensure
        window.close
      end
    end
  end

  # Branch stub whose second move is the same Move struct as its first,
  # which becomes illegal once played (simulating a broken replay base).
  class RepeatingBranchGame < Game
    @first_move : Move

    def initialize(start_fen : String, @stub_size : Int32)
      super(start_fen: start_fen)
      @first_move = Position.new(start_fen).from_uci("e2e4") || raise "e2e4 legal"
    end

    def size : Int32
      @stub_size
    end

    def ply : Int32
      @stub_size
    end

    def move_at(ply : Int32) : Move?
      ply >= 1 ? @first_move : nil
    end
  end

  describe "BoardState branch consistency (#45)" do
    it "replays the main prefix up to branch_at even when the game cursor moved back" do
      game = Game.load("1. e4 d5 2. exd5 Qxd5 *")
      game.goto(1)
      branch = Game.new(start_fen: game.position.fen)
      BoardStateSpecHelpers.play_uci(branch, "d7d5", "e4d5")

      # Game cursor jumps back to ply 0 while the branch forked at ply 1 stays open.
      game.goto(0)
      state = BoardState.of(game, branch, 1)
      state.fen.should eq(branch.position.fen)
      state.position_key.should eq(BoardState.position_key(branch.position.fen))
      state.line_moves.should eq(["e4", "d5", "exd5"])
      state.branch_moves.should eq(["d5", "exd5"])
      state.branch_start_ply.should eq(1)
      state.game_ply.should eq(1)
      state.last_move_san.should eq("exd5")
      state.captured_by_white.should eq([Kind::Pawn])
      state.material_lead.should eq(1)
    end

    it "never records SAN or captures for a move that fails to play" do
      game = Game.load("1. d4 *")
      branch = RepeatingBranchGame.new(game.start_fen, 2)

      state = BoardState.of(game, branch, 0)
      # Branch e4 played once; repeated e2e4 fails and stops recording.
      state.branch_moves.should eq(["e4"])
      state.line_moves.should eq(["e4"])
      state.ply.should eq(1)
      state.last_move_san.should eq("e4")
      state.captured_by_white.should be_empty
      state.captured_by_black.should be_empty
      state.material_lead.should eq(0)
    end

    it "clicking a Key Moments chip closes an open what-if before jumping" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 *")
      game.to_end
      branch = Game.new(start_fen: game.position.fen)
      window = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 0, nil, engine: "faile")
      begin
        window.test_open_branch_state(branch, 6)
        window.test_branch_open_raw?.should be_true
        window.test_click_moment_chip(2)
        window.test_branch_open_raw?.should be_false
        game.ply.should eq(2)
      ensure
        window.close
      end
    end
  end

  describe "BoardState on practice and puzzle screens" do
    it "PracticeScreen shares a cursor-accurate BoardState and full-move status numbers without frame resets" do
      game = Game.load("1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 *")
      game.goto(5)
      sut = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 0, "faile", "ralsina")
      sut.test_load_game(game)
      begin
        at_five = sut.test_board_state
        at_five.ply.should eq(5)
        at_five.position.fen.should eq(game.position.fen)
        at_five.move_number.should eq(3)
        at_five.move_total.should eq(3)
        at_five.last_move_san.should eq("Bc4")

        # Moving the cursor without resetting a per-frame cache still updates.
        game.goto(2)
        at_two = sut.test_board_state
        at_two.ply.should eq(2)
        at_two.position.fen.should eq(game.position.fen)
        at_two.move_number.should eq(1)
        at_two.move_total.should eq(3)
        at_two.last_move_san.should eq("e5")

        # Undo truncates the game and the snapshot follows immediately.
        game.to_end
        sut.test_load_game(game)
        sut.undo
        after_undo = sut.test_board_state
        after_undo.ply.should eq(game.ply)
        after_undo.line_size.should eq(4)
        after_undo.move_total.should eq(2)
      ensure
        sut.close
      end
    end

    it "PuzzlesScreen board state follows puzzle replacement and cursor" do
      sut = PuzzlesScreen.new([] of Summary, PieceSet.open(PieceSet::BUNDLED), 10, "faile", "ralsina", nil)
      first = Game.load("1. e4 e5 2. Nf3 Nc6 *")
      first.goto(3)
      sut.test_set_puzzle_game(first)
      st = sut.test_board_state
      st.ply.should eq(3)
      st.position.fen.should eq(first.position.fen)
      st.last_move_san.should eq("Nf3")

      second = Game.load("1. d4 d5 2. c4 e6 *")
      second.goto(2)
      sut.test_set_puzzle_game(second)
      st2 = sut.test_board_state
      st2.ply.should eq(2)
      st2.position.fen.should eq(second.position.fen)
      st2.last_move_san.should eq("d5")
    end
  end
end

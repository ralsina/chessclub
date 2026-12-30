require "spec"
require "../src/chessclub"

module Chessclub
  class PuzzlesScreen
    def test_puzzle_index : Int32
      @index
    end

    def test_hint_stage : Int32
      @hint_stage
    end

    def test_note : String?
      @last_note
    end

    def test_reveal_puzzle : Nil
      reveal
    end

    def test_can_skip : Bool
      can_skip_puzzle?
    end

    def test_skip : Nil
      skip_puzzle
    end
  end

  module PuzzleUiFixtures
    def self.puzzle(name : String, pgn : String = "1. e4 e5 2. Nf3 Nc6 1-0") : Puzzles::Puzzle
      game = Game.load(pgn)
      game.goto(2)
      fen = game.position.fen
      best = game.position.move(Square.parse("g1"), Square.parse("f3")) || raise "g1f3 legal"
      Puzzles::Puzzle.new(game, 2, fen, name, best, "Nf3", Label::Mistake, 1.5,
        {} of Int32 => Verdict, {} of Int32 => Judgement, "opponent", "2026-12-30", Side::White)
    end

    def self.screen : PuzzlesScreen
      sut = PuzzlesScreen.new([] of Summary, PieceSet.open(PieceSet::BUNDLED), 10, "faile", "ralsina", nil)
      sut.test_seed_two_puzzles([puzzle("Nf3"), puzzle("Nc3", "1. d4 d5 2. Nc3 Nf6 1-0")])
      sut
    end
  end

  class PuzzlesScreen
    def test_seed_two_puzzles(list : Array(Puzzles::Puzzle)) : Nil
      @puzzles = list
      refresh_solved
      @puzzle_game = fresh_game
    end
  end

  describe "Puzzles right-panel organization and Skip" do
    around_each do |example|
      sandbox = File.join(Dir.tempdir, "chessclub-puzzles-ui-#{Random::Secure.hex(4)}")
      Dir.mkdir_p(sandbox)
      previous = ENV["XDG_CACHE_HOME"]?
      ENV["XDG_CACHE_HOME"] = sandbox
      begin
        example.run
      ensure
        if previous
          ENV["XDG_CACHE_HOME"] = previous
        else
          ENV["XDG_CACHE_HOME"] = nil
        end
        system("rm -rf #{sandbox.inspect}")
      end
    end
    it "Skip advances to the next puzzle and clears reveal state instead of revealing" do
      sut = PuzzleUiFixtures.screen
      sut.test_puzzle_index.should eq(0)
      sut.test_can_skip.should be_true

      sut.test_reveal_puzzle
      sut.test_hint_stage.should eq(2)
      sut.test_note.should_not be_nil

      sut.test_skip
      sut.test_puzzle_index.should eq(1)
      sut.test_hint_stage.should eq(0)
      sut.test_note.should be_nil
      sut.test_can_skip.should be_false

      # At the last puzzle Skip does not move past the end.
      sut.test_skip
      sut.test_puzzle_index.should eq(1)
    end

    it "provides translations in every language for Skip, progress and CTA explanations" do
      keys = [
        "Skip", "solved %{k} of %{m}", "Solve the position",
        "Hints highlight the piece, then the square. Show solution reveals the answer, or skip to the next puzzle.",
        "Go deeper",
        "Practise this position against an opponent at your level. Convert the advantage or fight back, with coach notes as you play.",
        "Open the full game review to see what happened next and how the whole game was graded.",
      ]
      %w[es pt fr de].each do |code|
        dict = Lang::DICTIONARIES[code]
        keys.each do |key|
          dict.has_key?(key).should be_true, "#{code} missing #{key.inspect}"
        end
      end
      Lang.t("solved %{k} of %{m}", k: 0, m: 10).should eq("solved 0 of 10")
    ensure
      Lang.code = "en"
    end
  end

  describe PuzzlesLayout do
    it "keeps board and side cards inside viewport in wide mode including edge width" do
      [{1440, 840}, {1040, 780}, {920, 780}].each do |width, height|
        layout = PuzzlesLayout.of(width, height)
        layout.narrow?.should be_false
        layout.card_w.should be >= 280
        layout.board.should be >= 240
        # Board card pad (24) + outer padding/gap (<= 52) + card_w must fit.
        (layout.board + 24 + 52 + layout.card_w).should be <= width
      end
    end

    it "stacks board above full-width cards in narrow mode with bounded board and card width" do
      [{880, 960}, {640, 800}, {400, 800}].each do |width, height|
        layout = PuzzlesLayout.of(width, height)
        layout.narrow?.should be_true
        # Board card padding (24) plus outer scroll padding (<= 32) fits inside width.
        (layout.board + 24 + 32).should be <= width
        layout.board.should be <= ((height * 0.6).to_i)
        (layout.card_w + 24 + 32).should be <= width
        layout.side_height.should be >= 200
      end
    end
  end
end

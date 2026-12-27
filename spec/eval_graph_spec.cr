require "spec"
require "../src/chessclub"

module Chessclub
  # Judgements as the review files them: the ply and what it cost.
  module GraphFixtures
    def self.judgement(ply : Int32, loss : Float64) : Judgement
      move = Game.new.position.move(Square.parse("e2"), Square.parse("e4")) || raise "no e4"
      Judgement.new(ply, move, Score.new(0), Score.new(0), loss, nil, nil, Label::Best)
    end
  end

  describe EvalGraph do
    it "marks the worst moves, in move order" do
      judgements = {
         4 => GraphFixtures.judgement(4, 0.05),
         7 => GraphFixtures.judgement(7, 0.40),
         9 => GraphFixtures.judgement(9, 0.90),
        12 => GraphFixtures.judgement(12, 0.15),
        20 => GraphFixtures.judgement(20, 0.30),
      } of Int32 => Judgement
      EvalGraph.turning_points(judgements).should eq([7, 9, 12, 20])
      EvalGraph.turning_points(judgements, limit: 2).should eq([7, 9])
      # Nothing worth a mark is nothing marked.
      EvalGraph.turning_points({1 => GraphFixtures.judgement(1, 0.01)} of Int32 => Judgement)
        .should be_empty
    end

    it "places a score on the picture and reads a click back" do
      # Level is the middle; the scale fills the picture; past it clips.
      EvalGraph.height_for(0.0, 96, 2.0).should eq(0.0)
      EvalGraph.height_for(2.0, 96, 2.0).should be > 40
      EvalGraph.height_for(50.0, 96, 2.0).should eq(EvalGraph.height_for(2.0, 96, 2.0))
      EvalGraph.height_for(-50.0, 96, 2.0).should eq(-EvalGraph.height_for(50.0, 96, 2.0))

      # Six moves across 304 points: the click under a bar names its ply.
      1.upto(6) do |ply|
        EvalGraph.ply_at(EvalGraph.x_for(ply, 6, 304), 6, 304).should eq(ply)
      end
      EvalGraph.ply_at(0, 6, 304).should be_nil
      EvalGraph.ply_at(400, 6, 304).should be_nil
      EvalGraph.ply_at(150, 0, 304).should be_nil
    end

    it "fills its picture from the verdicts, in place" do
      verdicts = {} of Int32 => Verdict
      verdicts[1] = Verdict.new(1, Score.new(50), nil, nil, [] of Line)
      verdicts[2] = Verdict.new(2, Score.new(-300), nil, nil, [] of Line)
      graph = EvalGraph.new
      graph.show(verdicts, [2])
      graph.count.should eq(2)
      graph.scores[1].should eq(0.5)
      graph.scores[2].should eq(-3.0)
      # The scale is the game's own range: this one swings three pawns.
      graph.scale.should eq(3.0)
    end

    it "does not let one mate flatten the whole picture" do
      verdicts = {} of Int32 => Verdict
      20.times { |ply| verdicts[ply + 1] = Verdict.new(ply + 1, Score.new(30), nil, nil, [] of Line) }
      # And a mate at the end, worth twenty pawns.
      verdicts[21] = Verdict.new(21, Score.mate(1), nil, nil, [] of Line)
      graph = EvalGraph.new
      graph.show(verdicts, [] of Int32)
      # The scale follows the quiet play, not the mate.
      graph.scale.should be < 1.0
    end
  end
end

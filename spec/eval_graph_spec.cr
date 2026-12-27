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
      # The picture is twenty pawns tall: an even position fills half of
      # it, a pawn down a little under half, a pawn up a little over.
      EvalGraph.fill_for(0.0).should eq(0.5)
      EvalGraph.fill_for(-1.0).should be_close(0.45, 0.001)
      EvalGraph.fill_for(1.0).should be_close(0.55, 0.001)
      # Past the ends it stops: ten pawns up is the top, ten down the
      # bottom.
      EvalGraph.fill_for(50.0).should eq(1.0)
      EvalGraph.fill_for(-50.0).should eq(0.0)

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
      # The bars are the valuations themselves, from the bottom.
      graph.scores[1].should eq(0.5)
    end
  end
end

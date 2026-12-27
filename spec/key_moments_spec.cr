require "spec"
require "../src/chessclub"

module Chessclub
  module MomentFixtures
    # A judgement as the review files it: the ply, the grade and what
    # it cost.
    def self.judgement(ply : Int32, label : Label, loss : Float64) : Judgement
      move = Game.new.position.move(Square.parse("e2"), Square.parse("e4")) || raise "no e4"
      Judgement.new(ply, move, Score.new(0), Score.new(0), loss, nil, nil, label)
    end
  end

  describe KeyMoments do
    it "keeps the moves that decided the game, in move order" do
      judgements = {
         4 => MomentFixtures.judgement(4, Label::Blunder, 3.0),
         9 => MomentFixtures.judgement(9, Label::Best, 0.0),
        12 => MomentFixtures.judgement(12, Label::Mistake, 0.8),
        20 => MomentFixtures.judgement(20, Label::Great, -1.0),
        24 => MomentFixtures.judgement(24, Label::Good, 0.05),
      } of Int32 => Judgement
      moves = Array(String).new(24, "Nf3")
      moves[3] = "e5"
      moves[11] = "d6"
      moves[19] = "Be7"

      moments = KeyMoments.of(judgements, moves)
      # The blunder, the mistake and the great move; the best and the
      # good one are not moments.
      moments.map(&.ply).should eq([4, 12, 20])
      moments.first.mark.should eq("??")
      moments.last.mark.should eq("!")
      moments.last.tone.should eq(LibCui::Tone::Success)
      moments.first.tone.should eq(LibCui::Tone::Danger)
      moments.map(&.san).should eq(["e5", "d6", "Be7"])
    end

    it "keeps only the worst few, and leaves quiet games alone" do
      judgements = {} of Int32 => Judgement
      (1..8).each { |ply| judgements[ply] = MomentFixtures.judgement(ply, Label::Mistake, 0.5 + ply / 10.0) }
      moments = KeyMoments.of(judgements, Array(String).new(8, "Nf3"))
      moments.size.should eq(5)
      # The worst five are kept — here the last five plies — and the
      # strip shows them in move order.
      moments.map(&.ply).should eq([4, 5, 6, 7, 8])

      quiet = {3 => MomentFixtures.judgement(3, Label::Good, 0.05)} of Int32 => Judgement
      KeyMoments.of(quiet, ["e4", "e5", "Nf3"]).should be_empty
    end
  end
end

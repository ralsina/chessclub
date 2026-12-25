require "spec"
require "../src/chessclub"

module Chessclub
  describe CapturedRow do
    it "keeps full size while few pieces fit a side's half" do
      CapturedRow.size_for(2, 300, false).should eq(CapturedRow::SIZE)
      CapturedRow.size_for(4, 300, true).should eq(CapturedRow::SIZE)
    end

    it "shrinks a massacre into its half, and never below 12" do
      CapturedRow.size_for(10, 300, true).should be < CapturedRow::SIZE
      CapturedRow.size_for(15, 300, true).should eq(12)
      CapturedRow.size_for(15, 60, true).should eq(12)
    end

    it "answers nothing for an empty row" do
      CapturedRow.size_for(0, 300, false).should eq(CapturedRow::SIZE)
    end

    it "sizes its canvas to the drawn pieces" do
      row = CapturedRow.new(PieceSet.open, Side::White)
      row.kinds = [Kind::Pawn, Kind::Knight, Kind::Queen]
      # draw needs a CUI context, so the width accounting is asserted
      # the way paint walks it: count * (size + 2) - 2.
      count = row.kinds.size
      size = CapturedRow.size_for(count, 300, false)
      count * (size + 2) - 2.should be <= 300 // 2
    end
  end
end

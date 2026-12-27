require "spec"
require "../src/chessclub"

module Chessclub
  # A short game's moves, as the review hands them over.
  module MoveLinkFixtures
    MOVES = ["e4", "e5", "Nf3", "Nc6", "d4", "exd4", "Qxd4", "Nc6", "Bc4", "Nf6", "O-O", "Be7"]
  end

  describe MoveLinks do
    it "finds the moves a line names, with the ply they are at" do
      line = "Your 3. d4 was met by 3...exd4, and the knight went to Nc6."
      found = MoveLinks.of(line, MoveLinkFixtures::MOVES, 1)
      links = found.select(&.ply)
      # The punctuation that hugs a move rides on the link.
      links.map(&.text).should eq(["3. d4", "3...exd4,", "Nc6."])
      # The numbers decide: 3. d4 is ply 5, 3...exd4 ply 6.
      links[0].ply.should eq(5)
      links[1].ply.should eq(6)
      # And the bare name is the occurrence nearest the move on the
      # board: ply 1 is the start, so the first Nc6.
      links[2].ply.should eq(4)
    end

    it "leaves what the game never played as plain words" do
      line = "The rook belongs on d5, not on e8, after the trade on h6."
      MoveLinks.of(line, MoveLinkFixtures::MOVES, 1).select(&.ply).should be_empty
    end

    it "keeps the words, the number and the punctuation around a move" do
      line = "You missed (Qxd4) and the reply 3...Nc6; it was your 3. Bc4?? that hurt."
      found = MoveLinks.of(line, MoveLinkFixtures::MOVES, 1)
      found.map(&.text).should contain("(Qxd4)")
      found.map(&.text).should contain("3...Nc6;")
      found.map(&.text).should contain("3. Bc4??")
      # Every word of the line is still there.
      found.map(&.text).join(" ").should contain("You missed")
      found.map(&.text).join(" ").should contain("that hurt.")
    end

    it "falls back to the nearest occurrence when the number is wrong" do
      # The coach wrote 5. d4, but d4 was played on move 3: the number
      # does not match the game, and the move it names is still found.
      found = MoveLinks.of("5. d4", MoveLinkFixtures::MOVES, 1)
      found.select(&.ply).map(&.ply).should eq([5])
    end

    it "prefers the occurrence nearest the move on the board" do
      # Nc6 is played at ply 4 and ply 8.
      MoveLinks.of("Nc6", MoveLinkFixtures::MOVES, 8).first.ply.should eq(8)
      MoveLinks.of("Nc6", MoveLinkFixtures::MOVES, 3).first.ply.should eq(4)
    end
  end
end

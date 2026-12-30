require "spec"
require "../src/chessclub"

module Chessclub
  module SummaryGroundFixtures
    PGN = %([White "ChessDXB0611"]\n[Black "ralsina"]\n\n1. e4 e5 2. Nc3 Nc6 3. Nf3 Nf6 4. Bb5 Bc5 5. Na4 Qe7 6. Bxc6 bxc6 7. b3 Nxe4 1-0)

    def self.game : Game
      Game.load(PGN)
    end

    def self.judgements : Hash(Int32, Judgement)
      game = self.game
      result = {} of Int32 => Judgement
      game.moves.each_with_index do |_, idx|
        ply = idx + 1
        move = game.move_at(ply) || raise "move #{ply}"
        label = case ply
                when  7 then Label::Good
                when  8 then Label::Good
                when  9 then Label::Inaccuracy
                when 11 then Label::Inaccuracy
                when 13 then Label::Blunder
                else         Label::Best
                end
        loss = label.in?(Label::Blunder, Label::Mistake) ? 3.2 : (label == Label::Inaccuracy ? 0.4 : 0.05)
        best = label == Label::Good ? nil : game.move_at(ply)
        result[ply] = Judgement.new(ply, move, Score.new(10), Score.new(20), loss, best, "O-O", label)
      end
      result
    end
  end

  describe "CoachContext.summary grounding" do
    it "lists only real blunders on the Blunders line and marks inaccuracies as not blunders" do
      summary = CoachContext.summary(SummaryGroundFixtures.game, SummaryGroundFixtures.judgements, "ralsina")

      blunders_line = summary.lines.find(&.starts_with?("Blunders:")) || raise "no Blunders line"
      blunders_line.should contain("b3")
      blunders_line.should_not contain("Bb5")
      blunders_line.should_not contain("Bc5")
      blunders_line.should_not contain("Na4")

      mistakes_line = summary.lines.find(&.starts_with?("Mistakes:")) || raise "no Mistakes line"
      mistakes_line.should contain("none")

      summary.should contain("Inaccuracies (not blunders):")
      inacc_line = summary.lines.find(&.starts_with?("Inaccuracies (not blunders):")) || raise "no Inaccuracies line"
      inacc_line.should contain("Na4")
      inacc_line.should_not contain("Bb5")

      summary.should contain("A move is a blunder ONLY if it appears on the Blunders line above")
      summary.should contain("The moments that decided the game")
    end

    it "uses the same key moments as the review strip when judgements are given" do
      moments = KeyMoments.of(SummaryGroundFixtures.judgements, SummaryGroundFixtures.game.moves)
      moments.should_not be_empty
      summary = CoachContext.summary(SummaryGroundFixtures.game, SummaryGroundFixtures.judgements, "ralsina")
      moments.each do |moment|
        summary.should contain("#{moment.san}")
      end
    end
  end

  describe "CoachContext.clean_summary" do
    it "strips conversational preface paragraphs and keeps real first paragraphs" do
      CoachContext.clean_summary("I'd be happy to help with that.\n\nThe game was a close one.\nSecond line.")
        .should eq("The game was a close one.\nSecond line.")
      CoachContext.clean_summary("Here's a summary of the game:\n\nYou played well with Black in the opening.")
        .should eq("You played well with Black in the opening.")
      real = "You played well with Black in the opening.\n\nBb5 was a sound bishop development."
      CoachContext.clean_summary(real).should eq(real)
      short = "Just one paragraph, no blank line."
      CoachContext.clean_summary(short).should eq(short)
      single_para = "I'd be happy to help."
      CoachContext.clean_summary(single_para).should eq(single_para)
    end
  end
end

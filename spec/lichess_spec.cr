require "spec"
require "../src/lichess"

module Chessclub
  # Shaped like a real export, trimmed to two games, with a draw so
  # the outcome mapping shows both ways.
  EXPORT = <<-PGN
    [Event "Rated Blitz game"]
    [Site "https://lichess.org/abc123"]
    [White "ralsina"]
    [Black "patzer"]
    [Result "1-0"]
    [UTCDate "2026.12.24"]
    [UTCTime "10:00:00"]
    [WhiteElo "1500"]
    [BlackElo "1490"]
    [WhiteRatingDiff "+8"]
    [BlackRatingDiff "-8"]
    [TimeControl "120+2"]
    [Termination "Normal"]

    1. e4 {[%clk 0:03:00]} e5 {[%clk 0:03:00]} 2. Qh5 {[%clk 0:02:58]} Nc6
    {[%clk 0:02:57]} 3. Bc4 {[%clk 0:02:56]} Nf6 {[%clk 0:02:55]} 4. Qxf7#
    {[%clk 0:02:54]} 1-0

    [Event "Rated Classical game"]
    [Site "https://lichess.org/def456"]
    [White "grandmaster"]
    [Black "ralsina"]
    [Result "1/2-1/2"]
    [UTCDate "2026.12.24"]
    [UTCTime "11:30:15"]
    [TimeControl "1800+20"]
    [Rated "true"]
    [Termination "Time forfeit"]

    1. d4 {[%clk 0:30:00]} d5 {[%clk 0:30:00]} 2. c4 {[%clk 0:29:58]} 1/2-1/2

    [Event "Rated Bullet game"]
    [Site "https://lichess.org/ghi789"]
    [White "ralsina"]
    [Black "hasty"]
    [Result "*"]
    [UTCDate "2026.12.24"]
    [UTCTime "12:00:00"]
    [TimeControl "60+0"]

    1. e4 {[%clk 0:01:00]}
    PGN

  describe Lichess do
    it "splits a multi-game export into single games" do
      games = Lichess.games(EXPORT)
      games.size.should eq(3)
      games.first.should contain("[Event \"Rated Blitz game\"]")
      games.first.should contain("Qxf7#")
      games[1].should contain("[Event \"Rated Classical game\"]")
      games.last.should contain("[Event \"Rated Bullet game\"]")
    end

    it "summarizes each finished game" do
      games = Lichess.summaries(EXPORT, "ralsina")
      games.size.should eq(2)

      games.first.time_class.should eq("blitz")
      games.first.rated.should be_true
      games.first.end_time.should eq(Time.utc(2026, 12, 24, 10, 0, 0).to_unix)
      games.first.pgn.should contain("1. e4")

      games.last.time_class.should eq("classical")
      games.last.end_time.should eq(Time.utc(2026, 12, 24, 11, 30, 15).to_unix)
    end

    it "says who the player faced, on which side, and how it went" do
      games = Lichess.summaries(EXPORT, "ralsina")

      games.first.side_of("ralsina").should eq(:white)
      games.first.opponent_of("ralsina").should eq("patzer")
      games.first.outcome_of("ralsina").should eq(:win)

      games.last.side_of("ralsina").should eq(:black)
      games.last.opponent_of("ralsina").should eq("grandmaster")
      games.last.outcome_of("ralsina").should eq(:draw)
    end

    it "leaves unfinished games out" do
      Lichess.summaries(EXPORT, "ralsina").map(&.url)
        .should_not contain("https://lichess.org/ghi789")
    end

    it "classes the controls the chess.com way" do
      games = Lichess.summaries(EXPORT, "ralsina")
      games.map(&.time_class).should eq(["blitz", "classical"])
    end
  end
end

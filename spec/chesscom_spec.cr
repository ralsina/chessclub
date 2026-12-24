require "spec"
require "../src/chesscom"

module Chessclub
  # Shaped like a real monthly archive answer, trimmed to two games.
  MONTH_JSON = <<-'JSON'
    {"games": [
      {"url": "https://www.chess.com/game/live/101",
       "pgn": "[Event \"Let's Play\"]\n[White \"erik\"]\n[Black \"someone\"]\n[Result \"1-0\"]\n\n1. e4 e5 2. Nf3 1-0",
       "time_class": "blitz", "rules": "chess", "rated": true,
       "end_time": 1766000100,
       "white": {"username": "erik", "rating": 800, "result": "win"},
       "black": {"username": "someone", "rating": 790, "result": "checkmated"}},
      {"url": "https://www.chess.com/game/live/102",
       "pgn": "[Event \"Let's Play\"]\n[White \"other\"]\n[Black \"erik\"]\n[Result \"0-1\"]\n\n1. d4 d5 0-1",
       "time_class": "rapid", "rules": "chess", "rated": false,
       "end_time": 1766000200,
       "white": {"username": "other", "rating": 810, "result": "win"},
       "black": {"username": "erik", "rating": 800, "result": "resigned"}},
      {"url": "https://www.chess.com/game/daily/103",
       "pgn": "[Event \"Daily\"]\n[White \"erik\"]\n[Black \"third\"]\n[Result \"1/2-1/2\"]\n\n1. Nf3 1/2-1/2",
       "rated": true,
       "white": {"username": "erik", "rating": 800, "result": "agreed"},
       "black": {"username": "third", "rating": 800, "result": "agreed"}}
    ]}
    JSON

  describe Chesscom do
    it "reads a month's games out of an archive answer" do
      games = Chesscom.month_games(MONTH_JSON)
      games.size.should eq(3)

      games.first.time_class.should eq("blitz")
      games.first.rated.should be_true
      games.first.end_time.should eq(1_766_000_100)
      games.first.pgn.should contain("1. e4 e5")

      # A daily game has no time class, and the app should not mind.
      games.last.time_class.should eq("?")
    end

    it "says who the player faced, on which side, and how it went" do
      games = Chesscom.month_games(MONTH_JSON)

      games.first.side_of("Erik").should eq(:white)
      games.first.opponent_of("Erik").should eq("someone")
      games.first.outcome_of("erik").should eq(:win)

      games[1].side_of("erik").should eq(:black)
      games[1].opponent_of("erik").should eq("other")
      games[1].outcome_of("erik").should eq(:loss)

      games.last.outcome_of("erik").should eq(:draw)
      games.first.played_at.should eq(Time.unix(1_766_000_100).to_s("%Y-%m-%d %H:%M"))
    end

    it "picks the newest games, newest first" do
      games = Chesscom.month_games(MONTH_JSON)

      picked = Chesscom.select_latest(games, 2)
      picked.size.should eq(2)
      picked.map(&.end_time).should eq([1_766_000_200, 1_766_000_100])
    end

    it "refuses to pick from an empty month" do
      expect_raises(Chesscom::Error, "no games yet") do
        Chesscom.select_latest([] of Chesscom::Summary, 40)
      end
    end

    it "zero-pads the month in an archive address" do
      Chesscom.month_url("erik", 2026, 3).should eq("https://api.chess.com/pub/player/erik/games/2026/03")
    end
  end
end

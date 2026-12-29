require "spec"
require "../src/chessclub"

module Chessclub
  describe "time-class labels (#41)" do
    it "classifies 10-minute controls as rapid and 300+2 as blitz from TimeClass.of" do
      TimeClass.of(600, 0).should eq("rapid")
      TimeClass.of(300, 2).should eq("blitz")
      TimeClass.of(180, 0).should eq("blitz")
      TimeClass.of(60, 0).should eq("bullet")
      TimeClass.of(1800, 0).should eq("classical")
    end

    it "labels 600, 600+0 and 300+2 consistently on Game" do
      Game.load(%([TimeControl "600"]\n\n1. e4 *)).time_control_label.should eq("10+0 rapid")
      Game.load(%([TimeControl "600+0"]\n\n1. e4 *)).time_control_label.should eq("10+0 rapid")
      Game.load(%([TimeControl "300+2"]\n\n1. e4 *)).time_control_label.should eq("5+2 blitz")
      Game.load(%([TimeControl "300+0"]\n\n1. e4 *)).time_control_label(known_class: "rapid").should eq("5+0 rapid")
    end

    it "Lichess accepts bare integer controls for Summary#time_class" do
      {"600" => "rapid", "600+0" => "rapid", "300+2" => "blitz"}.each do |control, expected|
        pgn = %([Event "x"]\n[Site "https://lichess.org/abc"]\n[White "ralsina"]\n[Black "opp"]\n[Result "1-0"]\n[TimeControl "#{control}"]\n\n1. e4 e5 1-0)
        summary = Lichess.summary(pgn, "ralsina") || raise "summary for #{control}"
        summary.time_class.should eq(expected)
      end
    end

    it "chess.com Summary#time_class and review label agree on 10+0" do
      json = %({"games": [{"url": "https://www.chess.com/game/live/1", "pgn": "[TimeControl \\"600\\"]\\n\\n1. e4 e5 *", "time_class": "rapid", "rules": "chess", "rated": true, "end_time": 1766000100, "white": {"username": "erik", "result": "win"}, "black": {"username": "opp", "result": "resigned"}}]})
      summary = Chesscom.month_games(json).first
      summary.time_class.should eq("rapid")
      Game.load(summary.pgn).time_control_label(known_class: summary.time_class).should eq("10+0 rapid")
      Game.load(summary.pgn).time_control_label.should eq("10+0 rapid")
    end
  end
end

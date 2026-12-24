require "spec"
require "http/server"
require "../src/openings"

module Chessclub
  EXPLORER_GAME = "1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0"

  describe Openings do
    it "writes a game's moves as UCI, in order" do
      game = Game.load(EXPLORER_GAME)

      Openings.uci_moves(game).should eq(
        ["e2e4", "e7e5", "d1h5", "b8c6", "f1c4", "g8f6", "h5f7"])
    end

    it "asks the explorer for the first moves and reads its classification" do
      asked = Channel(String).new(4)
      server = HTTP::Server.new do |context|
        context.request.body.try(&.gets_to_end)
        asked.send(context.request.resource)
        context.response.content_type = "application/json"
        context.response.print({"opening" => {"eco" => "C60", "name" => "Ruy Lopez"}}.to_json)
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      game = Game.load(EXPLORER_GAME)
      label = Openings.from_explorer(game, "http://127.0.0.1:#{address.port}/masters")
      label.should eq("C60 · Ruy Lopez")

      request = asked.receive
      request.should contain("/masters?")
      request.should contain("play=e2e4%2Ce7e5%2Cd1h5%2Cb8c6%2Cf1c4%2Cg8f6%2Ch5f7")

      server.close
    end

    it "says nothing when the position is out of book" do
      server = HTTP::Server.new do |context|
        context.request.body.try(&.gets_to_end)
        context.response.content_type = "application/json"
        context.response.print({"opening" => nil, "moves" => [] of String}.to_json)
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      game = Game.load(EXPLORER_GAME)
      Openings.from_explorer(game, "http://127.0.0.1:#{address.port}/masters").should be_nil

      server.close
    end

    it "prefers the headers, and skips the request when they name the opening" do
      game = Game.load(%([ECO "C33"]\n[Opening "King's Gambit"]\n\n1. e4 e5 2. f4 1-0))
      game.opening_label.should eq("C33 · King's Gambit")
      Openings.label(game, "http://127.0.0.1:1/masters").should eq("C33 · King's Gambit")
    end
  end

  describe Openings::Lookup do
    it "fetches in the background and hands the label over once" do
      server = HTTP::Server.new do |context|
        context.request.body.try(&.gets_to_end)
        context.response.content_type = "application/json"
        context.response.print({"opening" => {"eco" => "C33", "name" => "King's Gambit"}}.to_json)
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      lookup = Openings::Lookup.new("http://127.0.0.1:#{address.port}/masters")
      lookup.start(Game.load("[White \"a\"]\n\n1. e4 e5 2. f4 exf4 1-0"))

      label = nil
      200.times do
        label = lookup.poll
        break if label

        sleep 5.milliseconds
      end
      label.should eq("C33 · King's Gambit")
      # Handed over once; later polls say nothing.
      lookup.poll.should be_nil

      server.close
    end

    it "never asks when the headers name the opening" do
      asked = false
      server = HTTP::Server.new do |context|
        context.request.body.try(&.gets_to_end)
        asked = true
        context.response.content_type = "application/json"
        context.response.print("{}")
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      lookup = Openings::Lookup.new("http://127.0.0.1:#{address.port}/masters")
      lookup.start(Game.load(%([ECO "B01"]\n[Opening "Scandinavian Defense"]\n\n1. e4 d5 1-0)))
      sleep 100.milliseconds
      lookup.poll.should be_nil
      asked.should be_false

      server.close
    end
  end
end

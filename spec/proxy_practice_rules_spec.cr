require "spec"
require "http/client"
require "http/server"
require "json"
require "../src/proxy"
require "../src/chessclub"

module Chessclub
  class PracticeScreen
    def test_qa_context_for_proxy : String
      coach_qa_context
    end
  end

  module ProxyPracticeHelpers
    def self.fake_upstream
      asked = Channel(String).new(16)
      server = HTTP::Server.new do |context|
        asked.send(context.request.body.try(&.gets_to_end) || "")
        context.response.content_type = "application/json"
        context.response.print({"choices" => [{"message" => {"role" => "assistant", "content" => "castle more"}}]}.to_json)
      end
      address = server.bind_tcp(0)
      spawn { server.listen }
      {server, "http://127.0.0.1:#{address.port}/v1", asked}
    end

    def self.start_proxy(config : Proxy::Config)
      server = Proxy.server(config)
      address = server.bind_tcp(0)
      spawn { server.listen }
      {server, "http://127.0.0.1:#{address.port}"}
    end

    def self.send_chat(base : String, system : String, question : String) : HTTP::Client::Response
      body = {"model" => "client-model", "messages" => [
        {"role" => "system", "content" => system},
        {"role" => "user", "content" => question},
      ]}.to_json
      HTTP::Client.post("#{base}/v1/chat/completions", body: body)
    end
  end

  describe "Proxy rules for play-through notes and coach Q&A" do
    it "matches prompt markers on the client prompts and omits review house rules for them" do
      Coach::NOTE_SYSTEM.should contain(Proxy::NOTE_MARKER)
      PracticeScreen::SCENARIO_QA_SYSTEM.should contain(Proxy::SCENARIO_QA_MARKER)

      upstream, upstream_url, asked = ProxyPracticeHelpers.fake_upstream
      config = Proxy::Config.new("server-key", upstream: upstream_url, max_tokens: 400)
      proxy, base = ProxyPracticeHelpers.start_proxy(config)

      begin
        game = Game.load("1. e4 e5 2. Nf3 Nc6")
        game.goto(3)
        before_fen = game.position.fen
        move = game.position.from_uci("b8c6") || raise "Nc6 illegal"
        game.play(move)
        input = PlayThrough::MoveNoteInput.new(game.position.fen, before_fen, "2...", "Nc6", Side::Black)
        note_system = "#{Coach::NOTE_SYSTEM}\n\n#{PlayThrough.note_context(input, {} of String => Evaluation, nil)}"

        # Q&A context from a scenario Practice screen.
        scenario = PlayThrough::Scenario.new(before_fen, Side::Black, 1400,
          PlayThrough::Goal::Outplay, 0.2, "Nc6", "mistake", true, "Ana", "Me")
        practice = PracticeScreen.new(PieceSet.open(PieceSet::BUNDLED), 10, "faile", "Me", nil, scenario: scenario)
        qa_system = "#{PracticeScreen::SCENARIO_QA_SYSTEM}\n\n#{practice.test_qa_context_for_proxy}"

        note_resp = ProxyPracticeHelpers.send_chat(base, note_system, PlayThrough::MOVE_NOTE_QUESTION)
        note_resp.status_code.should eq(200)
        qa_resp = ProxyPracticeHelpers.send_chat(base, qa_system, "Why was Nc6 risky here?")
        qa_resp.status_code.should eq(200)

        forwarded_note = JSON.parse(asked.receive)
        forwarded_qa = JSON.parse(asked.receive)
        [forwarded_note, forwarded_qa].each do |payload|
          sys = payload["messages"].as_a.first["content"].as_s
          sys.should_not contain("moments and grades listed")
          payload["max_tokens"].as_i.should eq(400)
        end
        practice.close
      ensure
        proxy.close
        upstream.close
      end
    end

    it "keeps ordinary review prompts on the standard house rules" do
      upstream, upstream_url, asked = ProxyPracticeHelpers.fake_upstream
      proxy, base = ProxyPracticeHelpers.start_proxy(Proxy::Config.new("server-key", upstream: upstream_url))

      begin
        response = ProxyPracticeHelpers.send_chat(base,
          "Chess review coach. Position FEN: r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3 e4 e5 Nf3 Nc6",
          "Why is e5 better than Nf6?")
        response.status_code.should eq(200)
        forwarded = JSON.parse(asked.receive)
        sys = forwarded["messages"].as_a.first["content"].as_s
        sys.should contain("moments and grades listed")
      ensure
        proxy.close
        upstream.close
      end
    end
  end
end

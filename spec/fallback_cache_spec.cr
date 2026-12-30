require "spec"
require "../src/chessclub"
require "../src/proxy"
require "./proxy_spec"

module Chessclub
  class Window
    def test_cache_batch_with_coach(coach : Coach, key : String, summary : String, comments : Hash(Int32, String)) : Nil
      @coach = coach
      @cache_key = key
      @summary_text = summary
      take_into_cache(comments)
    end
  end

  describe "fallback model cache guard (#47)" do
    it "proxy reports the model that served the response in X-Served-Model" do
      upstream = HTTP::Server.new do |context|
        body = context.request.body.try(&.gets_to_end) || ""
        context.response.content_type = "application/json"
        if body.includes?(%("model":"primary-model")) || body.includes?(%("model": "primary-model"))
          context.response.status_code = 429
          context.response.print(%({"error": {"message": "overloaded"}}))
        else
          context.response.print({"model" => "fallback-model", "choices" => [{"message" => {"role" => "assistant", "content" => "ok"}}]}.to_json)
        end
      end
      up_address = upstream.bind_tcp(0)
      spawn { upstream.listen }

      config = Chessclub::Proxy::Config.new("server-key", upstream: "http://127.0.0.1:#{up_address.port}/v1",
        model: "primary-model", fallback_models: ["fallback-model"],
        fallback_grace: 100.milliseconds, retry_for: 3.seconds, retry_pause: 20.milliseconds)
      proxy_server, proxy_base = ProxyTestHelpers.start_proxy(config)
      begin
        payload = {"model" => "primary-model", "messages" => [
          {"role" => "user", "content" => "Chess review of opening 1. e4 e5 Nf3 Nc6"},
        ]}.to_json
        response = HTTP::Client.post("#{proxy_base}/v1/chat/completions", body: payload)
        response.status_code.should eq(200)
        response.headers["X-Served-Model"]?.should eq("fallback-model")
      ensure
        proxy_server.close
        upstream.close
      end
    end

    it "Coach flags fallback-served responses from header or body model" do
      served = Atomic.new("fallback-model")
      server = HTTP::Server.new do |context|
        context.request.body.try(&.gets_to_end)
        context.response.content_type = "application/json"
        context.response.headers["X-Served-Model"] = served.get
        context.response.print({"model" => served.get, "choices" => [{"message" => {"role" => "assistant", "content" => "fine"}}]}.to_json)
      end
      address = server.bind_tcp(0)
      spawn { server.listen }

      coach = Coach.new(Coach::Config.new("http://127.0.0.1:#{address.port}/v1", "primary-model", nil)) { "pos" }
      begin
        coach.ask("why?")
        2000.times do
          break if coach.poll
          sleep 2.milliseconds
        end
        coach.answered_by_fallback?.should be_true
      ensure
        server.close
      end
    end

    it "Window caches primary-served batches but never fallback-served batches" do
      game = Game.load("1. e4 e5 1-0")
      full_comments = {1 => "one", 2 => "two"}

      coach_with_served = ->(model_header : String) do
        server = HTTP::Server.new do |context|
          context.request.body.try(&.gets_to_end)
          context.response.content_type = "application/json"
          context.response.headers["X-Served-Model"] = model_header
          context.response.print({"model" => model_header, "choices" => [{"message" => {"role" => "assistant", "content" => "1| one\n2| two\n"}}]}.to_json)
        end
        address = server.bind_tcp(0)
        spawn { server.listen }
        coach = Coach.new(Coach::Config.new("http://127.0.0.1:#{address.port}/v1", "primary-model", nil)) { "ctx" }
        coach.request_comments("ctx", ["e4", "e5"], retry_wait: 2.milliseconds)
        2000.times do
          break if coach.poll_comments
          sleep 2.milliseconds
        end
        {coach, server}
      end

      window = Window.new(game, PieceSet.open(PieceSet::BUNDLED), 0, nil)
      begin
        fb_coach, fb_server = coach_with_served.call("fallback-model")
        fb_key = "fallback-cache-test-#{Random.new.hex(8)}"
        window.test_cache_batch_with_coach(fb_coach, fb_key, "summary", full_comments)
        AnalysisCache.load(fb_key).should be_nil
        fb_coach.answered_by_fallback?.should be_true
        fb_server.close

        ok_coach, ok_server = coach_with_served.call("primary-model")
        ok_key = "primary-cache-test-#{Random.new.hex(8)}"
        window.test_cache_batch_with_coach(ok_coach, ok_key, "summary", full_comments)
        ok_coach.answered_by_fallback?.should be_false
        cached = AnalysisCache.load(ok_key)
        cached.should_not be_nil
        File.delete?(File.join(AnalysisCache.dir, "#{ok_key}.json"))
        ok_server.close
      ensure
        window.close
      end
    end
  end
end

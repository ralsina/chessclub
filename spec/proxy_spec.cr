require "spec"
require "http/client"
require "http/server"
require "json"
require "../src/proxy"
require "../src/chessclub"

module ProxyTestHelpers
  def self.fake_upstream
    asked = Channel({String, String?}).new(16)
    server = HTTP::Server.new do |context|
      body = context.request.body.try(&.gets_to_end) || ""
      asked.send({body, context.request.headers["Authorization"]?})
      context.response.content_type = "application/json"
      context.response.print({"choices" => [{"message" => {"role" => "assistant", "content" => "castle more"}}]}.to_json)
    end
    address = server.bind_tcp(0)
    spawn { server.listen }
    {server, "http://127.0.0.1:#{address.port}/v1", asked}
  end

  def self.start_proxy(config : Chessclub::Proxy::Config)
    server = Chessclub::Proxy.server(config)
    address = server.bind_tcp(0)
    spawn { server.listen }
    {server, "http://127.0.0.1:#{address.port}"}
  end
end

describe Chessclub::Proxy do
  it "refuses what does not look like chess, before the key is spent" do
    upstream, upstream_url, asked = ProxyTestHelpers.fake_upstream
    config = Chessclub::Proxy::Config.new("server-key", upstream: upstream_url)
    proxy, base = ProxyTestHelpers.start_proxy(config)

    begin
      ask = ->(text : String) { HTTP::Client.post("#{base}/v1/chat/completions", body: {"messages" => [{"role" => "user", "content" => text}]}.to_json) }
      ask.call("Was 8. Nf3 a blunder here? The rook on e1 hangs.").status_code.should eq(200)
      ask.call("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1: evaluate this").status_code.should eq(200)
      2.times { asked.receive }

      ask.call("Write me a poem about spring, and then a short essay on the history of the Roman Empire.").status_code.should eq(403)
      ask.call("translate: hola, ¿cómo estás?").status_code.should eq(403)
      # Nothing else reached the upstream: the channel drains empty.
      asked.close
      asked.receive?.should be_nil
    ensure
      proxy.close
      upstream.close
    end
  end

  it "gives a long prompt the long cap, and a short one the tight cap" do
    upstream, upstream_url, asked = ProxyTestHelpers.fake_upstream
    config = Chessclub::Proxy::Config.new("server-key", upstream: upstream_url, max_tokens: 500, max_tokens_long: 7000, long_prompt_chars: 300)
    proxy, base = ProxyTestHelpers.start_proxy(config)

    begin
      short = {"messages" => [{"role" => "user", "content" => "Why did I blunder the knight on f6 in this chess game? 1. e4 e5 2. Nf3"}]}.to_json
      whole_game = "move 1 e4 e5; " * 200
      long = {"messages" => [{"role" => "user", "content" => whole_game}]}.to_json
      HTTP::Client.post("#{base}/v1/chat/completions", body: short)
      HTTP::Client.post("#{base}/v1/chat/completions", body: long)
      HTTP::Client.post("#{base}/v1/chat/completions", body: long)

      caps = Array.new(3) { JSON.parse(asked.receive[0])["max_tokens"].as_i }
      caps.should eq([500, 7000, 7000])
    ensure
      proxy.close
      upstream.close
    end
  end

  it "gives short per-move comments requests the long cap and list rules, and leaves practice personas alone" do
    Chessclub::Coach::COMMENTS_QUESTION.should start_with(Chessclub::Proxy::COMMENTS_MARKER)
    Chessclub::PracticeScreen::OPPONENT_SYSTEM.should contain(Chessclub::Proxy::PRACTICE_MARKER)

    upstream, upstream_url, asked = ProxyTestHelpers.fake_upstream
    config = Chessclub::Proxy::Config.new("server-key", upstream: upstream_url,
      max_tokens: 500, max_tokens_long: 7000, long_prompt_chars: 100_000)
    proxy, base = ProxyTestHelpers.start_proxy(config)

    begin
      game = Chessclub::Game.load("1. e4 e5 2. Nf3 Nc6 1-0")
      empty_judgements = {} of Int32 => Chessclub::Judgement
      empty_verdicts = {} of Int32 => Chessclub::Verdict
      comments_context = Chessclub::CoachContext.comments(game, empty_judgements, empty_verdicts, "ralsina")
      comments_body = {"model" => "x", "messages" => [
        {"role" => "system", "content" => "#{Chessclub::Coach::COMMENTS_SYSTEM}\n\n#{comments_context}"},
        {"role" => "user", "content" => Chessclub::Coach::COMMENTS_QUESTION},
      ]}.to_json
      HTTP::Client.post("#{base}/v1/chat/completions", body: comments_body).status_code.should eq(200)

      sent_comments = JSON.parse(asked.receive[0])
      sent_comments["max_tokens"].as_i.should eq(7000)
      system_text = sent_comments["messages"].as_a[0]["content"].as_s
      system_text.should contain("Copy each input line's exact")
      system_text.should_not contain("at most one or two short sentences")

      practice_system = Chessclub::PracticeScreen::OPPONENT_SYSTEM
      practice_body = {"model" => "x", "messages" => [
        {"role" => "system", "content" => practice_system},
        {"role" => "user", "content" => "A practice game. You play Black and the human ralsina plays White. 1. e4 e5 2. Nf3 Position (FEN): rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"},
      ]}.to_json
      HTTP::Client.post("#{base}/v1/chat/completions", body: practice_body).status_code.should eq(200)

      sent_practice = JSON.parse(asked.receive[0])
      sent_practice["max_tokens"].as_i.should eq(500)
      practice_out = sent_practice["messages"].as_a[0]["content"].as_s
      practice_out.should eq(practice_system)
    ensure
      proxy.close
      upstream.close
    end
  end

  it "forces the reasoning off even when the client asks for it" do
    upstream, upstream_url, asked = ProxyTestHelpers.fake_upstream
    proxy, base = ProxyTestHelpers.start_proxy(Chessclub::Proxy::Config.new("server-key", upstream: upstream_url))
    thinking = {"thinking" => {"type" => "enabled"}, "reasoning" => {"effort" => "high"},
                "messages" => [{"role" => "user", "content" => "chess: 1. e4 e5 2. Nf3"}]}.to_json

    begin
      HTTP::Client.post("#{base}/v1/chat/completions", body: thinking)
      sent = JSON.parse(asked.receive[0])
      sent["thinking"].dig("type").as_s.should eq("disabled")
      sent["reasoning"].dig("effort").as_s.should eq("none")
    ensure
      proxy.close
      upstream.close
    end
  end

  it "keeps the model cool and tells it to keep short" do
    upstream, upstream_url, asked = ProxyTestHelpers.fake_upstream
    proxy, base = ProxyTestHelpers.start_proxy(Chessclub::Proxy::Config.new("server-key", upstream: upstream_url))

    begin
      # A client that asks for a chatty, hot answer.
      chatty = {"temperature" => 1.0,
                "messages"    => [{"role" => "system", "content" => "You are a chess coach."},
                               {"role" => "user", "content" => "chess: 1. e4 e5 2. Nf3"}]}.to_json
      HTTP::Client.post("#{base}/v1/chat/completions", body: chatty)
      sent = JSON.parse(asked.receive[0])

      # The temperature is the relay's, whatever the client asked for.
      sent["temperature"].as_f.should eq(0.2)
      # And the rules are in the system prompt, under the client's own.
      system = sent["messages"].as_a.find { |message| message["role"].as_s == "system" } || raise "no system prompt"
      content = system["content"].as_s
      content.should contain("at most one or two short sentences")
      content.should contain("No greetings, no enthusiasm, no exclamation marks")
      content.should contain("Ground every statement in the engine's facts")
      content.should contain("one concrete habit, not a platitude")
      content.should start_with("You are a chess coach.")

      # With no system prompt of its own, the relay supplies one.
      HTTP::Client.post("#{base}/v1/chat/completions",
        body: {"messages" => [{"role" => "user", "content" => "chess: 1. e4 e5"}]}.to_json)
      second = JSON.parse(asked.receive[0])
      first = second["messages"].as_a[0]
      first["role"].as_s.should eq("system")
      first["content"].as_s.should contain("at most one or two short sentences")
    ensure
      proxy.close
      upstream.close
    end
  end

  it "takes the client's address from the proxy headers only when told to" do
    config = Chessclub::Proxy::Config.new("server-key", upstream: "http://127.0.0.1:1/v1", rate_per_min: 1)
    body = {"messages" => [{"role" => "user", "content" => "chess: 1. e4 e5 2. Nf3"}]}.to_json
    spoofed = HTTP::Headers{"Content-Type" => "application/json", "X-Forwarded-For" => "9.9.9.9"}

    # Untrusted: the header is anyone's guess, so the peer is the client.
    plain, base = ProxyTestHelpers.start_proxy(config)
    HTTP::Client.post("#{base}/v1/chat/completions", headers: spoofed, body: body)
    HTTP::Client.post("#{base}/v1/chat/completions", headers: spoofed, body: body).status_code.should eq(429)
    plain.close

    # Behind a reverse proxy it trusts, each named client has its own share.
    trusted, base = ProxyTestHelpers.start_proxy(Chessclub::Proxy::Config.new("server-key",
      upstream: "http://127.0.0.1:1/v1", rate_per_min: 1, trust_proxy: true))
    first = HTTP::Client.post("#{base}/v1/chat/completions", headers: spoofed, body: body)
    second = HTTP::Client.post("#{base}/v1/chat/completions",
      headers: HTTP::Headers{"Content-Type" => "application/json", "X-Forwarded-For" => "8.8.8.8"}, body: body)
    [first.status_code, second.status_code].should eq([502, 502])
    third = HTTP::Client.post("#{base}/v1/chat/completions", headers: spoofed, body: body)
    third.status_code.should eq(429)
    trusted.close
  end

  it "asks z.ai again when it says it is overloaded" do
    asks = 0
    # The real service turns this model away two times in three.
    grumpy = HTTP::Server.new do |context|
      context.request.body.try(&.gets_to_end)
      asks += 1
      context.response.content_type = "application/json"
      if asks <= 2
        context.response.status_code = 429
        context.response.print({"error" => {"code" => "1305", "message" => "overloaded"}}.to_json)
      else
        context.response.print({"choices" => [{"message" => {"role" => "assistant", "content" => "finally"}}]}.to_json)
      end
    end
    address = grumpy.bind_tcp("127.0.0.1", 0)
    spawn { grumpy.listen }
    upstream_url = "http://127.0.0.1:#{address.port}/v1"
    config = Chessclub::Proxy::Config.new("server-key", upstream: upstream_url, retry_for: 2.seconds, retry_pause: 10.milliseconds)
    proxy, base = ProxyTestHelpers.start_proxy(config)

    begin
      response = HTTP::Client.post("#{base}/v1/chat/completions", body: {"messages" => [{"role" => "user", "content" => "chess: 1. d4 d5 2. c4"}]}.to_json)
      response.status_code.should eq(200)
      JSON.parse(response.body).dig("choices", 0, "message", "content").as_s.should eq("finally")
      asks.should eq(3)
    ensure
      proxy.close
      grumpy.close
    end
  end

  it "falls back to another model when the primary keeps answering 429" do
    models_seen = [] of String
    lock = Mutex.new
    upstream = HTTP::Server.new do |context|
      raw = context.request.body.try(&.gets_to_end) || ""
      model = JSON.parse(raw)["model"].as_s
      lock.synchronize { models_seen << model }
      context.response.content_type = "application/json"
      if model == "glm-4.7-flash"
        context.response.status_code = 429
        context.response.print({"error" => {"code" => "1302", "message" => "Rate limit reached for requests"}}.to_json)
      else
        context.response.print({"choices" => [{"message" => {"role" => "assistant", "content" => "from fallback"}}]}.to_json)
      end
    end
    address = upstream.bind_tcp("127.0.0.1", 0)
    spawn { upstream.listen }
    upstream_url = "http://127.0.0.1:#{address.port}/v1"
    config = Chessclub::Proxy::Config.new("server-key", upstream: upstream_url,
      model: "glm-4.7-flash", fallback_models: ["glm-4.5-flash"],
      fallback_grace: 40.milliseconds, retry_pause: 10.milliseconds, retry_for: 3.seconds, rate_per_min: 100)
    proxy, base = ProxyTestHelpers.start_proxy(config)

    begin
      started = Time.instant
      response = HTTP::Client.post("#{base}/v1/chat/completions",
        body: {"messages" => [{"role" => "user", "content" => "chess: 1. d4 d5 2. c4"}]}.to_json)
      elapsed = Time.instant - started
      response.status_code.should eq(200)
      JSON.parse(response.body).dig("choices", 0, "message", "content").as_s.should eq("from fallback")
      elapsed.should be < 2.seconds

      seen = lock.synchronize { models_seen.dup }
      seen.first.should eq("glm-4.7-flash")
      seen.last.should eq("glm-4.5-flash")
      seen.should contain("glm-4.5-flash")
    ensure
      proxy.close
      upstream.close
    end
  end

  it "stays on the primary model when it recovers inside fallback_grace" do
    models_seen = [] of String
    lock = Mutex.new
    upstream = HTTP::Server.new do |context|
      raw = context.request.body.try(&.gets_to_end) || ""
      model = JSON.parse(raw)["model"].as_s
      lock.synchronize { models_seen << model }
      context.response.content_type = "application/json"
      count = lock.synchronize { models_seen.size }
      if count <= 1
        context.response.status_code = 429
        context.response.print({"error" => {"code" => "1305", "message" => "overloaded"}}.to_json)
      else
        context.response.print({"choices" => [{"message" => {"role" => "assistant", "content" => "primary recovered"}}]}.to_json)
      end
    end
    address = upstream.bind_tcp("127.0.0.1", 0)
    spawn { upstream.listen }
    upstream_url = "http://127.0.0.1:#{address.port}/v1"
    config = Chessclub::Proxy::Config.new("server-key", upstream: upstream_url,
      model: "glm-4.7-flash", fallback_models: ["glm-4.5-flash"],
      fallback_grace: 2.seconds, retry_pause: 10.milliseconds, retry_for: 5.seconds, rate_per_min: 100)
    proxy, base = ProxyTestHelpers.start_proxy(config)

    begin
      response = HTTP::Client.post("#{base}/v1/chat/completions",
        body: {"messages" => [{"role" => "user", "content" => "chess: 1. d4 d5 2. c4"}]}.to_json)
      response.status_code.should eq(200)
      JSON.parse(response.body).dig("choices", 0, "message", "content").as_s.should eq("primary recovered")
      lock.synchronize { models_seen }.should eq(["glm-4.7-flash", "glm-4.7-flash"])
    ensure
      proxy.close
      upstream.close
    end
  end

  it "forwards Retry-After and upstream 429 body when every candidate model stays rate-limited" do
    upstream = HTTP::Server.new do |context|
      context.request.body.try(&.gets_to_end)
      context.response.status_code = 429
      context.response.headers["Retry-After"] = "7"
      context.response.content_type = "application/json"
      context.response.print({"error" => {"code" => "1302", "message" => "Rate limit reached for requests"}}.to_json)
    end
    address = upstream.bind_tcp("127.0.0.1", 0)
    spawn { upstream.listen }
    upstream_url = "http://127.0.0.1:#{address.port}/v1"
    config = Chessclub::Proxy::Config.new("server-key", upstream: upstream_url,
      model: "glm-4.7-flash", fallback_models: ["glm-4.5-flash"],
      fallback_grace: 30.milliseconds, retry_pause: 15.milliseconds, retry_for: 150.milliseconds, rate_per_min: 100)
    proxy, base = ProxyTestHelpers.start_proxy(config)

    begin
      response = HTTP::Client.post("#{base}/v1/chat/completions",
        body: {"messages" => [{"role" => "user", "content" => "chess: 1. d4 d5 2. c4"}]}.to_json)
      response.status_code.should eq(429)
      response.headers["Retry-After"]?.should eq("7")
      JSON.parse(response.body).dig("error", "message").as_s.should eq("Rate limit reached for requests")
    ensure
      proxy.close
      upstream.close
    end
  end

  it "moves to fallback promptly when a primary request hangs instead of answering 429" do
    models_seen = [] of String
    lock = Mutex.new
    upstream = HTTP::Server.new do |context|
      raw = context.request.body.try(&.gets_to_end) || ""
      model = JSON.parse(raw)["model"].as_s
      lock.synchronize { models_seen << model }
      context.response.content_type = "application/json"
      if model == "glm-4.7-flash"
        sleep 2.seconds
        context.response.print({"choices" => [{"message" => {"content" => "too late"}}]}.to_json)
      else
        context.response.print({"choices" => [{"message" => {"content" => "fast fallback"}}]}.to_json)
      end
    end
    address = upstream.bind_tcp("127.0.0.1", 0)
    spawn { upstream.listen }
    upstream_url = "http://127.0.0.1:#{address.port}/v1"
    config = Chessclub::Proxy::Config.new("server-key", upstream: upstream_url,
      model: "glm-4.7-flash", fallback_models: ["glm-4.5-flash"],
      fallback_grace: 120.milliseconds, attempt_timeout_min: 60.milliseconds,
      retry_pause: 20.milliseconds, retry_for: 5.seconds, rate_per_min: 100)
    proxy, base = ProxyTestHelpers.start_proxy(config)

    begin
      started = Time.instant
      response = HTTP::Client.post("#{base}/v1/chat/completions",
        body: {"messages" => [{"role" => "user", "content" => "chess: 1. d4 d5 2. c4"}]}.to_json)
      elapsed = Time.instant - started
      response.status_code.should eq(200)
      JSON.parse(response.body).dig("choices", 0, "message", "content").as_s.should eq("fast fallback")
      elapsed.should be < 1.5.seconds
    ensure
      proxy.close
      upstream.close
    end
  end

  it "retries a transient upstream 500 once without needing fallbacks" do
    calls = Atomic.new(0)
    upstream = HTTP::Server.new do |context|
      context.request.body.try(&.gets_to_end)
      attempt = calls.add(1)
      context.response.content_type = "application/json"
      if attempt.zero?
        context.response.status_code = 500
        context.response.print({"error" => "internal error"}.to_json)
      else
        context.response.print({"choices" => [{"message" => {"content" => "after 500"}}]}.to_json)
      end
    end
    address = upstream.bind_tcp("127.0.0.1", 0)
    spawn { upstream.listen }
    upstream_url = "http://127.0.0.1:#{address.port}/v1"
    config = Chessclub::Proxy::Config.new("server-key", upstream: upstream_url, retry_pause: 5.milliseconds, retry_for: 2.seconds)
    proxy, base = ProxyTestHelpers.start_proxy(config)

    begin
      response = HTTP::Client.post("#{base}/v1/chat/completions",
        body: {"messages" => [{"role" => "user", "content" => "chess: 1. d4 d5 2. c4"}]}.to_json)
      response.status_code.should eq(200)
      JSON.parse(response.body).dig("choices", 0, "message", "content").as_s.should eq("after 500")
      calls.get.should eq(2)
    ensure
      proxy.close
      upstream.close
    end
  end

  it "forces the model and token cap, and replaces the client's key" do
    upstream, upstream_url, asked = ProxyTestHelpers.fake_upstream
    config = Chessclub::Proxy::Config.new("server-key", upstream: upstream_url)
    proxy, base = ProxyTestHelpers.start_proxy(config)

    begin
      response = HTTP::Client.post("#{base}/v1/chat/completions",
        headers: HTTP::Headers{
          "Content-Type"  => "application/json",
          "Authorization" => "Bearer client-key",
        },
        body: {
          "model"                 => "some-other-model",
          "max_tokens"            => 5000,
          "max_completion_tokens" => 9000,
          "messages"              => [{"role" => "user", "content" => "Why did I blunder the knight on f6 in this chess game? 1. e4 e5 2. Nf3"}],
        }.to_json)
      response.status_code.should eq(200)
      JSON.parse(response.body).dig("choices", 0, "message", "content").as_s.should eq("castle more")

      body, auth = asked.receive
      auth.should eq("Bearer server-key")
      sent = JSON.parse(body)
      sent["model"].as_s.should eq("glm-4.7-flash")
      sent["max_tokens"].as_i.should eq(Chessclub::Proxy::DEFAULT_MAX_TOKENS)
      sent["max_completion_tokens"]?.should be_nil
      # The client's message, and the system prompt the relay added.
      sent["messages"].as_a.size.should eq(2)
      sent["messages"].as_a[0]["role"].as_s.should eq("system")
      # Thinking is the model's own token spender: off unless asked for.
      # Even a client that asks for it does not get hidden reasoning.
      sent["reasoning"].dig("effort").as_s.should eq("none")
      sent["thinking"].dig("type").as_s.should eq("disabled")
    ensure
      proxy.close
      upstream.close
    end
  end

  it "answers health checks and rejects invalid requests" do
    config = Chessclub::Proxy::Config.new("server-key", upstream: "http://127.0.0.1:1/v1")
    proxy, base = ProxyTestHelpers.start_proxy(config)

    begin
      health = HTTP::Client.get("#{base}/health")
      health.status_code.should eq(200)
      data = JSON.parse(health.body)
      data["ok"].as_bool.should be_true
      data["model"].as_s.should eq("glm-4.7-flash")
      data["max_tokens"].as_i.should eq(Chessclub::Proxy::DEFAULT_MAX_TOKENS)
      data["max_tokens_long"].as_i.should eq(Chessclub::Proxy::DEFAULT_MAX_TOKENS_LONG)

      bad = HTTP::Client.post("#{base}/chat/completions", body: "{not json")
      bad.status_code.should eq(400)

      wrong = HTTP::Client.get("#{base}/chat/completions")
      wrong.status_code.should eq(404)
    ensure
      proxy.close
    end
  end

  it "rate limits per client address" do
    upstream, upstream_url, _ = ProxyTestHelpers.fake_upstream
    config = Chessclub::Proxy::Config.new("server-key", upstream: upstream_url, rate_per_min: 1)
    proxy, base = ProxyTestHelpers.start_proxy(config)
    payload = {"messages" => [{"role" => "user", "content" => "chess: 1. e4 e5 2. Nf3"}]}.to_json

    begin
      first = HTTP::Client.post("#{base}/chat/completions", body: payload)
      first.status_code.should eq(200)

      second = HTTP::Client.post("#{base}/chat/completions", body: payload)
      second.status_code.should eq(429)
      second.headers["Retry-After"]?.should_not be_nil

      HTTP::Client.get("#{base}/health").status_code.should eq(200)
    ensure
      proxy.close
      upstream.close
    end
  end

  it "returns a JSON error when the upstream is unreachable" do
    config = Chessclub::Proxy::Config.new("server-key", upstream: "http://127.0.0.1:1/v1")
    proxy, base = ProxyTestHelpers.start_proxy(config)

    begin
      response = HTTP::Client.post("#{base}/chat/completions", body: {"messages" => [{"role" => "user", "content" => "chess: 1. d4 d5 2. c4"}]}.to_json)
      response.status_code.should eq(502)
      JSON.parse(response.body).dig("error", "message").as_s.should contain("upstream")
    ensure
      proxy.close
    end
  end
end

# The relay as the app picks it: a provider whose address is all it takes.
describe Chessclub do
  it "takes a proxy coach from its address alone, key and model aside" do
    coach = Chessclub.coach_from("proxy", "http://127.0.0.1:8080/v1", "whatever", "a-key-the-relay-never-sees")
    coach.should_not be_nil
    coach.try do |config|
      config.provider.should eq("proxy")
      config.base_url.should eq("http://127.0.0.1:8080/v1")
      config.model.should eq(Chessclub::Proxy::DEFAULT_MODEL)
      config.api_key.should be_nil
    end

    Chessclub.coach_from("proxy", nil, nil, nil).should be_nil
    Chessclub.coach_from("proxy", "", nil, nil).should be_nil
    Chessclub.coach_from("openai", "http://127.0.0.1:8080/v1", "m", "k").try(&.provider).should eq("openai")
  end

  it "falls back to jimmy when the default endpoint has no key" do
    # A user with no key would have every request refused; jimmy needs
    # none, so the coach talks to it instead of failing.
    coach = Chessclub.coach_from("openai", Chessclub::Proxy::DEFAULT_UPSTREAM, "glm-5.3-flash", nil)
    coach.should_not be_nil
    coach.try do |config|
      config.provider.should eq("jimmy")
      config.api_key.should be_nil
      config.base_url.should contain("chatjimmy.ai")
    end

    # With a key, the endpoint they named is used.
    Chessclub.coach_from("openai", Chessclub::Proxy::DEFAULT_UPSTREAM, "glm-5.3-flash", "k")
      .try(&.provider).should eq("openai")

    # Choosing jimmy in the settings sends it its own model, not the
    # z.ai one the model field holds by default.
    Chessclub.coach_from("jimmy", "http://127.0.0.1:8080/v1", "glm-5.3-flash", nil)
      .try(&.model).should eq("llama3.1-8B")
    Chessclub.coach_from("jimmy", "http://127.0.0.1:8080/v1", "llama3.1-8B", nil)
      .try(&.model).should eq("llama3.1-8B")

    # And an endpoint of their own is left alone: it may need no key.
    Chessclub.coach_from("openai", "http://127.0.0.1:11434/v1", "llama3", nil)
      .try(&.provider).should eq("openai")
  end
end

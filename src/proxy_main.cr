require "docopt"
require "./proxy"
require "./version"

module Chessclub
  module Proxy
    USAGE = <<-DOCOPT
      chessclub-proxy: a small chat proxy for the shared chessclub coach.

      Usage:
        chessclub-proxy [--listen=<addr>] [--upstream=<url>] [--api-key=<key>] [--model=<model>] [--fallback-models=<models>] [--max-tokens=<n>] [--max-tokens-long=<n>] [--long-prompt-chars=<n>] [--rate=<n>] [--trust-proxy]
        chessclub-proxy -h | --help
        chessclub-proxy --version

      Options:
        -h --help             Show this screen.
        --version             Show version.
        --listen=<addr>       Address to bind [default: 127.0.0.1:8080].
        --upstream=<url>      Upstream chat API base URL [default: #{DEFAULT_UPSTREAM}].
        --api-key=<key>       Upstream API key (or CHESSCLUB_PROXY_API_KEY, ZAI_API_KEY,
                              or ~/.config/chessclub/proxy-api-key).
        --model=<model>       Model forced on every request [default: #{DEFAULT_MODEL}].
        --fallback-models=<models>  Comma-separated models to try (in order) when --model
                              keeps answering 429 past #{FALLBACK_GRACE.total_seconds.to_i}s (e.g. glm-4.5-flash).
        --max-tokens=<n>      Cap on a small answer: chat, the summary [default: #{DEFAULT_MAX_TOKENS}].
        --max-tokens-long=<n>  Cap on a long answer, for prompts past --long-prompt-chars
                              (the per-move comments) [default: #{DEFAULT_MAX_TOKENS_LONG}].
        --long-prompt-chars=<n>  Prompt size, in characters, from which the long cap applies
                              [default: #{DEFAULT_LONG_PROMPT_CHARS}].
        --rate=<n>            Requests per minute per IP [default: #{DEFAULT_RATE_PER_MIN}].
        --trust-proxy         Take the client's address from X-Forwarded-For / CF-Connecting-IP,
                              for a relay behind a reverse proxy it trusts.
      DOCOPT

    # Where the key lives when it is neither given nor in the
    # environment: a private file beside the app's config, never in the
    # repository.
    KEY_FILE = File.join(ENV["XDG_CONFIG_HOME"]? || File.join(ENV["HOME"], ".config"), "chessclub", "proxy-api-key")

    # The key file's contents, when there is one.
    private def self.key_file : String?
      return unless File.file?(KEY_FILE)

      File.read(KEY_FILE).strip
    end

    def self.run(argv : Array(String) = ARGV) : Nil
      options = Docopt.docopt(USAGE, argv, version: "chessclub-proxy #{Chessclub::VERSION}")
      api_key = options.string?("--api-key") || ENV["CHESSCLUB_PROXY_API_KEY"]? || ENV["ZAI_API_KEY"]? || key_file
      if api_key.nil? || api_key.empty?
        abort "chessclub-proxy: set --api-key, CHESSCLUB_PROXY_API_KEY, ZAI_API_KEY, or put the key in #{KEY_FILE}"
      end

      max_tokens = (options.string("--max-tokens").to_i? || DEFAULT_MAX_TOKENS).clamp(1, 8192)
      max_tokens_long = (options.string("--max-tokens-long").to_i? || DEFAULT_MAX_TOKENS_LONG).clamp(1, 8192)
      long_prompt_chars = (options.string("--long-prompt-chars").to_i? || DEFAULT_LONG_PROMPT_CHARS).clamp(1, 1_000_000)
      rate = (options.string("--rate").to_i? || DEFAULT_RATE_PER_MIN).clamp(1, 10_000)
      fallbacks = (options.string?("--fallback-models") || "").split(',').map(&.strip).reject(&.empty?)
      config = Config.new(
        api_key: api_key,
        upstream: options.string("--upstream"),
        model: options.string("--model"),
        max_tokens: max_tokens,
        max_tokens_long: max_tokens_long,
        long_prompt_chars: long_prompt_chars,
        rate_per_min: rate,
        trust_proxy: options.bool?("--trust-proxy") == true,
        fallback_models: fallbacks,
      )
      host, port = parse_listen(options.string("--listen"))
      server = self.server(config)
      address = server.bind_tcp(host, port)
      fallback_note = fallbacks.empty? ? "" : ", fallbacks=#{fallbacks.join(",")}"
      STDERR.puts "chessclub-proxy: #{config.model}#{fallback_note}, max_tokens=#{config.max_tokens}/#{config.max_tokens_long} past #{config.long_prompt_chars} chars, rate=#{config.rate_per_min}/min -> #{config.upstream} on #{address}"
      server.listen
    end

    private def self.parse_listen(addr : String) : Tuple(String, Int32)
      host, _, port_text = addr.rpartition(':')
      port = port_text.to_i? || abort "chessclub-proxy: bad --listen address #{addr.inspect}"
      host = "0.0.0.0" if host.empty?
      {host.lchop("[").rchop("]"), port}
    end
  end
end

Chessclub::Proxy.run

require "http/client"
require "json"

require "./game"
require "./version"

module Chessclub
  # The lichess opening explorer, as a fallback for games whose headers
  # do not name their opening: hand it the first moves and it returns
  # the ECO classification of the position, as judged over the
  # master-games book. Free, no key; one polite request per game.
  module Openings
    USER_AGENT   = "chessclub #{Chessclub::VERSION} (https://github.com/ralsina/chessclub)"
    EXPLORER_URL = "https://explorer.lichess.ovh/masters"

    class Error < Exception
    end

    # ECO is decided in the opening's first moves; asking beyond that
    # only wastes the request.
    PLAY_LIMIT = 12

    # "C60 · Ruy Lopez" — from the headers when they know, from the
    # explorer otherwise; nil when neither does.
    def self.label(game : Game, explorer_url : String = EXPLORER_URL) : String?
      game.opening_label || from_explorer(game, explorer_url)
    end

    # What the explorer classifies the position after the game's first
    # moves as. Nil when the game left the book or the answer names
    # nothing.
    def self.from_explorer(game : Game, explorer_url : String = EXPLORER_URL,
                           client : HTTP::Client? = nil) : String?
      plays = uci_moves(game).first(PLAY_LIMIT)
      return if plays.empty?

      url = "#{explorer_url}?play=#{URI.encode_www_form(plays.join(","))}"
      headers = HTTP::Headers{"User-Agent" => USER_AGENT}
      response = if http = client
                   uri = URI.parse(url)
                   http.get(uri.request_target, headers: headers)
                 else
                   HTTP::Client.get(url, headers: headers)
                 end
      unless response.success?
        raise Error.new("HTTP #{response.status_code} from the opening explorer")
      end

      opening = JSON.parse(response.body)["opening"]?
      # JSON::Any wrapping null is truthy like any struct: ask for the
      # hash before believing it.
      return unless opening && opening.as_h?

      name = opening["name"]?.try(&.as_s)
      return if name.nil? || name.empty?

      eco = opening["eco"]?.try(&.as_s)
      eco && !eco.empty? ? "#{eco} · #{name}" : name
    rescue ex : Error
      raise ex
    rescue ex : Exception
      raise Error.new("the opening explorer did not answer: #{ex.message}")
    end

    # The game's moves as UCI ("e2e4,e7e5"), in order, promotions as a
    # trailing piece letter.
    def self.uci_moves(game : Game) : Array(String)
      moves = [] of String
      game.size.times do |index|
        move = game.move_at(index + 1) || break
        text = "#{move.from}#{move.to}"
        text += San::PROMOTION_FILES[move.promotion] if move.promotion
        moves << text
      end
      moves
    end

    # The opening label of one game, looked up in the background when
    # the headers are silent. #poll hands the answer over once, and
    # says nothing until it is there — the window asks every frame.
    class Lookup
      @lock : Mutex
      @arrived : String? = nil
      @started : Bool = false
      @closed : Bool = false
      @client : HTTP::Client? = nil
      @task : Fiber::ExecutionContext::Isolated? = nil

      def initialize(@explorer_url : String = EXPLORER_URL)
        @lock = Mutex.new
      end

      def start(game : Game) : Nil
        # The headers know it already: no request needed.
        return if game.opening_label

        @lock.synchronize do
          return if @started || @closed
          @started = true
          # Runs on a pooled thread (Isolated context) that is returned to
          # the pool when the lookup finishes, so dropped lookups leak none.
          @task = Fiber::ExecutionContext::Isolated.new("openings") { run_lookup(game) }
        end
      end

      # Stops an in-flight lookup and waits for its thread to leave OpenSSL
      # before returning, so callers' close cannot leave threads running
      # through process exit (exit() tears down pthread/OpenSSL globals).
      def close : Nil
        task = @lock.synchronize do
          @closed = true
          @client.try(&.close)
          @task
        end
        return unless task

        deadline = Time.instant + 1.second
        while task.running? && Time.instant < deadline
          sleep 5.milliseconds
        end
        task.wait unless task.running?
      rescue
        # Already gone: nothing left to join.
      end

      def poll : String?
        @lock.synchronize { @arrived.try { |label| @arrived = nil; label } }
      end

      private def run_lookup(game : Game) : Nil
        client : HTTP::Client? = nil
        begin
          plays = Openings.uci_moves(game).first(PLAY_LIMIT)
          return if plays.empty?

          uri = URI.parse("#{@explorer_url}?play=#{URI.encode_www_form(plays.join(","))}")
          http = HTTP::Client.new(uri)
          http.connect_timeout = 5.seconds
          http.read_timeout = 5.seconds
          refused = @lock.synchronize do
            if @closed
              true
            else
              @client = http
              false
            end
          end
          if refused
            http.close
            return
          end
          client = http

          label = Openings.from_explorer(game, @explorer_url, client: http)
          @lock.synchronize { @arrived = label } if label && !@closed
        rescue
          # No label: the display stays silent about the opening.
        ensure
          client.try(&.close)
          @lock.synchronize { @client = nil }
        end
      end
    end
  end
end

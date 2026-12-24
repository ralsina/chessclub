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
    def self.from_explorer(game : Game, explorer_url : String = EXPLORER_URL) : String?
      plays = uci_moves(game).first(PLAY_LIMIT)
      return if plays.empty?

      url = "#{explorer_url}?play=#{URI.encode_www_form(plays.join(","))}"
      response = HTTP::Client.get(url, headers: HTTP::Headers{"User-Agent" => USER_AGENT})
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
      @worker : Fiber::ExecutionContext::Parallel
      @lock : Mutex
      @arrived : String? = nil
      @started : Bool = false

      def initialize(explorer_url : String = EXPLORER_URL)
        # The app blocks in CUI's event loop, where plain fibers
        # starve; the request runs in its own execution context, like
        # the picker's and the coach's.
        @worker = Fiber::ExecutionContext::Parallel.new("openings", 1)
        @lock = Mutex.new
        @explorer_url = explorer_url
      end

      def start(game : Game) : Nil
        return if @started

        @started = true
        # The headers know it already: no request needed.
        return if game.opening_label

        @worker.spawn do
          label = Openings.from_explorer(game, @explorer_url)
          @lock.synchronize { @arrived = label } if label
        rescue
          # No label: the display stays silent about the opening.
        end
      end

      def poll : String?
        @lock.synchronize { @arrived.try { |label| @arrived = nil; label } }
      end
    end
  end
end

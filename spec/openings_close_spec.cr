require "spec"
require "socket"
require "http/request"
require "../src/openings"

module Chessclub
  class Openings::Lookup
    def test_running? : Bool
      task = @lock.synchronize { @task }
      task ? task.running? : false
    end

    def test_client : HTTP::Client?
      @lock.synchronize { @client }
    end
  end

  describe "Openings::Lookup lifecycle" do
    it "close unblocks an in-flight explorer request and joins its worker thread" do
      tcp = TCPServer.new("127.0.0.1", 0)
      port = tcp.local_address.port
      accepted = Channel(Bool).new(1)
      server_done = Channel(Bool).new(1)
      spawn do
        sock = tcp.accept
        begin
          HTTP::Request.from_io(sock)
          accepted.send(true)
          # Wait until the client closes its socket (EOF).
          buffer = Bytes.new(64)
          while sock.read(buffer) > 0
          end
          server_done.send(true)
        ensure
          sock.close
        end
      rescue IO::Error
        server_done.send(true)
      end

      game = Game.load("1. e4 e5 *")
      lookup = Openings::Lookup.new("http://127.0.0.1:#{port}/masters")
      lookup.start(game)
      select
      when accepted.receive
      when timeout(3.seconds)
        tcp.close
        raise "lookup never connected"
      end
      lookup.test_running?.should be_true

      started_at = Time.instant
      lookup.close
      elapsed = Time.instant - started_at
      elapsed.should be < 2.seconds
      lookup.test_running?.should be_false
      lookup.test_client.should be_nil

      select
      when server_done.receive
      when timeout(2.seconds)
        tcp.close
        raise "server never saw client close"
      end
      tcp.close

      # Closing is idempotent and prevents starting a new lookup afterwards.
      lookup.close
      lookup.start(game)
      lookup.test_running?.should be_false
    end
  end
end

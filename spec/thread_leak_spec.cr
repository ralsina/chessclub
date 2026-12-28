require "spec"
require "../src/chessclub"

module Chessclub
  # Counts live OS threads from /proc/self/status (Linux only).
  def self.os_thread_count : Int32?
    path = "/proc/self/status"
    if File.file?(path)
      line = File.read(path).lines.find(&.starts_with?("Threads:"))
      line ? line.split[1].to_i : nil
    end
  end

  describe "worker thread lifecycle (#9)" do
    it "returns engine and faile threads to the pool on close instead of pinning one per instance" do
      if base = Chessclub.os_thread_count
        python = Process.find_executable("python3") || "python3"
        stub = "#{python} #{File.join(__DIR__, "fake_engine.py")}"
        5.times do
          engine = Engine.new(stub, multipv: 1)
          engine.close
        end
        if after = Chessclub.os_thread_count
          # One warm pooled thread may stay parked for reuse; Parallel
          # contexts used to pin five extra threads forever.
          after.should be <= base + 1
        end

        if faile_before = Chessclub.os_thread_count
          5.times do
            faile = FaileEngine.new
            faile.evaluate(Position::START, 2)
            deadline = Time.instant + 3.seconds
            while faile.poll.nil? && Time.instant < deadline
              sleep 2.milliseconds
            end
            faile.close
          end
          if after = Chessclub.os_thread_count
            after.should be <= faile_before + 1
          end
        end
      end
    end

    it "expires idle pooled threads from dropped Coach objects after keepalive (#9)" do
      if base = Chessclub.os_thread_count
        previous_keepalive = Fiber::ExecutionContext.thread_keepalive
        Fiber::ExecutionContext.thread_keepalive = 1.second
        begin
          # Burst of unclosed Coach tasks on an unreachable port so each
          # finishes fast and its thread returns to the pool.
          20.times do
            cfg = Coach::Config.new(base_url: "http://127.0.0.1:1/v1", model: "x", api_key: nil)
            coach = Coach.new(cfg) { "ctx" }
            coach.ask("hello")
          end
          sleep 2.seconds
          if after = Chessclub.os_thread_count
            after.should be <= base + 1
          end
        ensure
          Fiber::ExecutionContext.thread_keepalive = previous_keepalive
        end
      end
    end
  end
end

require "spec"
require "../src/chessclub"

module Cui
  class Frame
    def test_retain_canvas_user(user : Void*, frame_no : UInt64) : Nil
      retain_canvas_user(user, frame_no)
    end

    def test_generation_sizes : Array(Int32)
      @canvas_user_generations.map(&.size)
    end
  end
end

describe "Frame canvas user retention" do
  it "retains every canvas user of a frame and keeps Boards alive under GC pressure" do
    frame = Cui::Frame.allocate
    addrs = [] of UInt64
    12.times do |i|
      b = Chessclub::Board.new
      b.marks = [Chessclub::Square.new(i % 8, (i // 8) % 8)]
      addrs << b.object_id
      frame.test_retain_canvas_user(b.as(Void*), 500_u64)
    end

    # Other canvases after the boards (captured rows, marks, bars).
    30.times do |i|
      other = "other-canvas-#{i}"
      frame.test_retain_canvas_user(other.as(Void*), 500_u64)
    end
    frame.test_generation_sizes.should eq([42])

    5.times do
      GC.collect
      100_000.times { Array(Float64).new(32, 1.5) }
      addrs.each_with_index do |addr, i|
        retained = Pointer(Void).new(addr).as(Chessclub::Board)
        retained.marks.should eq([Chessclub::Square.new(i % 8, (i // 8) % 8)])
      end
    end
  end

  it "rotates generations once per frame number and bounds them to four frames" do
    frame = Cui::Frame.allocate
    frame.test_retain_canvas_user(Pointer(Void).new(1_u64), 10_u64)
    frame.test_retain_canvas_user(Pointer(Void).new(2_u64), 10_u64)
    frame.test_generation_sizes.should eq([2])

    frame.test_retain_canvas_user(Pointer(Void).new(3_u64), 11_u64)
    frame.test_generation_sizes.should eq([1, 2])

    (12_u64..20_u64).each do |frame_no|
      frame.test_retain_canvas_user(Pointer(Void).new(frame_no), frame_no)
    end
    frame.test_generation_sizes.size.should eq(4)
  end
end

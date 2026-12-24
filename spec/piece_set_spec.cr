require "spec"
require "../src/board"

module Chessclub
  # Writes a set of the user's with `pieces` images into it.
  def self.make_set(name : String, pieces : Int32 = 12) : Nil
    dir = File.join(PieceSet.user_dir, name)
    Dir.mkdir_p(dir)
    PieceSet::NAMES.first(pieces).each do |piece|
      File.write(File.join(dir, "#{piece}.png"), "an image")
    end
  end

  describe Piece do
    it "is named after its image, both ways" do
      Piece.from_fen('K').image_name.should eq("wK")
      Piece.from_fen('p').image_name.should eq("bP")

      PieceSet::NAMES.each do |name|
        Piece.from_image_name(name).image_name.should eq(name)
      end
    end

    it "rejects what is not an image name" do
      expect_raises(ArgumentError) { Piece.from_image_name("wZ") }
      expect_raises(ArgumentError) { Piece.from_image_name("xK") }
      expect_raises(ArgumentError) { Piece.from_image_name("wKi") }
    end
  end

  describe Flight do
    now = Time.instant
    move = Move.new(Square.parse("e2"), Square.parse("e4"), MoveType::DoublePush, Kind::Pawn, nil, nil)
    flight = Flight.new(move, Piece.from_fen('P'), nil, false, now)

    it "starts on its square and arrives after the glide's duration" do
      flight.progress(now).should eq(0.0)
      flight.progress(now + Board::FLIGHT_DURATION.seconds).should eq(1.0)
      flight.progress(now + 60.seconds).should eq(1.0)
    end

    it "goes forward only, faster at first" do
      quarter = now + (Board::FLIGHT_DURATION / 4).seconds
      halfway = now + (Board::FLIGHT_DURATION / 2).seconds

      flight.progress(quarter).should be > flight.progress(now)
      flight.progress(halfway).should be > flight.progress(quarter)
      flight.progress(halfway).should be > 0.5
    end
  end

  describe PieceSet do
    around_each do |example|
      previous_dir = ENV["CHESSCLUB_PIECES_DIR"]?
      previous_cache = ENV["XDG_CACHE_HOME"]?
      ENV["CHESSCLUB_PIECES_DIR"] = File.tempname("chessclub-pieces")
      ENV["XDG_CACHE_HOME"] = File.tempname("chessclub-cache")
      Dir.mkdir_p(ENV["CHESSCLUB_PIECES_DIR"])
      Dir.mkdir_p(ENV["XDG_CACHE_HOME"])
      example.run
      ENV["CHESSCLUB_PIECES_DIR"] = previous_dir if previous_dir
      ENV["XDG_CACHE_HOME"] = previous_cache if previous_cache
    end

    it "holds the bundled images" do
      PieceSet::IMAGES.keys.size.should eq(12)
      PieceSet::IMAGES.each_value do |bytes|
        bytes[0, 4].should eq(Bytes[137, 80, 78, 71]) # a PNG's first bytes
      end
    end

    it "draws the bundled set without any folder of the user's" do
      PieceSet.available.should eq(["staunty"])

      PieceSet.open("staunty").name.should eq("staunty")
    end

    it "finds a set of the user's and names it" do
      Chessclub.make_set("mine")

      PieceSet.available.should eq(["mine", "staunty"])
      PieceSet.open("mine").name.should eq("mine")
    end

    it "ignores a folder that is not a whole set" do
      Chessclub.make_set("half", pieces: 6)

      PieceSet.available.should eq(["staunty"])
    end

    it "lets a set of the user's replace the bundled one by name" do
      Chessclub.make_set("staunty")
      File.write(File.join(PieceSet.user_dir, "staunty", "wK.png"), "mine")

      set = PieceSet.open("staunty")
      File.read(set.paths[Piece.from_fen('K')]).should eq("mine")
    end

    it "says which sets there are when asked for one there is not" do
      expect_raises(ArgumentError, /no piece set called mine.*staunty/) { PieceSet.open("mine") }
    end
  end
end

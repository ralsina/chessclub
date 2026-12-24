require "base64"
require "../assets/pieces/staunty/images"

module Chessclub
  # The images a board draws its pieces from: twelve PNG files, one per
  # piece, named wK, wQ, wR, wB, wN, wP and the same with b for black.
  #
  # One set is bundled with the app (BUNDLED). Others are folders of the
  # same shape, so a new design is a new folder and `--pieces <name>`: no
  # code changes.
  class PieceSet
    BUNDLED = "staunty"

    NAMES = %w[wK wQ wR wB wN wP bK bQ bR bB bN bP]

    # The bundled images, held in the binary (the data file the fetch
    # script writes next to them). To bundle another set, fetch it and
    # change the require at the top of this file and BUNDLED.
    IMAGES = PieceSets::Bundled

    getter name : String

    # Where each piece's image is, and the images loaded for the screen.
    getter paths : Hash(Piece, String)
    @textures : Hash({Piece, Int32}, LibCui::Texture) = {} of Tuple(Piece, Int32) => LibCui::Texture

    def initialize(@name : String, @paths : Hash(Piece, String))
    end

    # The folder sets of the user's own live in.
    def self.user_dir : String
      ENV["CHESSCLUB_PIECES_DIR"]? || File.join(ENV["XDG_CONFIG_HOME"]? || File.join(ENV["HOME"], ".config"), "chessclub", "pieces")
    end

    # The names of the sets that can be drawn: the bundled one and every
    # complete folder in the user's folder.
    def self.available : Array(String)
      names = [BUNDLED]
      if File.directory?(user_dir) && (entries = Dir.entries(user_dir))
        entries.each do |entry|
          names << entry if complete?(File.join(user_dir, entry))
        end
      end
      names.uniq.sort!
    end

    # The set called `name`. It is looked for among the user's sets first,
    # so a folder named like the bundled one replaces it.
    def self.open(name : String = BUNDLED) : PieceSet
      folder = File.join(user_dir, name)
      return new(name, paths_in(folder)) if complete?(folder)
      return new(name, paths_in(unpacked_dir)) if name == BUNDLED

      raise ArgumentError.new("no piece set called #{name}; the ones found are #{available.join(", ")}")
    end

    # The image of `piece` on this screen, box-filtered down to about
    # `points` points: the 160px originals alias badly when the board is
    # drawn small. Textures are cached per size bucket, so resizing the
    # window loads a fresh one at most every 16 points.
    def image(piece : Piece, ui : Pointer(Void), points : Float32) : LibCui::Texture?
      target = ((points / 16).round * 16).to_i.clamp(24, 160)
      @textures[{piece, target}] ||= LibCui.image_load_scaled(ui, @paths[piece], target, target)
    end

    # Writes the bundled images to where `open` reads them from, once.
    private def self.unpacked_dir : String
      dir = File.join(ENV["XDG_CACHE_HOME"]? || File.join(ENV["HOME"], ".cache"), "chessclub", "pieces", BUNDLED)
      missing = IMAGES.reject { |name, _| File.exists?(File.join(dir, "#{name}.png")) }
      unless missing.empty?
        Dir.mkdir_p(dir)
        missing.each { |name, bytes| File.write(File.join(dir, "#{name}.png"), bytes) }
      end
      dir
    end

    private def self.complete?(folder : String) : Bool
      IMAGES.keys.all? { |name| File.file?(File.join(File.join(folder, "#{name}.png"))) }
    end

    private def self.paths_in(folder : String) : Hash(Piece, String)
      IMAGES.keys.to_h do |name|
        {Piece.from_image_name(name), File.join(folder, "#{name}.png")}
      end
    end
  end
end

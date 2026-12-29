require "spec"
require "../src/chessclub"
require "./puzzles_spec"

module Chessclub
  describe Facts do
    it "reads a game and its cached grades" do
      sandbox = File.join(Dir.tempdir, "chessclub-picker-#{Random::Secure.hex(4)}")
      Dir.mkdir_p(sandbox)
      ENV["XDG_CACHE_HOME"] = sandbox

      begin
        summary = PuzzleFixtures.summary(0, "Ana", false)
        fingerprints = [FaileEngine::FINGERPRINT]

        # Not judged yet: the shape of the game and nothing else.
        plain = Facts.of(summary, PuzzleFixtures::PLAYER, fingerprints, 10)
        plain.accuracy.should be_nil
        plain.blunders.should be_nil
        plain.plies.should eq(7)
        opening = plain.opening || raise "no opening line"
        opening.should contain("1. e4")
        plain.fen.should_not be_empty

        # Judged, with the player's blunders on the board.
        game = PuzzleFixtures.game
        verdicts = PuzzleFixtures.verdicts({4 => 300, 6 => 300})
        game.goto(3)
        best3 = game.position.move(Square.parse("a7"), Square.parse("a6")).should_not be_nil
        game.goto(5)
        best5 = game.position.move(Square.parse("a7"), Square.parse("a6")).should_not be_nil
        verdicts[3] = Verdict.new(3, verdicts[3].score, best3, "a6", [] of Line)
        verdicts[5] = Verdict.new(5, verdicts[5].score, best5, "a6", [] of Line)
        VerdictsCache.save(VerdictsCache.key(FaileEngine::FINGERPRINT, 10, game), verdicts)

        judged = Facts.of(summary, PuzzleFixtures::PLAYER, fingerprints, 10)
        judged.accuracy.should be_a(Float64)
        # Of the two equal drops in the fixture, the grades make one a
        # blunder and the other a mistake: the card counts blunders.
        judged.blunders.should eq(1)
        # The board is the one the game left behind.
        at_end = Game.load(PuzzleFixtures::GAME_PGN)
        at_end.to_end
        judged.fen.should eq(at_end.position.fen)
      ensure
        ENV["XDG_CACHE_HOME"] = nil
        system("rm -rf #{sandbox.inspect}")
      end
    end

    it "survives a game it cannot read" do
      summary = Summary.new("https://example.test/x", "a", "b", "win", "loss", "blitz", true, 0_i64, "not a game at all")
      facts = Facts.of(summary, "a", [FaileEngine::FINGERPRINT], 10)
      facts.plies.should eq(0)
      facts.opening.should be_nil
      facts.accuracy.should be_nil
    end
  end

  module FilterFixtures
    PGN_SICILIAN = %([Event "Live"]\n[White "ralsina"]\n[Black "Ana"]\n[Opening "Sicilian Defense"]\n[Variation "Najdorf"]\n\n1. e4 c5 1/2-1/2)

    def self.summary(white : String, black : String, wr : String, br : String, url : String, pgn : String = "1. e4 e5 1/2-1/2") : Summary
      Summary.new(url, white, black, wr, br, "blitz", true, 1_769_000_000_i64, pgn)
    end
  end

  describe GameFilter do
    u = "ralsina"
    g_white_win = FilterFixtures.summary("ralsina", "Ana", "win", "checkmated", "u1")
    g_black_loss = FilterFixtures.summary("Ben", "ralsina", "win", "checkmated", "u2")
    g_black_draw = FilterFixtures.summary("Carla", "ralsina", "agreed", "agreed", "u3")
    g_sicilian = FilterFixtures.summary("ralsina", "Ana María", "agreed", "agreed", "u4", FilterFixtures::PGN_SICILIAN)
    games = [g_white_win, g_black_loss, g_black_draw, g_sicilian]

    it "is inactive until a query or choice is set and ignores blank text" do
      GameFilter.new.active?.should be_false
      GameFilter.new(opponent: "   ", opening: "\t ").active?.should be_false
      GameFilter.new(opponent: "ana").active?.should be_true
      GameFilter.new(result: :win).active?.should be_true
      GameFilter.new(side: :black).active?.should be_true
    end

    it "matches opponent by case-insensitive substring and result and side together" do
      GameFilter.new(opponent: "ANA").select(games, [] of Facts, u).map(&.[0].url).should eq(["u1", "u4"])
      GameFilter.new(opponent: "an").select(games, [] of Facts, u).map(&.[0].url).should eq(["u1", "u4"])
      GameFilter.new(result: :win).select(games, [] of Facts, u).map(&.[0].url).should eq(["u1"])
      GameFilter.new(result: :loss).select(games, [] of Facts, u).map(&.[0].url).should eq(["u2"])
      GameFilter.new(result: :draw).select(games, [] of Facts, u).map(&.[0].url).should eq(["u3", "u4"])
      GameFilter.new(side: :white).select(games, [] of Facts, u).map(&.[0].url).should eq(["u1", "u4"])
      GameFilter.new(side: :black).select(games, [] of Facts, u).map(&.[0].url).should eq(["u2", "u3"])
      GameFilter.new(result: :draw, side: :white).select(games, [] of Facts, u).map(&.[0].url).should eq(["u4"])
    end

    it "matches opening names and defenses from facts or PGN header, and combines with opponent" do
      facts = [Facts::NONE, Facts::NONE, Facts::NONE,
               Facts.new(Position::START, 2, "B90 · Sicilian Defense, Najdorf", nil, nil)]
      GameFilter.new(opening: "sicilian").select(games, facts, u).map(&.[0].url).should eq(["u4"])
      # Defense search also matches plain header text like "Caro-Kann Defense".
      caro = FilterFixtures.summary("Ana", "ralsina", "win", "checkmated", "u5",
        %([Event "x"]\n[Opening "Caro-Kann Defense"]\n\n1. e4 c6 1-0))
      GameFilter.new(opening: "caro-kann DEFENSE").matches?(caro, nil, u).should be_true
      # Header fallback works when facts are not computed yet (Facts::NONE).
      GameFilter.new(opening: "najdorf").select([g_sicilian], [] of Facts, u).map(&.[0].url).should eq(["u4"])
      GameFilter.new(opening: "sicilian", opponent: "maría").select(games, facts, u).map(&.[0].url).should eq(["u4"])
      GameFilter.new(opening: "sicilian", opponent: "ben").select(games, facts, u).should be_empty
    end

    it "keeps facts attached to their own game when filtering" do
      facts = games.map_with_index { |_, i| Facts.new(Position::START, i + 10, "open-#{i}", nil, nil) }
      pairs = GameFilter.new(opponent: "ana").select(games, facts, u)
      pairs.size.should eq(2)
      pairs[0][0].url.should eq("u1")
      pairs[0][1].opening.should eq("open-0")
      pairs[1][0].url.should eq("u4")
      pairs[1][1].opening.should eq("open-3")
    end
  end

  class Picker
    def test_setup(user : String, games : Array(Summary), facts : Array(Facts)) : Nil
      @user = user
      @games = games
      @facts = facts
    end

    def test_set_filters(opponent : String = "", opening : String = "", result_index : Int32 = 0, side_index : Int32 = 0) : Nil
      write_filter_buffer(@opponent_filter_buf, opponent)
      write_filter_buffer(@opening_filter_buf, opening)
      @filter_result_index = result_index
      @filter_side_index = side_index
    end

    private def write_filter_buffer(buf : Bytes, text : String) : Nil
      buf.fill(0_u8)
      n = Math.min(text.bytesize, buf.size - 1)
      text.to_slice[0, n].copy_to(buf[0, n])
    end

    def test_filtered_urls : Array(String)
      filtered_entries.map(&.[0].url)
    end
  end

  describe "Picker filters" do
    it "filters cards and clears back to the full list without misaligning facts" do
      g1 = FilterFixtures.summary("ralsina", "Ana", "win", "loss", "p1")
      g2 = FilterFixtures.summary("Ben", "ralsina", "win", "loss", "p2")
      g3 = FilterFixtures.summary("ralsina", "Ana", "agreed", "agreed", "p3")
      g4 = FilterFixtures.summary("Ana", "ralsina", "loss", "win", "p4")
      picker = Picker.new("", "chesscom", PieceSet.open(PieceSet::BUNDLED), 10)
      facts = [Facts.new(Position::START, 1, "f1", nil, nil), Facts.new(Position::START, 2, "f2", nil, nil),
               Facts.new(Position::START, 3, "f3", nil, nil), Facts.new(Position::START, 4, "f4", nil, nil)]
      picker.test_setup("ralsina", [g1, g2, g3, g4], facts)
      picker.test_filtered_urls.should eq(["p1", "p2", "p3", "p4"])

      picker.test_set_filters(opponent: "ana")
      picker.test_filtered_urls.should eq(["p1", "p3", "p4"])
      picker.test_set_filters(opponent: "ana", result_index: 3)
      picker.test_filtered_urls.should eq(["p3"])
      picker.test_set_filters(side_index: 2, result_index: 1)
      picker.test_filtered_urls.should eq(["p4"])
      picker.test_set_filters(side_index: 1, result_index: 1)
      picker.test_filtered_urls.should eq(["p1"])

      picker.test_set_filters(opponent: "nobody-here")
      picker.test_filtered_urls.should be_empty
      picker.clear_filters
      picker.test_filtered_urls.should eq(["p1", "p2", "p3", "p4"])
    end
  end

  describe "Elo ratings from PGN headers" do
    pgn = %([Event "Live"]\n[White "Anna"]\n[Black "Erik"]\n[WhiteElo "1500"]\n[BlackElo "1492"]\n[Result "1-0"]\n\n1. e4 e5 1-0)

    it "Game exposes numeric WhiteElo/BlackElo and labels with or without Elo" do
      game = Game.load(pgn)
      game.white_elo.should eq(1500)
      game.black_elo.should eq(1492)
      game.white_with_elo.should eq("Anna (1500)")
      game.black_with_elo.should eq("Erik (1492)")
      game.headers["Result"].should eq("1-0")

      no_elo = Game.load(%([White "Anna"]\n[Black "Erik"]\n[WhiteElo "?"]\n\n1. d4 1-0))
      no_elo.white_elo.should be_nil
      no_elo.black_elo.should be_nil
      no_elo.white_with_elo.should eq("Anna")
      no_elo.black_with_elo.should eq("Erik")
    end

    it "Summary exposes opponent Elo from its PGN for cards" do
      s = Summary.new("u", "Anna", "Erik", "win", "loss", "blitz", true, 0_i64, pgn)
      s.white_elo.should eq(1500)
      s.black_elo.should eq(1492)
      s.opponent_elo("erik").should eq(1500)
      s.opponent_with_elo("erik").should eq("Anna (1500)")
      s.opponent_with_elo("anna").should eq("Erik (1492)")

      bare = Summary.new("u", "Anna", "Erik", "win", "loss", "blitz", true, 0_i64, "1. e4 e5 1-0")
      bare.opponent_elo("erik").should be_nil
      bare.opponent_with_elo("erik").should eq("Anna")
    end

    it "coach summary, chat and comments contexts all state both players' ratings" do
      game = Game.load(pgn)
      expected = "Anna (1500) vs Erik (1492)"
      CoachContext.summary(game, {} of Int32 => Judgement).should contain(expected)
      CoachContext.of(game, {} of Int32 => Verdict, {} of Int32 => Judgement, 1).should contain(expected)
      CoachContext.comments(game, {} of Int32 => Judgement, {} of Int32 => Verdict).should contain(expected)
    end
  end
end

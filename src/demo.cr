module Chessclub
  # A game to open the app with, `chessclub --demo`: the Immortal Game,
  # Anderssen-Kieseritzky, London 1851, as chess.com would save it.
  DEMO_PGN = <<-PGN
    [Event "London"]
    [Site "London ENG"]
    [Date "1851.06.21"]
    [Round "?"]
    [White "Adolf Anderssen"]
    [Black "Lionel Kieseritzky"]
    [Result "1-0"]
    [WhiteElo "?"]
    [BlackElo "?"]
    [TimeControl "-"]
    [Termination "Normal"]
    [ECO "C33"]
    [Opening "King's Gambit"]
    [Variation "Bishop's Gambit"]

    1. e4 {[%clk 0:10:00]} e5 {[%clk 0:10:00]} 2. f4 {[%clk 0:09:56]} exf4 {[%clk 0:09:54]}
    3. Bc4 {[%clk 0:09:51]} Qh4+ {[%clk 0:09:49]} 4. Kf1 {[%clk 0:09:44]} b5 {[%clk 0:09:45]}
    5. Bxb5 {[%clk 0:09:39]} Nf6 {[%clk 0:09:41]} 6. Nf3 {[%clk 0:09:35]} Qh6 {[%clk 0:09:35]}
    7. d3 {[%clk 0:09:30]} Nh5 {[%clk 0:09:31]} 8. Nh4 {[%clk 0:09:23]} Qg5 {[%clk 0:09:27]}
    9. Nf5 {[%clk 0:09:17]} c6 {[%clk 0:09:20]} 10. g4 {[%clk 0:09:09]} Nf6 {[%clk 0:09:14]}
    11. Rg1 {[%clk 0:08:56]} cxb5 {[%clk 0:09:06]} 12. h4 {[%clk 0:08:52]} Qg6 {[%clk 0:08:56]}
    13. h5 {[%clk 0:08:44]} Qg5 {[%clk 0:08:49]} 14. Qf3 {[%clk 0:08:37]} Ng8 {[%clk 0:08:41]}
    15. Bxf4 {[%clk 0:08:29]} Qf6 {[%clk 0:08:33]} 16. Nc3 {[%clk 0:08:22]} Bc5 {[%clk 0:08:27]}
    17. Nd5 {[%clk 0:08:14]} Qxb2 {[%clk 0:08:18]} 18. Bd6 {[%clk 0:08:02]} Bxg1 {[%clk 0:08:09]}
    19. e5 {[%clk 0:07:53]} Qxa1+ {[%clk 0:07:55]} 20. Ke2 {[%clk 0:07:41]} Na6 {[%clk 0:07:47]}
    21. Nxg7+ {[%clk 0:07:33]} Kd8 {[%clk 0:07:41]} 22. Qf6+ {[%clk 0:07:24]} Nxf6 {[%clk 0:07:34]}
    23. Be7# {[%clk 0:07:12]} 1-0
    PGN

  # The trends view's sample: ten made-up games between the player and
  # names from their real list, with clocks, in two time classes. Two of
  # them are lost on a known blunder, so the numbers have something to
  # say. Each carries the opening its first moves make, as the sites'
  # headers would. For `--trends-demo`, so the view can be seen without a
  # fetch.
  DEMO_TRENDS_GAMES = [
    {"VaughnArden_29", "ralsina", "1-0", "blitz", "1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7#", "Italian Game", "C50"},
    {"ralsina", "Kikataka", "1-0", "blitz", "1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7#", "Italian Game", "C50"},
    {"ralsina", "Nickvarna", "0-1", "blitz", "1. f3 e5 2. g4 Qh4#", "King's Pawn Opening", "B00"},
    {"ralsina", "bencornus", "1/2-1/2", "blitz", "1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 7. Bb3 d6 8. c3 O-O 9. h3 Nb8 10. d4 Nbd7", "Ruy Lopez", "C77"},
    {"AdCharlie", "ralsina", "1-0", "blitz", "1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7#", "Italian Game", "C50"},
    {"ralsina", "kikataka", "1-0", "rapid", "1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. c3 Nf6 5. d3 d6 6. O-O O-O 7. Re1 a6 8. a4 Ba7 9. h3 h6 10. Nbd2 Be6", "Italian Game", "C50"},
    {"Peauzete123", "ralsina", "1/2-1/2", "rapid", "1. d4 d5 2. c4 e6 3. Nc3 Nf6 4. Bg5 Be7 5. e3 O-O 6. Nf3 h6 7. Bh4 b6 8. Bd3 Bb7 9. O-O c5 10. cxd5 exd5", "Queen's Gambit Declined", "D30"},
    {"ralsina", "Alock690", "1-0", "blitz", "1. e4 e5 2. Nf3 Nc6 3. d4 exd4 4. Nxd4 Nf6 5. Nxc6 bxc6 6. e5 Qe7 7. Qe2 Nd5 8. c4 Ba6 9. b3 O-O-O", "Scotch Game", "C45"},
    {"pavvelqq", "ralsina", "1-0", "blitz", "1. e4 c5 2. Nf3 d6 3. d4 cxd4 4. Nxd4 Nf6 5. Nc3 a6 6. Bg5 e6 7. f4 Qb6 8. Qd2 Qxb2 9. Rb1 Qa3 10. e5 dxe5", "Sicilian Defense", "B90"},
    {"ralsina", "3103SM", "1-0", "blitz", "1. d4 Nf6 2. c4 e6 3. Nf3 b6 4. g3 Ba6 5. b3 Bb4+ 6. Bd2 Be7 7. Bg2 c6 8. Bc3 d5 9. Ne5 Nfd7 10. Nd2 O-O", "Queen's Indian Defense", "E15"},
  ]

  def self.demo_trends : Array(Summary)
    DEMO_TRENDS_GAMES.each_with_index.map do |(white, black, result, time_class, moves, opening, eco), index|
      clock = 180
      plies = moves.split(" ").reject(&.ends_with?(".")).map do |san|
        clock -= 8
        "#{san}{[%clk 0:#{"%02d" % (clock // 60)}:#{"%02d" % (clock % 60)}]}"
      end
      number = 1
      text = String.build do |io|
        io << <<-HEADERS
          [Event "?"]
          [Site "?"]
          [Date "2026-12-25"]
          [White "#{white}"]
          [Black "#{black}"]
          [Result "#{result}"]
          [TimeControl "180+2"]
          [ECO "#{eco}"]
          [Opening "#{opening}"]

          HEADERS
        plies.each_slice(2) do |pair|
          io << "#{number}. " << pair.join(' ') << ' '
          number += 1
        end
        io << result
      end
      won = result == "1-0"
      lost = result == "0-1"
      Summary.new("https://example.test/#{index}", white, black,
        won ? "win" : (lost ? "loss" : "draw"), lost ? "win" : (won ? "loss" : "draw"),
        time_class, true, 1_769_000_000_i64 - index * 3600, text)
    end.to_a
  end
end

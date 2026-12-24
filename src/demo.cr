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
    [Termination "Unterminated"]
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
end

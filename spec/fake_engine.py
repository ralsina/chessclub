#!/usr/bin/env python3
"""A stand-in for Stockfish in the specs: answers UCI as it does, with the
evaluations in TABLE. Needs python3; the app itself never runs it.

Each entry is a position's piece placement, and what the engine "finds"
there: for each of its lines, a score from white's point of view (a number
in centipawns, or ("mate", n)) and the moves of the line. CHECKMATE stands
for a position with no move. A position not in the table is rated 0.00 with
a2a3 as its move.
"""

import sys

CHECKMATE = []


def line(moves, score):
    return (score, moves)


TABLE = {
    # The start, and the Scholar's Mate: 1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6?? 4. Qxf7#
    "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR": [line(["e2e4", "e7e5", "d2d4"], 30), line(["d2d4"], 10)],
    "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR": [line(["e7e5"], 25)],
    "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR": [line(["g1f3"], 30)],
    "rnbqkbnr/pppp1ppp/8/4p2Q/4P3/8/PPPP1PPP/RNB1KBNR": [line(["b8c6"], 0)],
    "r1bqkbnr/pppp1ppp/2n5/4p2Q/4P3/8/PPPP1PPP/RNB1KBNR": [line(["f1c4"], 10)],
    "r1bqkbnr/pppp1ppp/2n5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR": [line(["g7g6"], 10), line(["g8f6"], -1490)],
    "r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR": [line(["d1h5"] + ["h5f7"], 1500)],
    "r1bqkb1r/pppp1Qpp/2n2n2/4p3/2B1P3/8/PPPP1PPP/RNB1K1NR": CHECKMATE,
    # A mate in two for white, to see mates rated.
    "7k/8/5K2/8/8/8/8/6Q1": [line(["g1g7"] + ["h8h7", "f6f7"], ("mate", 2))],
    # Scenario play-through positions after 1. e4 e5 2. Nf3 Nc6:
    # 3. d4 keeps the position (+0.38 after it), 3. Na3 gives up a lot (-1.90).
    "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R": [
        line(["d2d4"], 40),
        line(["f1c4"], 30),
    ],
    "r1bqkbnr/pppp1ppp/2n5/4p3/3PP3/5N2/PPP2PPP/RNBQKB1R": [
        line(["e5d4"], 38),
        line(["d7d6"], 50),
    ],
    "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/N4N2/PPPP1PPP/R1BQKB1R": [
        line(["f8b4"], -190),
        line(["g8f6"], -180),
    ],
    "r1bqkbnr/pppp1ppp/2n5/8/3pP3/5N2/PPP2PPP/RNBQKB1R": [
        line(["d1d4"], 30),
        line(["b1c3"], 20),
    ],
}


def main():
    placement = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"
    side = "w"
    for raw in sys.stdin:
        words = raw.split()
        if not words:
            continue
        if words[0] == "uci":
            print("id name Fake 1.0")
            print("option name MultiPV type spin default 1 min 1 max 500")
            print("uciok", flush=True)
        elif words[0] == "isready":
            print("readyok", flush=True)
        elif words[0] == "position":
            placement = words[2]
            side = words[3]
        elif words[0] == "go":
            depth = int(words[2])
            # What a real engine prints while it searches: lines without a
            # line of play, and a score it has only bounded.
            print(f"info depth {depth} currmove a2a3 currmovenumber 1", flush=True)
            print(f"info depth {depth} seldepth 3 multipv 1 score cp 900 lowerbound nodes 1 nps 1 pv a2a3", flush=True)
            lines = TABLE.get(placement, [line(["a2a3"], 0)])
            if lines is CHECKMATE:
                print("info depth 0 score mate 0", flush=True)
                print("bestmove (none)", flush=True)
                continue
            for index, (score, moves) in enumerate(lines, 1):
                if isinstance(score, tuple):
                    amount = score[1] if side == "w" else -score[1]
                    text = f"mate {amount}"
                else:
                    text = f"cp {score if side == 'w' else -score}"
                print(
                    f"info depth {depth} seldepth {depth} multipv {index} score {text} "
                    f"nodes 20 nps 1000 tbhits 0 time 2 pv {' '.join(moves)}",
                    flush=True,
                )
            print(f"bestmove {lines[0][1][0]} ponder a2a3", flush=True)
        elif words[0] == "quit":
            return


main()

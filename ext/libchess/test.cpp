// Checks the C face of libchess (shim.cpp) against positions whose number
// of moves is published (the standard perft suite): `make test-c`. It
// prints one line per check and ends with "libchess: OK", or exits with 1
// as soon as one fails.

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

extern "C" {
struct lc;
lc *lc_new(void);
void lc_free(lc *);
int lc_set_fen(lc *, const char *);
int lc_fen(lc *, char *, int);
int lc_turn(const lc *);
int lc_moves(const lc *, std::uint32_t *, int);
int lc_find(const lc *, int, int, int);
int lc_make(lc *, int);
int lc_undo(lc *);
int lc_checkmate(const lc *);
}

namespace {

int failures = 0;

void check(const char *what, long got, long expected) {
    const bool ok = got == expected;
    if (!ok) {
        failures++;
    }
    printf("%s %s: got %ld, expected %ld\n", ok ? "ok  " : "FAIL", what, got, expected);
}

// Squares are numbered from a1, so e2 is 12 and e4 is 28.
const int E1 = 4;
const int C1 = 2;
const int G1 = 6;
const int E2 = 12;
const int E4 = 28;
const int E5 = 36;

long perft(lc *p, int depth) {
    if (depth == 0) {
        return 1;
    }
    long nodes = 0;
    std::uint32_t moves[256];
    const int count = lc_moves(p, moves, 256);
    for (int index = 0; index < count; index++) {
        if (lc_make(p, index) == 0) {
            nodes += perft(p, depth - 1);
            lc_undo(p);
        }
    }
    return nodes;
}

void check_position(lc *p, const char *name, const char *fen, const long *expected, int depths) {
    check((std::string(name) + ": loads").c_str(), lc_set_fen(p, fen), 0);
    for (int depth = 1; depth <= depths; depth++) {
        check((std::string(name) + ": perft " + std::to_string(depth)).c_str(), perft(p, depth), expected[depth - 1]);
    }
}

}  // namespace

int main() {
    lc *p = lc_new();

    // chessprogramming.org's Perft Results, positions 1 to 5.
    const long startpos[] = {20, 400, 8902, 197281, 4865609};
    const long kiwipete[] = {48, 2039, 97862, 4085603};
    const long position3[] = {14, 191, 2812, 43238, 674624};
    const long position4[] = {6, 264, 9467, 422333};
    const long position5[] = {44, 1486, 62379, 2103487};
    check_position(p, "startpos", "startpos", startpos, 5);
    check_position(p, "kiwipete", "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", kiwipete, 4);
    check_position(p, "position 3", "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", position3, 5);
    check_position(p, "position 4", "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", position4, 4);
    check_position(p, "position 5", "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", position5, 4);

    char fen[128];
    check("startpos: loads again", lc_set_fen(p, "startpos"), 0);
    check("e2e4: is legal", lc_find(p, E2, E4, 0) >= 0, 1);
    check("e2e5: is not legal", lc_find(p, E2, E5, 0), -1);
    check("e2e4: played", lc_make(p, lc_find(p, E2, E4, 0)), 0);
    check("e2e4: fen fits", lc_fen(p, fen, sizeof fen), 0);
    check("e2e4: fen", std::strcmp(fen, "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"), 0);
    check("e2e4: black to move", lc_turn(p), 1);
    check("e2e4: taken back", lc_undo(p), 0);
    lc_fen(p, fen, sizeof fen);
    check("undo: back to the start", std::strcmp(fen, "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"), 0);
    check("undo at the start: refused", lc_undo(p), -1);
    check("a move that is not on the list: refused", lc_make(p, 999), -1);
    check("no move: refused", lc_make(p, -1), -1);

    check("castling: position loads", lc_set_fen(p, "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1"), 0);
    std::uint32_t moves[256];
    int castles = 0;
    const int count = lc_moves(p, moves, 256);
    for (int index = 0; index < count; index++) {
        castles += ((moves[index] >> 12) & 7) >= 4;
    }
    check("castling: two among the legal moves", castles, 2);
    // Asked for by where the king ends up, as UCI writes castling.
    check("castling: e1g1 found", lc_find(p, E1, G1, 0) >= 0, 1);
    check("castling: e1c1 found", lc_find(p, E1, C1, 0) >= 0, 1);

    check("fool's mate: position loads", lc_set_fen(p, "rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3"), 0);
    check("fool's mate: no legal move", lc_moves(p, moves, 256), 0);
    check("fool's mate: checkmate", lc_checkmate(p), 1);

    // e7 = 52 and e8 = 60: a pawn on the seventh rank.
    check("promotion: position loads", lc_set_fen(p, "8/4P3/8/8/8/8/8/k6K w - - 0 1"), 0);
    check("promotion: as a knight found", lc_find(p, 52, 60, 1) >= 0, 1);
    check("promotion: as a queen found", lc_find(p, 52, 60, 4) >= 0, 1);
    check("promotion: asked for as no promotion: not found", lc_find(p, 52, 60, 0), -1);
    check("promotion: into a king: not found", lc_find(p, 52, 60, 5), -1);
    const int knight_promotion = lc_find(p, 52, 60, 1);
    check("promotion: played", lc_make(p, knight_promotion), 0);
    lc_fen(p, fen, sizeof fen);
    check("promotion: the knight is on e8", std::strcmp(fen, "4N3/8/8/8/8/8/8/k6K b - - 0 1"), 0);

    check("garbage: refused", lc_set_fen(p, "not a fen"), -1);
    check("a position without kings: refused", lc_set_fen(p, "8/8/8/8/8/8/8/8 w - - 0 1"), -1);

    lc_free(p);

    if (failures == 0) {
        printf("libchess: OK\n");
        return 0;
    }
    printf("libchess: %d FAILED\n", failures);
    return 1;
}

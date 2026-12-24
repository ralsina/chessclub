// The C face of libchess, a C++ library: what the Crystal binding in
// src/rules.cr talks to. Everything is an int or a fixed-size buffer, so
// nothing crosses the boundary that Crystal would have to know C++ for, and
// no exception escapes (libchess throws for an illegal move string, which
// the functions here never call).
//
// Squares are 0..63 with a1 = 0 and h8 = 63 (rank * 8 + file). A move is
// libchess's packed uint32: from in bits 0-5, to in 6-11, type in 12-14
// (0 normal, 1 capture, 2 double pawn push, 3 en passant, 4 and 5 the two
// castlings, 6 and 7 the promotions), the piece moved in 15-17, the piece
// captured in 18-20 (6 for none) and the promotion piece in 21-23 (6 for
// none; 1 knight, 2 bishop, 3 rook, 4 queen).
#include <cstdint>
#include <cstring>
#include <new>
#include <string>

#include "upstream/src/libchess/position.hpp"

namespace {

using libchess::Move;
using libchess::Piece;
using libchess::Position;
using libchess::MoveType;
using libchess::Side;

}  // namespace

extern "C" {

struct lc {
    Position pos;
};

lc *lc_new(void) {
    return new (std::nothrow) lc{};
}

void lc_free(lc *p) {
    delete p;
}

// 0 when the FEN could be read and gives a position with a king a side;
// -1 otherwise.
int lc_set_fen(lc *p, const char *fen) {
    if (!fen) {
        return -1;
    }
    p->pos.clear();
    p->pos.set_fen(fen);
    if (!p->pos.valid()) {
        p->pos.clear();
        return -1;
    }
    return 0;
}

int lc_fen(lc *p, char *out, int cap) {
    const std::string fen = p->pos.get_fen();
    if (!out || cap < static_cast<int>(fen.size()) + 1) {
        return -1;
    }
    std::memcpy(out, fen.c_str(), fen.size() + 1);
    return 0;
}

int lc_turn(const lc *p) {
    return p->pos.turn() == Side::White ? 0 : 1;
}

int lc_in_check(const lc *p) {
    return p->pos.in_check() ? 1 : 0;
}

int lc_checkmate(const lc *p) {
    return p->pos.is_checkmate() ? 1 : 0;
}

int lc_stalemate(const lc *p) {
    return p->pos.is_stalemate() ? 1 : 0;
}

// 1 for a draw by repetition or by the fifty-move rule.
int lc_draw(const lc *p) {
    return p->pos.is_draw() ? 1 : 0;
}

int lc_halfmove_clock(const lc *p) {
    return static_cast<int>(p->pos.halfmoves());
}

// 0 for an empty square, 1..6 for a white pawn, knight, bishop, rook,
// queen, king, 7..12 for a black one.
int lc_piece(const lc *p, int square) {
    const Piece piece = p->pos.piece_on(libchess::Square(square));
    if (piece == Piece::None) {
        return 0;
    }
    return 1 + static_cast<int>(piece) + (p->pos.occupancy(Side::Black) & libchess::Bitboard{libchess::Square(square)} ? 6 : 0);
}

// A move as the numbers that describe it, in the packing described above.
std::uint32_t pack(const Move &move) {
    return static_cast<unsigned>(move.from()) | (static_cast<unsigned>(move.to()) << 6) |
           (static_cast<unsigned>(move.type()) << 12) | (static_cast<unsigned>(move.piece()) << 15) |
           (static_cast<unsigned>(move.captured()) << 18) | (static_cast<unsigned>(move.promotion()) << 21);
}

// Writes up to `cap` of the legal moves of the current position into
// `out`, and returns how many there are.
int lc_moves(const lc *p, std::uint32_t *out, int cap) {
    const std::vector<Move> moves = p->pos.legal_moves();
    int written = 0;
    for (const Move &move : moves) {
        if (written < cap) {
            out[written++] = pack(move);
        }
    }
    return static_cast<int>(moves.size());
}

// The legal move that goes from square `from` to square `to`, promoting
// into piece `promotion` (0 when it doesn't promote), whichever of the
// types it is; -1 when there is none. Castling is asked for the way UCI
// writes it, by where the king ends up (e1g1, e1c1, e8g8, e8c8), since libchess keeps it as the king taking its own
// rook.
int lc_find(const lc *p, int from, int to, int promotion) {
    const std::vector<Move> moves = p->pos.legal_moves();
    const Side us = p->pos.turn();
    const bool kingside = (us == Side::White && from == 4 && to == 6) || (us == Side::Black && from == 60 && to == 62);
    const bool queenside = (us == Side::White && from == 4 && to == 2) || (us == Side::Black && from == 60 && to == 58);
    for (std::size_t index = 0; index < moves.size(); ++index) {
        const Move &move = moves[index];
        if (kingside && move.type() == MoveType::ksc) {
            return static_cast<int>(index);
        }
        if (queenside && move.type() == MoveType::qsc) {
            return static_cast<int>(index);
        }
        if (static_cast<int>(move.from()) == from && static_cast<int>(move.to()) == to &&
            static_cast<int>(move.promotion()) == (promotion ? promotion : static_cast<int>(Piece::None))) {
            return static_cast<int>(index);
        }
    }
    return -1;
}

// Plays the move lc_moves or lc_find picked out (its index among the legal
// moves: callers pass what they got, or -1 for none), when it is still one
// of them. 0 when played, -1 when it is not.
int lc_make(lc *p, int index) {
    if (index < 0) {
        return -1;
    }
    const std::vector<Move> moves = p->pos.legal_moves();
    if (static_cast<std::size_t>(index) >= moves.size()) {
        return -1;
    }
    p->pos.makemove(moves[static_cast<std::size_t>(index)]);
    return 0;
}

// Takes back the last move played. 0 when it did, -1 when there was none.
int lc_undo(lc *p) {
    if (p->pos.history().empty()) {
        return -1;
    }
    p->pos.undomove();
    return 0;
}

}  // extern "C"

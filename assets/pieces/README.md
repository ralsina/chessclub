# Piece sets

The board draws its pieces from a *set*: twelve PNG images named `wK`, `wQ`,
`wR`, `wB`, `wN`, `wP` and the same with `b` for black. One set is bundled
with the app; others can be added without rebuilding it.

- **The bundled set** is `PieceSet::BUNDLED` in `src/piece_set.cr`: a
  folder in `assets/pieces/` here. `tools/fetch-pieces.sh <set>` fetches a
  set from lichess as PNGs and writes `images.cr` next to them, the data
  file the app holds in its binary. To bundle another set, fetch it and
  change the constant and the `require` at the top of `src/piece_set.cr`.
- **Sets of your own** go in `~/.config/chessclub/pieces/<name>/` (or
  `$CHESSCLUB_PIECES_DIR/<name>/`), one folder per set. Any square PNG
  works, 160 pixels is a good size. Pick one with `--pieces <name>`;
  `--list-pieces` names the ones found.

## Where the sets come from

| Set | Author | Licence |
| --- | --- | --- |
| staunty | sadsnake1 | CC BY-NC-SA 4.0 (not for commercial use) |

All the sets lichess offers, with their authors and licences, are listed in
[COPYING.md](https://github.com/lichess-org/lila/blob/master/COPYING.md)
in the lichess-org/lila repository, which is where they are fetched from.

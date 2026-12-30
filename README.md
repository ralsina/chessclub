# Chessclub

A native desktop app for reviewing your chess games: the board, Stockfish's
opinion of every move, and a coach that talks with you about them.

![Reviewing a game](docs/review.png)

Built with Crystal on the CUI toolkit (vendored in `ext/`) — no web stack,
one window. The layout follows the window, from wide to tall-and-narrow:

![A narrow window](docs/narrow.png)

## What you get

- **Your games, no copy-paste** — it opens your latest games on chess.com or
  lichess to pick from (`--source`, chess.com by default; both public APIs,
  read-only, your username in the config), and takes any PGN by path or
  pasted into the import dialog. The list shows one card per game: its final
  position, opponent, result and colour, the opening, and your accuracy and
  blunders for the games the engine has already judged.
- **A built-in engine, no install** — analysis runs on Stockfish when it
  is there (`CHESSCLUB_STOCKFISH` or on the path), and otherwise on a
  small engine built into the app (a port of Adrien Regimbald's MIT
  faile), so a review works with nothing installed at all — weaker and
  slower than Stockfish, giving approximate verdicts and grades rather
  than identical ones.
- **Grading and accuracy, two named models** — move labels follow
  chess.com's published Expected Points loss bands (Brilliant, Great, Best,
  Excellent, Good, Miss, Inaccuracy, Mistake, Blunder — using a rating-free
  Elo expected-points logistic, since chess.com's own curve is private and
  rating-dependent) with the marks on the scoresheet. Per-move accuracy uses
  Lichess's published Win% logistic and published accuracy curve, averaged
  per player (and by colour and phase in Trends); chess.com's own accuracy
  (CAPS2) is a different, private model.
- **A cache that warms itself** — while the games list is open, the app
  quietly judges the latest 10 games in the background (paused whenever
  a review or the trends view needs the engine), so opening any of them
  later is instant. `--warmup=off` or the settings toggle stops it;
  `--preheat` does the same job unattended from the command line.
- **Your language** — the interface speaks English, Spanish, Portuguese,
  French and German (`--lang`, the `lang` setting, or the menu in the
  settings window); the coach answers in it too. Adding another is one
  dictionary in `src/lang.cr`.
- **The numbers around the board** — an evaluation bar, the engine's better
  move drawn as an arrow, captured material under the board, and for timed
  games the clock left after every move with a bar that drains with it.
- **Key moments** — the moves that decided the game, as chips under the
  move list: a click jumps to the move, and `N` and `P` walk from one to
  the next.
- **The evaluation picture** — under the move list, one bar per move:
  rising while White is better, sinking while Black is. A dot marks the
  moves that turned the game, and a click anywhere on the picture jumps
  to that move. It fills in as the engine judges, and is there at once
  for a game already cached.
- **A coach that explains instead of invents** — it is handed the engine's
  top moves *and the lines it expects after them*, what each move captured,
  checks and mates, and the verdict on the move you are looking at; it is
  told to only suggest moves from those lines, and to say so when the move
  it wants is not there. Step through the moves for its remarks, or ask it
  anything in the chat.

- **Revenge Mode** — the **Puzzles** button turns your own cached
  reviews into drills: a position where you blundered, and you must
  find the better move. Anything within half a pawn of the engine's
  choice solves it; a mark, then the coach, when you are stuck.
  **Play through…** turns a puzzle into a practice game from that
  position: replay from before your mistake, or fight back from after
  it, against an opponent whose target Elo defaults to the real
  opponent's rating from the game (or your typical rating when a header
  has none), with calibrated Elo-policy presets or full strength on offer. A goal
  (Convert, Outplay or Fight back — a draw counts for Fight back) comes
  from the position's baseline score; **End & score** finishes early to
  score both your key first move (same half-pawn tolerance) and the
  position, with a local summary at once and a short coach debrief when
  it lands. Redeeming a play-through marks the puzzle solved; **Back**
  returns to the same puzzle, and **Review this game** opens full review.
- **Practice games** — the **Practice** button on the games list starts
  a game against the engine: pick your colour and an opponent target
  strength (`~500` to `~2000` Elo or **Full strength**; it defaults to
  your own recent Elo from game headers when known, or `~1400`), move by
  clicking, undo a pair, resign, and watch the strength bar if you want
  it. Target-Elo opponents are chosen by an Elo-tuned policy over scored
  root moves (depth, temperature and blunder rate calibrated offline
  against Maia-3 `SelfElo` human-like anchors and Stockfish `UCI_Elo`
  anchors with `tools/calibrate_elo.cr`, mapped to Maia's rating scale)
  on the opponent engine only — game analysis and grades never use it.
  Ratings are approximate target Elo on that calibration scale, not a
  promise of chess.com or FIDE rating equivalence. When the game ends, the same
  coach review — with all its grading and comments — takes it from
  there. With a coach endpoint configured, short stateless coach notes
  on your moves appear in the coach's balloon above chat: local
  feedback and a Stockfish score show right away, and each note is
  cached by position FEN so a slow note never overwrites a newer
  position's balloon. The chat below is only for your questions — auto
  notes never occupy its queue or its history, and a question sent
  while an answer is still arriving is queued and sent next.
- **Trends over your last games** — the **Trends** button on the games
  list judges your last 5, 10 or 20 games (all classes or one) with the
  same engine and cache as a single review, and shows what they add up
  to: the score, accuracy by colour and by phase, blunders and mistakes,
  errors in time trouble against errors with time to spare, castling in
  the games you lost, how each opening treats you, and your worst
  moments — click one to open that game on that move. The coach then
  reads the same numbers and tells you what is working, what leaks
  again and again, and the one habit to drill, and answers questions
  about them.

![Picking one of your latest games](docs/picker.png)

Settings — your username, which site the games come from, and the
coach's endpoint — live in a gear in the header of the games list,
saved to the config file. `--no-coach` runs without the coach.

## Typefaces

The interface typesets itself with three embedded faces — **Inter** for
text, **Fraunces** for the app's name, **IBM Plex Mono** for the data
(scoresheet numbers, clocks, evaluations, dates). All three are under
the SIL Open Font License and ride inside the binary, so no font
installation is ever needed; the built-in fallbacks supply the chess
marks and arrows the latin subsets lack.

## Trends

![The trends view over the sample games](docs/trends.png)

The numbers need no coach and no network: they are computed from the
engine's verdicts on your own moves, so a batch of games that were
reviewed before is judged again in seconds. Games with fewer than six of
your moves count in the score and in the errors but stay out of the
accuracy averages; the time-pressure card only appears when most of the
games carry clocks.

The coach's reading is cached the same way the verdicts are — by model,
language, engine and the games — so opening the same batch again shows
it at once. `--trends-demo` opens the view over ten sample games, to
see it without fetching anything (`--no-coach` to skip the reading).

## The coach

Any OpenAI-compatible chat endpoint works — coach, summary and per-move
comments are ordinary `chat/completions` calls. With none configured,
everything else still works and the coach panel says it is off. There is
also a free option with no key at all: `--llm-provider jimmy` asks
chatjimmy.ai's unofficial browser chat (Llama 3.1 8B) — slow, ungraded and
it can vanish any day, but it is free.

`bin/proxy` is a small relay for a coach everyone can share without a
key of their own: it forwards `chat/completions` to z.ai with its own
key, forces the model (`glm-4.7-flash`, so trying the app costs no
quota from a bigger plan), caps answers (600 tokens for chat and
the summary, 8000 for the one long per-move-comments answer; see
`--help`), refuses requests that do not look like chess (so it is not a free chatbot), turns the model's hidden reasoning off so the cap
goes to the visible answer, and asks z.ai again while it answers
"overloaded". Run it where the key may live —

```sh
CHESSCLUB_PROXY_API_KEY=… bin/proxy            # 127.0.0.1:8080
```

The key also fits in `~/.config/chessclub/proxy-api-key` (keep it out
of the repository)). Behind a reverse proxy, run it with `--trust-proxy` so that each
client is rate-limited on its own address. Then point the app at it with `llm-provider: proxy`;
the address is the usual `llm-base-url`, and no model or key is needed:

```yaml
llm-provider: proxy
llm-base-url: http://127.0.0.1:8080/v1
```

Settings come from the command line, then `CHESSCLUB_*` environment
variables, then a YAML file, then the defaults; `--print-config` prints what
it settled on. The file lives at `~/.config/chessclub/config.yml`:

```yaml
user: ralsina
llm-base-url: https://api.z.ai/api/coding/paas/v4
llm-model: glm-5.3-flash
llm-api-key: your key here
```

## Building and running

You need Crystal ≥ 1.16.3, a C++ compiler (the vendored libchess builds
during compilation), and Stockfish where `CHESSCLUB_STOCKFISH` points or on
your `$PATH`.

```
shards install
shards build
./bin/chessclub            # your latest games, if `user` is set
                            # with no user anywhere: a welcome screen
                            # asks who you are and saves it
./bin/chessclub --demo     # the Immortal Game, ready to review
./bin/chessclub --preheat  # judge the latest 10 games now, unattended,
                           # so reviews and trends open from the cache
./bin/chessclub game.pgn   # a PGN file
```

Useful flags: `--user <name>` (whose games to open), `--source <site>`
(chesscom or lichess), `--depth <plies>` (how deep the engine looks; `0`
turns it off), `--engine <which>` (stockfish or the built-in faile, to
test the fallback without uninstalling anything), `--pieces <set>`,
`--width <points>` and `--height <points>`. The arrow keys step through the game. Piece sets beyond the
bundled Staunty go in `~/.config/chessclub/pieces/<name>/`.

## Development

```
make          # build, libchess perft, specs
make spec     # crystal spec
make lint     # ameba (locked bin/ameba, no edits)
make lint-fix # ameba --fix (autocorrect in place)
make test-c   # the libchess perft test
```

Pull requests and pushes to `main` run CI (ameba, specs on musl and
glibc, libchess perft, and full `shards build`). Every push also builds
binaries on GitHub Actions — a static musl Linux
build and a macOS one — as workflow artifacts; pushing a `v*` tag
publishes them as a release (re-running a tag release overwrites the
existing release's assets). The experimental Windows build can be run
manually from the Binaries workflow (`workflow_dispatch`). The account's plan has no arm runners,
so the Linux arm64 build is local: `tools/build-arm64.sh` compiles it
in an emulated Alpine container (slow but one-shot; needs docker with
`tonistiigi/binfmt --install arm64`) and drops it in `bin/`.

## License

MIT

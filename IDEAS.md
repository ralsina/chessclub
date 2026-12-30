# Feature Roadmap (`IDEAS.md`)

Suggested implementation order from foundational prerequisites through high-leverage differentiators and growth features. Effort estimates assume the current single-binary Crystal + CUI architecture.

---

## Phase 0 — Foundation (unlocks everything below)

### 1. ~~Pre-check `VerdictsCache` without spawning an engine~~ *(done 2026-12-28: `Window#start_analysis` checks `VerdictsCache` from `Trends::Identity` before `EngineBase.build`, and `fill_copy_buffer` reserves the NUL byte — `BUGS.md` #38 and #40)*
- **Why:** Currently `Window#start_analysis` constructs `EngineBase.build` just to read `engine.fingerprint` and immediately closes it on a cache hit. Once Trends analyzes 10–20 games in a batch, avoiding wasted Stockfish/Faile startups makes cached loads instant.
- **Touches:** `src/engine.cr`, `src/faile.cr`, `src/chessclub.cr`
- **Also:** Fix the exact-multiple NUL byte edge case in `fill_copy_buffer` (`>=` instead of `>`).

### 2. Split `src/chessclub.cr` into focused UI modules *(small refactor, big payoff)*
- **Why:** `src/chessclub.cr` is ~1,900 lines (`BUGS.md #17`). Extracting reusable pieces (`Header`, `CoachPanel`, `EvalBar`, `CoachFace`, `CapturedRow`, `ReviewWindow`) before adding Onboarding, Trends, and Puzzles avoids duplicating chat/header/board logic.
- **Touches:** `src/chessclub.cr` → e.g. `src/ui/`

---

## Phase 1 — Launch-Ready MVP (competitive product)

### 3. ~~Onboarding screen (replace `abort` on blank first run)~~ *(done)*
- **Why:** Resolves `BUGS.md #5` and eliminates first-run friction. A user who double-clicks the binary gets: pick Chess.com / Lichess + username, default to the free `proxy` coach, or click **Try the demo game** / **Import PGN**.
- **Touches:** `src/chessclub.cr`, `src/settings.cr`, `src/lang.cr`
- **Depends on:** #2 (reuses `SettingsScreen` / provider selector).

### 4. Harden and ship the public `bin/proxy` endpoint *(small)*
- **Why:** Zero-API-key onboarding is the single biggest conversion lever. Set the public relay as the default `proxy` endpoint in onboarding/settings.
- **Notes:** `--trust-proxy` and forced thinking-off are already done (`BUGS.md #18`, `#19`). Monitor `cap_for` padding (`#20`) and 429 rate-limit UX in the client.
- **Touches:** `src/proxy.cr`, `src/proxy_main.cr`, `src/llm.cr`

### 5. "Review my latest game" button / `--latest` flag *(tiny)*
- **Why:** Great daily habit loop for a native desktop app — finish a blitz game, Alt-Tab, one click into full review.
- **Touches:** `src/picker.cr`, `src/chessclub.cr`
- **2026-12-30 addition:** pair with manual refresh on the games list (`Ctrl+R` and a Refresh button) plus a subtle "new since you last looked" marker on newly arrived games. Background warmup already judges recent games, so the fresh review can open cached.

### 6. ~~Jump to Key Moments strip + hotkeys (`N` / `P`)~~ *(done 2026-12-27: a row of chips under the move list — the moves that decided the game, worst first; a click jumps to the move, `N` and `P` walk between them)*
- **Why:** Clickable chips for `!!`, `!`, `??`, `?`, `✗`, and biggest eval swings let players jump straight to the 3–5 moves that decided the game without clicking through 40+ moves.
- **Touches:** `src/chessclub.cr` (`ReviewWindow`), `src/engine.cr` (`Judgement`)

### 7. Windows build green in CI *(medium, external friction)*
- **Why:** Opens the app to the majority of desktop chess players (currently `continue-on-error: true` in `.github/workflows/binaries.yml`).
- **Touches:** `.github/workflows/binaries.yml`, build/toolchain config.

---

## Phase 2 — Core Differentiators (what sets Chessclub apart)

### 8. ~~Clickable Evaluation Graph~~ *(done 2026-12-26)*
- **Why:** Instant visual overview of the whole game's momentum. Click any spike to jump to that ply, with a subtle marker showing where time trouble began (from `%clk` data).
- **Touches:** `src/board.cr` or new `src/ui/eval_graph.cr`, `src/chessclub.cr`

### 9. ~~Clickable / Hover-Preview Moves in Coach Text~~ *(clickable done 2026-12-27: the moves the coach names are links to where they were played; hovering to preview the arrow is still open)*
- **Why:** When the coach writes `Be7`, `Qxg7+`, or `19... b5`, hovering draws an arrow on the board and clicking jumps to that ply (or starts a what-if preview). Bridges prose and board visualization — huge for 800–1600 Elo players.
- **Touches:** `src/llm.cr` / `src/ui/coach_panel.cr`, `src/board.cr` (`arrow_cache`), `src/rules.cr` (`San.find`)
- **Remaining piece (small–medium):** hover draws the move's arrow on the board through the existing `Board#arrow_cache` without changing position or cursor (a lightweight hover-hint field on `Window`/`Board`, cleared on mouse-out), reusing `San.find` for link resolution.

### 10. ~~Trends — Multi-Game History Analysis~~ *(done)*
- **Why:** Flagship differentiator — recurring habits across the last 5/10/20 games (phase accuracy, time-pressure error rate, uncastled losses, weak openings, clickable worst moments) synthesized by the coach from a compact local digest.
- **Full sketch:** See [TRENDS.md](file:///home/ralsina/devel/chessclub/TRENDS.md).
- **Depends on:** #1 (`VerdictsCache` fast path), #2 (reusable `CoachPanel`).

### 11. ~~Personal Blunder Puzzles ("Revenge Mode")~~ *(done)*
- **Why:** Turns every reviewed game — or every Trends batch — into a daily interactive drill: *"Find the better move you missed."* Zero extra engine cost since FEN + played move + `best` move are already in `VerdictsCache`. Add an optional on-demand coach hint.
- **Touches:** New `src/puzzles.cr`, `src/board.cr`, `src/cache.cr` (`VerdictsCache`)
- **Depends on:** #10 (for batch mode; single-game mode can ship even earlier).

---

## Phase 3 — Power-User Depth & Retention

### 12. Time-Management Coaching View *(small)*
- **Why:** Uses `%clk` timestamps `Pgn.parse` already collects to plot *time spent per move* vs *eval loss*, highlighting rushed blunders vs time burned on forced moves. Pairs naturally with Trends and the Eval Graph.
- **Touches:** `src/game.cr`, `src/trends.cr`, `src/ui/`

### 13. Annotated PGN Export *(small)*
- **Why:** Saves reviews persistently and makes Chessclub play nicely with human coaches, Lichess studies, and ChessBase. Export NAGs (`!!`, `!`, `?!`, `?`, `??`), `{coach comments}`, and `(what-if variations)`.
- **Touches:** `src/pgn.cr`, `src/game.cr`, `src/chessclub.cr`
- **2026-12-30 notes:** offer both **Save PGN…** (file path) and **Copy PGN** next to the existing copy-coach button; preserve `[%clk]` comments, fold NAGs and per-move coach comments in cleanly, and export what-if lines (#21) as real PGN `( ... )` variations under their fork move. Pure serialization, 100% deterministic and local.

### 14. Opening Repertoire / Leak Detector *(medium)*
- **Why:** A focused slice of Trends across 20–50 games grouped by ECO + color (`Black vs e4`, `White e4`). Flags lines where you repeatedly leave book worse than `-1.0` by move 10, with a button to jump to the recurring deviation and explore it with the coach.
- **Touches:** `src/trends.cr`, `src/openings.cr`
- **Depends on:** #10.
- **2026-12-30 addition:** alongside "open in review / coach" add **"Practise this position"** opening #20 play-out practice from the leak position against an #18 Elo-graded opponent, closing the loop *diagnose leak → drill line → play it out*.

### 15. Saved Games Notebook & Tags *(small–medium)*
- **Why:** Local bookmarking for instructive games (tags like `best-attack`, `endgame-miss`, custom notes), stored as plain YAML/JSON in `~/.local/share/chessclub/`.
- **Touches:** `src/cache.cr` / new `src/notebook.cr`, `src/picker.cr`

---

## Phase 4 — Organic Growth

### 16. Shareable Game Card PNG Export *(small–medium)*
- **Why:** Free word-of-mouth with zero server cost. Render a crisp single-image summary (board at the key turning point, accuracy badges, 2-line coach takeaway, Fraunces branding) ready to drop into Discord, Reddit, or WhatsApp.
- **Touches:** New `src/export_card.cr`, `assets/fonts/`, `src/piece_set.cr`

### 17. ~~Shared Worker Context Pool~~ *(done 2026-12-28: all worker tasks and engine pumps run on `Isolated` contexts returning threads to the shared pool on completion — no `Parallel` contexts left in `src/`; finishes `BUGS.md` #9)*
- **Why:** Finishes the remainder of `BUGS.md #9` by sharing/closing worker execution contexts cleanly across `Picker`, `Openings::Lookup`, `Coach`, `Engine`, and `FaileEngine`.
- **Touches:** `src/picker.cr`, `src/openings.cr`, `src/llm.cr`, `src/engine.cr`, `src/faile.cr`

---

## Phase 5 — Elo-Graded Strength & Next Feature Batch (brainstorm 2026-12-30)

Maintainer direction (2026-12-30): **most of the practice/drill/habit features below should wait for an Elo-graded engine (#18) first.** Numbers continue stable IDs above.

### 18. ~~Elo-graded opponent engine~~ *(done 2026-12-30; prerequisite for #20 now satisfied)*
- **Done:** `src/opponent_policy.cr` `OpponentPolicy` (Elo-interpolated depth ≤ 3, temperature and blunder rate over MultiPV root candidates), `multipv` parameter on `FaileEngine` and `EngineBase.build` (default 3 unchanged for analysis), `PracticeScreen` target-Elo selector (`~500` to `~2000` plus **Full strength**; defaults to the player's own median PGN Elo header clamped `500..2000` or `~1400`) wired via `choose_move` and opponent-only engine (`CANDIDATE_LINES = 6`). Parameters calibrated offline via `tools/calibrate_elo.cr` against Maia-3 `SelfElo` anchors and Stockfish `UCI_Elo` anchors and verified directly head-to-head (monotonic ladder wins, 500 band ties Maia 500 12–12, 2000 band 62.5% vs Stockfish 1320). Labels documented in README as approximate target Elo on the Maia-referenced calibration scale, never applied to analysis or `VerdictsCache`. Specs in `spec/opponent_policy_spec.cr`.
- **Why:** `PracticeScreen` strength today is just depth plus fixed pawn-wander (`WANDER = {Easy: 1.5, Club: 0.5, Full: 0.15}`, `src/practice.cr`). A player knows their own rating, not what "Club" means — and play-out, opening drills and custom-position practice all need a believable, repeatable opponent strength (including true beginner levels down to ~500).
- **Verified Stockfish floor (2026-12-30, `/usr/bin/stockfish` UCI banner):** `UCI_Elo` is `min 1320 max 3190` and `Skill Level` `min 0 max 20` — Stockfish's native limiter **cannot reach ~500 Elo**, and shallow depth alone still leaves strong 1-ply/quiescence tactics spotting free pieces far better than a beginner. Below ~1300 Elo needs a move-selection policy, not just UCI limiter options.
- **Design — Elo-parameterized opponent policy over scored root candidates** (works with both Stockfish and built-in `faile`):
  - **Candidates with scores:** request MultiPV root lines on the practice-only engine instance. Stockfish already supports MultiPV; `faile` computes all root `RootLine` scores every search and slices `.first(3)` in `build_evaluation` (`src/faile.cr:1382-1391`) — expose top-K via `multipv`/candidate-count parameter (default stays 3 for analysis).
  - **Hook at `PracticeScreen#choose_move`:** replace fixed `WANDER` thresholds with a policy parameterized by target Elo choosing among `evaluation.lines` — only on the opponent engine, never the review/analysis engine (`VerdictsCache` verdicts and `Review` grades stay full-strength; practice `release_engine` already separates instances).
  - **Low bands (~400–1300):** shallow fixed search depth per band (depth 1 for ~400–900 so multi-move tactics are genuinely unseen, depth 2–3 for ~1000–1250), temperature-softmax over centipawn loss (keeps moves plausible-looking rather than uniform random, which looks like a broken bot) plus Elo-scaled blunder/mate-in-1 acceptance probability. Tuned parameters per Elo band.
  - **High bands (~1320–2400+):** Stockfish native `UCI_LimitStrength` + `UCI_Elo` (`Engine` already sends `setoption`) or full-depth search, where native calibration is good.
  - **Measured calibration, not guessed numbers:** offline `tools/calibrate_elo.cr` runs round-robin matches against two external reference sets: Stockfish anchors (1320/1500/1700/1900 via `UCI_Elo`) for hard tactical strength, and **Maia-3** (`aur/maia3-git`, native UCI options `SelfElo`/`Elo`/`Temperature`/`TopP`, CPU `maia3-5m` preset) for human-like play and human-blunder style — checking both game outcomes and move-matching rate against Maia-3's human policy at each target Elo, and using Maia-3 distributions to fit temperature/blunder parameters. **License isolation:** Maia-3 is AGPL-3.0 + PyTorch while chessclub is MIT — Maia-3 is used **only** in offline `tools/` calibration scripts via UCI subprocess, never linked or bundled into the app. Report both Stockfish-anchor and Maia-scale results explicitly and label UI ratings as approximate target Elo on the documented reference scale (human pool Elo and engine Elo aren't the same currency, like the grading/accuracy disclosures).
- **Player-rating default (free tie-in with `200cbc4`):** we already read `WhiteElo`/`BlackElo` into `Game#white_elo`/`Summary#white_elo` — default practice opponent Elo to the player's own rating from recent games (e.g. median of recent Elo for their chosen colour), with an explicit Elo selector (bands or slider) and an optional "adaptive" mode nudging opponent Elo after decisive results. Label strength as e.g. `~1500` in practice header (keep `Difficulty` enum mapping or replace with Elo targets).
- **Touches:** `src/engine.cr`, `src/faile.cr`, `src/practice.cr`, `src/lang.cr` (+ settings if persisted in config).

### 19. Chunked, resumable per-move comments *(mostly done 2026-12-30: 16-ply chunks, cumulative incremental delivery, and capture-fact validation shipped; retrying only missing plies across separate review sessions still open)*
- **Status update:** Games longer than 16 plies now request 16-ply chunks in sequence, merging and delivering cumulative snapshots per chunk (`poll_comments`); factually inconsistent capture claims are rejected and retried (missing-only within each chunk). Partial sets are still never persisted to `AnalysisCache`.
- **Why:** The per-move comments batch asks for every ply in one reply capped at `max_tokens: 4096` with 3 retries of the *whole* game; on long games we see three consecutive "comments came to nothing" failures on stderr, and the balloon falls back to raw verdict text. Partial coverage also isn't cached by design (#47-era rule), which is right for cache quality but wasteful on near-complete replies.
- **What:** split the comments context into chunks of ~16 plies (each with its `COMMENTS_SYSTEM` and ownership tags, `max_tokens` scaled per chunk) and/or retry only missing plies; merge per-ply results into `best` and cache when `Coach.full_coverage?` holds after all chunks finish. Show arrived comments incrementally while later chunks run (`poll_comments` merges non-empty batches instead of replacing `@coach_comments` wholesale).
- **Touches:** `src/llm.cr` (`request_comments`, `poll_comments` merge semantics), `src/chessclub.cr` (`poll_coach` comment merging), specs with fake chunk servers.

### 20. Play-out / conversion practice from positions *(Revenge play-through merged 2026-12-30 via PR #1 with calibrated #18 policy; custom-FEN paste entry still open)*
- **Done (PR #1 merged + #18 policy integration):** "Play through…" from Revenge puzzles (Before/After mistake FENs without cursor mutation), Convert/Outplay/Fight-back goals, launcher options resolving to `target_elo` (`nil` = full strength) now played by calibrated `OpponentPolicy` (no interim depth/wander mapping left); position-keyed stateless coach notes in Practice balloon, separate coach eval engine, `CoachPanel` question queue, FEN-aware practice PGN and `Scoresheet` rows. **Still open from original sketch:** direct custom-FEN paste "Play from position" entry and launch button from opening leaks (#14).
- **Why:** Revenge Mode stops after one move, and Practice always starts from the initial board. Real improvement comes from *playing out* positions: converting your puzzle's winning advantage, or surviving/defending a position where you blundered.
- **What:** `PracticeScreen` entry mode taking a starting FEN (plus optional game context: opponent's intended line, initial eval) — goals like `"you are +3.2, convert it"` or `"down -2.5, fight for a draw"`; engine plays opponent side at target Elo (#18); opening play from position also works for custom FEN paste ("Play from position"). Uses existing Practice opponent chat, strength bar and full review handoff on game end; plays or captures can feed Revenge puzzles too.
- **Touches:** `src/practice.cr` (initial FEN / goal state), `src/puzzles.cr` and review view entry buttons, `src/trends.cr`/`src/trends_screen.cr` (leak launch via #14), `src/lang.cr`.

### 21. What-if compare & multiple named variations *(medium)*
- **Why:** What-if currently keeps a single `@branch` `Game` and a `branch_at` fork; there's no direct "my line vs game line" readout and starting another idea discards the first.
- **What:**
  - Comparison strip in the what-if panel: `Game: <SAN> (<score>) · Your try: <SAN> (<score>)` plus best-move delta from the fork, all from `BoardState` + verdicts/branch evals keyed by `position_key` (no stale-score fallback, same rule as `active_score`).
  - Keep 2–3 named branches per fork (`try 1`, `try 2` chips to switch or branch off a branch; drop branches cleanly when leaving review). Feeds real PGN `( ... )` variations in #13.
- **Touches:** `src/chessclub.cr` (branch state collection on `Window` — keep `BoardState` pure), `src/scoresheet.cr` if multi-branch rows are shown, `src/lang.cr`.

### 22. Keyboard SAN move entry *(small)*
- **Why:** Chess players type `Nf3` or `O-O` faster than they drag pieces, especially when trying what-if lines. `San.find(position, token)` already exists and validates against legal moves (`src/rules.cr`).
- **What:** a small move input (or hotkey focus, ignoring keys while chat input has focus — reuse `keys_active?` rule) that accepts SAN including `0-0`/`0-0-0` via `San.clean`/`San.find` on the current board position and plays it through the same path as board `click` (`begin_what_if` in review, normal move in practice), with brief inline feedback on an unparseable/illegal token.
- **Touches:** `src/chessclub.cr` (what-if/review input), `src/practice.cr` (optional practice field), `src/lang.cr`.

### 23. Spaced repetition & due-count badge in Puzzles *(small–medium)*
- **Why:** Revenge Mode currently draws puzzles from cached verdicts without scheduling, so players drill the same worst blunders randomly instead of revisiting what they failed.
- **What:** local `~/.local/share/chessclub/puzzles.yml` (or JSON) keyed by game/puzzle identity recording attempts, last result and next-due interval (wrong answer → short interval; solved cleanly → 1d/3d/7d/14d ladder). Prioritize due puzzles in Puzzles, and show a **"N due"** badge on the games-list Puzzles button (computed from existing cached verdicts + due file, no engine runs needed to count).
- **Touches:** new `src/puzzle_schedule.cr`, `src/puzzles.cr`, `src/picker.cr`, `src/lang.cr`.

### 24. Auto-step ("play through") review *(small)*
- **Why:** Reviewing blitz games you barely remember is much nicer with a hands-free playback of the game with glides and clocks.
- **What:** Play/Pause button in `draw_navigation` (plus Space hotkey via `react_to_keys` when chat input isn't focused) advancing one ply on a timer (`screen.request_wakeup` / frame time check) along main line or open what-if branch (reuse `step_forward` and stop at end, disabling Play at the end until rewind).
- **Touches:** `src/chessclub.cr` (`Window`), `src/lang.cr` for tooltip if translated.

### 25. Grounding gate on coach outputs *(medium — complements input grounding from `231e913`)*
- **Why:** Inputs to the coach are now strongly grounded (ownership tags, White-POV scores, legal top moves), but a model can still occasionally write an illegal or wrong-piece move in prose.
- **What:** after a reply arrives, extract candidate SAN-like tokens that match moves near the current position (`San.find` against `CoachContext`'s board position or `Game` at `@game.ply`, filtering common false positives like piece initials/English words by requiring SAN-shaped match or board move disambiguation); on clearly illegal suggested moves (especially a suggestion of a move not in legal moves), do one automatic corrective retry ("move X is illegal here; suggest only legal moves from the top list") or visibly badge the note. Keep chat history clean and never block offline/non-coach use.
- **Touches:** `src/llm.cr` (reply check + retry policy), `src/chessclub.cr` (pass position/legal moves into check), specs with fake endpoints.

### 26. Linux AppImage + `.desktop` launcher packaging *(small–medium, reach)*
- **Why:** `Binaries` already publishes static musl Linux and macOS binaries on `v*` tags (`README.md`); non-technical Linux players want one-click run without `crystal` or build tools.
- **What:** build an AppImage (or tar bundle with `.desktop` file + icon, and `.desktop` launcher integration) in a release/tag job or `tools/build-appimage.sh` script, keeping existing raw binary assets too. Windows CI green stays #7 (deferred separately).
- **Touches:** `.github/workflows/binaries.yml` (tag/release job or manual workflow), `tools/`, `assets/` icon.

### 27. Circadian blunder rate and win rate *(small–medium)*
- **Why:** Many club players suspect they blunder more late at night or play better at certain times of day, but Trends only shows overall aggregates and never breaks results down by time of day.
- **What:** a Circadian view in `TrendsScreen` (chart toggle alongside existing views) plotting win rate and blunder rate by local hour of day.
  - Pure bucketing function: take `Summary.end_time` converted into the player's local timezone (`Time.unix(end_time).in(Time::Location.local)` — note timezone changes/travel from the stored epoch vs. local offset if desired later), group into configurable bins (default 2-hour bins `0–2`, `2–4`, … `22–24` or per-hour 24 bars), compute win/draw/loss counts directly from `Summary#outcome_of(user)` (no engine needed) and blunder count per 100 moves or per game from cached verdicts (`Puzzles.fingerprints_known` + `VerdictsCache.load` + `Review.of`, matching how `Picker::Facts` computes blunders).
  - Show sample size `n` per bar and dim or mark bins below a minimum sample threshold (e.g. `< 10` games) so a 1-game 4 a.m. bucket never reads as a pattern; show overall baseline line for comparison. Filter by time class (`blitz` / `rapid` / `bullet` / all) since time-control mix skews late-night results.
  - Never run an engine batch for this view: compute only from already-cached verdicts on a background worker (like `Picker#ensure_facts`) and mark unjudged games as excluded from blunder rate while still counting them in win rate.
- **Touches:** `src/trends.cr` or new pure `src/circadian.cr` model + specs (timezone/bucketing, outcome and blunder aggregation, min-sample flagging, unjudged exclusion), `src/trends_screen.cr` (view toggle, bar chart via existing CUI bars/canvas, filter reuse), `src/lang.cr`.

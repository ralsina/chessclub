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

### 14. Opening Repertoire / Leak Detector *(medium)*
- **Why:** A focused slice of Trends across 20–50 games grouped by ECO + color (`Black vs e4`, `White e4`). Flags lines where you repeatedly leave book worse than `-1.0` by move 10, with a button to jump to the recurring deviation and explore it with the coach.
- **Touches:** `src/trends.cr`, `src/openings.cr`
- **Depends on:** #10.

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

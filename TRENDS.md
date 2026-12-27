# Trends: Multi-Game History Analysis (Design Sketch)

A sketch for analyzing a player's recent games (e.g., last 10–20) to surface **recurring habits** rather than one-off blunders — built directly on Chessclub's existing `Summary`, `Game`, `VerdictsCache`, `Review`, `Accuracy`, and `Coach` modules.

---

## 1. Product Goal

Chess.com and Lichess already show raw graphs (accuracy over time, opening win rates). What club players still lack is a coach that connects the dots across games:

> *"In 6 of your last 10 rapid games you were even or better out of the opening, then dropped ~300cp between moves 12–22 — mostly when under 2 minutes or before castling. Your Sicilian lines as Black scored 1/4 with early `??` blunders."*

Trends does this **deterministically first, conversationally second**:
1. Compute exact, verifiable metrics locally from cached/fresh engine verdicts.
2. Render the numbers immediately (no LLM required).
3. Feed a **compact structured digest** (not 10 full PGNs) to the coach for pattern synthesis and follow-up Q&A.

---

## 2. Core Pipeline

```mermaid
flowchart LR
    P["Picker (last N Summary)"] --> B["Batch Analyzer (reuse VerdictsCache)"]
    B --> S["Per-game GameStats (Review + Accuracy + clocks)"]
    S --> R["TrendReport (aggregates + key moments)"]
    R --> UI["Trends View (numbers + clickable examples)"]
    R --> C["Coach (compact digest -> narrative + chat)"]
```

### Why not pass 10 PGNs to the LLM?
- Blows up prompt tokens and risks tripping `bin/proxy`'s `MAX_PROMPT_CHARS` / output cap.
- Weak/small models (`glm-4.7-flash`, `llama3.1-8B`) hallucinate move numbers and invent patterns when asked to count across 10 raw PGNs.
- Local aggregation is exact, instant once verdicts are cached, and works even with `--no-coach`.

---

## 3. Data Model (`src/trends.cr`)

Reuse existing types wherever possible (`Summary`, `Game`, `Judgement`, `Label`, `Accuracy`).

### `GameStats` (one analyzed game)
Computed purely from `Summary`, `Game`, `Hash(Int32, Verdict)`, and `user`:

```crystal
record PhaseStats,
  moves : Int32,
  accuracy : Float64?,
  blunders : Int32,
  mistakes : Int32,
  inaccuracies : Int32,
  misses : Int32

record KeyMoment,
  game_index : Int32,
  game_url : String,
  opponent : String,
  played_at : String,
  ply : Int32,
  san : String,
  best_san : String?,
  label : Label,
  ep_loss : Float64,
  cp_loss : Float64,
  clock_left : Float64?,
  phase : Symbol # :opening | :middlegame | :endgame

record GameStats,
  summary : Summary,
  side : Side,                 # White or Black for `user`
  outcome : Symbol,            # :win | :loss | :draw
  time_class : String,
  opening : String?,           # game.opening_label (or ECO fallback)
  moves : Int32,               # player's own move count
  accuracy : Float64?,
  opponent_accuracy : Float64?,
  opening_phase : PhaseStats,
  middlegame : PhaseStats,
  endgame : PhaseStats,
  label_counts : Hash(Label, Int32),
  avg_ep_loss : Float64,
  time_trouble_blunders : Int32,
  time_trouble_moves : Int32,
  castled_ply : Int32?,        # nil if never castled
  worst_moments : Array(KeyMoment) # top 2-3 worst moves by ep_loss
```

### Phase heuristic (simple & transparent)
Use **ply + non-pawn material** (no extra library needed):
- **Opening:** `ply <= 20` (first 10 full moves), unless queens are already off and total non-pawn material ≤ 24.
- **Endgame:** total non-pawn material on the board (both sides, excluding kings) ≤ 26 (roughly Q+R or 2R+minor per side), or queens off and ≤ 18.
- **Middlegame:** everything else.

### Time-trouble heuristic (using `%clk` data `Pgn.parse` already collects)
Only counted when `game.clocks` has values for the player's moves:
- Define `initial_time` from `TimeControl` (note: fix `BUGS.md #11` first so `"600"` and `"180"` parse cleanly).
- A move is in **time trouble** if `clock_left <= {initial_time * 0.10, 30.0}.max` (or absolute `< 15.0s` for bullet).
- Track `time_trouble_blunders` (blunders + mistakes + misses under pressure) vs total `time_trouble_moves` so the coach can tell *"blunders under pressure"* apart from *"blunders with plenty of time"*.

### `TrendReport` (across N games)
```crystal
record OpeningBucket,
  label : String,
  games : Int32,
  wins : Int32,
  draws : Int32,
  losses : Int32,
  avg_accuracy : Float64?,
  blunders : Int32

record TrendReport,
  user : String,
  games : Array(GameStats),
  wins : Int32,
  draws : Int32,
  losses : Int32,
  avg_accuracy : Float64?,
  white_accuracy : Float64?,
  black_accuracy : Float64?,
  phase_totals : Hash(Symbol, PhaseStats),
  label_totals : Hash(Label, Int32),
  openings : Array(OpeningBucket), # grouped by ECO prefix or opening name
  time_trouble_rate : Float64?,    # (mistakes+blunders in TT) / TT moves
  calm_mistake_rate : Float64?,    # (mistakes+blunders outside TT) / non-TT moves
  uncastled_losses : Int32,        # losses where player never castled in >24 plies
  worst_moments : Array(KeyMoment) # top ~10 across the whole batch
```

---

## 4. Batch Analysis & Caching

### Reuse `VerdictsCache` first
Before running any engine:
- For each selected `Summary`, load `Game.load(summary.pgn)` and compute `VerdictsCache.key(fingerprint, depth, game)`.
- **Avoid spawning Stockfish just for the fingerprint** (compute `Stockfish` fingerprint from `Engine.locate` + file stat, or `"faile-builtin-v1"` directly). Only start the engine if at least one game misses the cache.
- Run missing games **sequentially** on a single engine instance (reusing one process avoids repeated Stockfish startup).

### Progress & `faile` time budget
- Default batch size: **last 10 games** (option to pick 5 / 10 / 20, or filter by `time_class`).
- Show progressive UI: *"Analyzing game 4 of 10 (6 cached) — move 18/34"*. Allow **Cancel** or reviewing already-finished games.
- **Engine depth defaults for Trends:**
  - With Stockfish: depth `10–12` (10 games × ~3–6s ≈ 30–60s first time; instant after caching).
  - With built-in `faile`: cap batch to e.g. `0.4s/pos` or depth `6`, or warn clearly when >2 games are uncached so a user doesn't stare at a spinner for 10+ minutes.

### New `TrendsCache` (in `src/cache.cr`)
Cache the coach's narrative (and optionally the computed `TrendReport`) so re-opening Trends costs zero API calls:
- **Key:** SHA-256 of `version | model | base_url | lang | engine_fingerprint | depth | sorted_game_verdict_keys`
- Storing `sorted_game_verdict_keys` automatically invalidates the report as soon as the player finishes a new game or changes the depth/filter.

---

## 5. Coach Prompt Design

Keep the digest under **~3,500 chars** so it stays tight, cheap, and well inside `bin/proxy`'s normal prompt path (or explicitly give Trends its own modest output cap, e.g. `900` tokens).

### Example digest handed to `Coach`
```text
Trends for @ralsina across 10 recent games (2026-12-10 to 2026-12-25)
Time classes: 8 blitz, 2 rapid. Engine: stockfish depth 12.
Overall: 4W / 1D / 5L | avg accuracy 74.2% (White: 78.9%, Black: 69.5%)
Errors (player only): 9 blunders, 18 mistakes, 11 misses, 22 inaccuracies
By phase:
- Opening (<=10 moves): 86.4% acc, 1 blunder, 2 mistakes
- Middlegame: 68.1% acc, 6 blunders, 13 mistakes, 8 misses
- Endgame: 77.5% acc, 2 blunders, 3 mistakes, 3 misses
Time trouble (<10% clock): 6 errors in 41 moves (14.6%) vs 21 errors in 268 calm moves (7.8%)
Castling: never castled in 3 of 5 losses (games lasting >12 moves).
Openings:
- Black vs e4 (Sicilian, 3 games): 0W-0D-3L, 64.0% acc, 4 blunders
- White e4 (Italian/Ruy, 4 games): 3W-0D-1L, 81.2% acc
- Black vs d4 (QGD, 2 games): 1W-1D-0L, 77.0% acc
Worst moments:
1. 2026-12-24 vs kikataka (Black, move 14, Nf6->?? Qxg7, -4.8, best: Be7, middlegame, 0:42 left)
2. 2026-12-22 vs AdCharlie (Black, move 19, b5->?? Bxf7+, -6.1, best: O-O, middlegame, 1:15 left)
...
```

### System prompt rules
- Refer **only** to statistics, openings, games, and moves present in the digest.
- Output 3 short sections: **What's working**, **Top 2–3 recurring leaks**, and **One concrete habit to drill next**.
- Cite specific examples from `Worst moments` (opponent + move) rather than generic chess advice.
- Keep it conversational — the player can follow up in the same chat panel (e.g. *"Why do I keep losing with Black vs e4?"* or *"Which game should I review first?"*).
- Honor `Lang.coach_instruction` like single-game reviews.

---

## 6. UI Sketch

### Entry point
- In [picker.cr](file:///home/ralsina/devel/chessclub/src/picker.cr): add a **Trends** button beside **Import…** in the `Latest games` header bar (plus a quick count selector `5 / 10 / 20`).

### Layout (reusing `Cui::Frame` widgets and responsive style)
- **Header:** back chevron to Picker, Fraunces title (`Trends · @user`), time-class filter / game count menu, engine depth badge.
- **Left / main column (data, works with `--no-coach`):**
  - Summary strip: `W / D / L`, average accuracy, White vs Black accuracy.
  - Phase breakdown cards: Opening / Middlegame / Endgame (accuracy bar + blunder/mistake counts).
  - Time pressure card: error rate in time trouble vs calm play (hidden if no `%clk` data).
  - Openings table: ECO/name, games, W-D-L, avg accuracy.
  - **Recurring / Worst moments list:** clickable rows — clicking jumps straight into the single-game `Window` **positioned at that exact ply** (reusing the cached verdicts so it opens instantaneously!).
- **Right column (coach):**
  - Same `CoachFace` + summary + interactive chat panel as game review.

---

## 7. Edge Cases & Prerequisites

- **Custom `[FEN]` games:** fix `BUGS.md #10` (`Review.mover_of`) so Black-to-move starting positions attribute errors to the right player.
- **Time-control parsing:** fix `BUGS.md #11` (`"600"`, `"180"`, `"-"`) so time-trouble thresholds use real base times instead of falling back to the first clock comment.
- **Incomplete or very short games:** exclude games with `< 6` player moves (aborts/early resignations) from phase accuracy averages, or weight averages by move count rather than unweighted game mean.
- **Missing `%clk` headers:** skip time-trouble stats gracefully when fewer than half the games record clocks.
- **Mixed time classes:** bullet accuracy behaves very differently from rapid; default filter to *"All"* with a badge showing the mix, and offer a one-click filter (`bullet` / `blitz` / `rapid` / `classical`) so users don't compare apples and oranges.
- **`bin/proxy` interaction:** decide whether Trends uses `DEFAULT_MAX_TOKENS` (600) or a slightly larger cap (~900–1200) for the initial report. Since the digest is structured and short (~3.5k chars), `600` tokens (~450 words) is actually tight and crisp — likely enough for the opening report without touching `cap_for`.
- **Decompose `src/chessclub.cr` first** (`BUGS.md #17`): extracting shared `CoachPanel` / header / navigation widgets avoids duplicating the chat UI between `Window` and `TrendsScreen`.

---

## 8. Suggested Rollout

1. **MVP (`src/trends.cr` + `spec/trends_spec.cr`):**
   - Implement `GameStats`, `TrendReport`, phase + time-trouble computation, and pure-Crystal unit tests using fixture PGNs + synthetic verdicts.
   - Refactor `VerdictsCache.key` lookup so `start_analysis` doesn't spawn an engine on cache hits.
2. **Trends screen + batch runner:**
   - Wire into `Shell` and `Picker` with progressive loading, cancel button, and clickable worst-moment rows that open the game at `ply`.
   - Ship working with `--no-coach` first (data alone is immediately useful).
3. **Coach synthesis + `TrendsCache`:**
   - Add `TrendsContext.digest(report)` and cache the generated report keyed by `model | base_url | lang | fingerprint | depth | game_keys`.
   - Add follow-up chat reuse from `Coach`.
4. **Stretch ideas:**
   - **Color / time-class filters** and trend delta (*"this 10 vs previous 10"*).
   - **Personal puzzle drill:** replay your own top 10 blunders/misses from the batch as "find the better move" right on the board (zero extra engine work — you already have the cached `best` move and position!).
   - **Opening repertoire health:** surface specific ECO lines with ≥3 games and sub-40% score.

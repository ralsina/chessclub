# Known Bugs & Issues

Audit snapshot as of `df5021d` (`crystal spec`: 203/203 passing, `bin/test-c`: OK, `bin/ameba`: 78 files inspected, 0 failures).

## Status

Also fixed after pass 4 (2026-12-28): **#31, #33, #34, #35, #37, #38, #39, #40** — moved to `Fixed (archive)` below. Verified with `crystal spec` (213/213 passing) and `bin/ameba` (79 files, 0 failures).

Fourth pass, 2026-12-28. Reconciled the tracker with the tree and filed eleven new issues (#31–#41) from a code review. Every item below was checked against the current source, not copied forward from an older status note.

**Item numbers are stable IDs** and are never reused, so cross-references such as `IDEAS.md`'s pointers to `BUGS.md` #9, #17, #18, #19 and #20 keep resolving. Fixed items move to `## Fixed (archive)` at the bottom with a short note on what fixed them and where that was verified.

- **Open — High:** none.
- **Open — Medium:** #9 (worker contexts never shut down — remainder deferred), #10 (partly fixed: scoresheet still puts Black's moves under White for FEN games), #32 (`apply_settings` leaves `Picker` with stale piece set and depth), #36 (grading and accuracy curves disagree and overclaim).
- **Open — Low / Cleanup:** #17 (`src/chessclub.cr` monolith — deferred), #20 (proxy long-cap padding — accepted for now), #41 (time-class labels and Lichess bare controls).
- **Not a bug / left as found on purpose:** #13 (depth 0 reachable outside the depth menu); the `sleep` in `Engine#stop_searching` (`src/engine.cr:221`, maintainer: intentional move pacing).
- **Fixed and verified in this pass:** #1, #2, #3, #4, #5, #6, #7, #8, #11, #12, #14, #15, #16, #18, #19, and #21–#30 (including #27, previously marked only partly fixed: both reported problems are now addressed). #4's `IndexError` crash is gone; the one-byte NUL truncation that remained at exact capacity is tracked separately as #40.

Earlier passes (condensed from the previous header):

- **Pass 2 (2026-12-26):** fixed #1, #2, #4, #5, #6, #7, #8, #10 (engine/coach side), #11, #12, #14, #15, #16, #18, #19 and the picker re-fetch half of #9 (which introduced #32).
- **Pass 3 (2026-12-27):** fixed the practice bugs #21–#30 and the game-grid/coach-move-list/accuracy refit work of that pass; #21–#30 were annotated inline, which pass 4 moved into the archive.

---

## High

*None open.*

---

## Medium

### 9. Worker execution contexts are never shut down on navigation *(partly fixed 2026-12-26: picker re-fetch; context shutdown still open)*
- **Where:**
  - `src/engine.cr:183` (`@pump_context`, a 1-thread `Parallel` context never shut down in `Engine#close`, `src/engine.cr:241-257`).
  - `src/faile.cr:358` (`@worker`, not shut down in `FaileEngine#close`, `src/faile.cr:399-402`).
  - `src/llm.cr:129` (`Coach`'s `@worker` — `Coach` has no `close` method at all).
  - `src/openings.cr:84` (`Openings::Lookup` has no `close` either; `Window#close` at `src/chessclub.cr:938-943` never touches `@openings`).
  - `src/picker.cr:101` (`Picker`'s `@worker`, left running whenever `@picker` is replaced).
  - `Coach` instances dropped without closing their worker context: `TrendsScreen#restart` replaces `@coach` with a fresh `Coach.new` on every count/time-class change (`src/trends_screen.cr:120-131`, line 131; filter callers at lines 230–247), and `PuzzlesScreen#goto_puzzle` sets `@coach = nil` (`src/puzzles.cr:335`) while a new `Coach` is created lazily on the next hint (`src/puzzles.cr:316`). `PracticeScreen` also lazily creates `Openings::Lookup` and `Coach` (`src/practice.cr:539, 737`) and closes neither in `close`.
- **Problem:** Every constructor above allocates a `Fiber::ExecutionContext::Parallel`, which spawns real OS threads, and nothing in the repo ever calls `shutdown` on a context. Verified 2026-12-28: creating and then `close`-ing 5 `Engine` instances moves `/proc/self/status` `Threads:` from **13 to 18** and leaves it at 18. `Coach` churn is worse because whole `Coach` objects are discarded without closing: stepping past 20 hinted puzzles can leak ~20 coach worker threads, and toggling the Trends filter back and forth does the same. Opening and closing 20 games also leaves 20 `Openings::Lookup` contexts alive (plus an engine pump context per engine opened and not shut down).
  The picker re-fetch half of the original report **is** fixed (`apply_settings` only rebuilds `Picker` when `user` or `source` changes, `src/chessclub.cr:700, 711`), but guarding on only those two fields without updating the other fields introduced #32.
- **Fix:**
  - Share a small pool of `Parallel` contexts instead of allocating one per screen object (e.g. one shared HTTP context for `Coach` / `Openings::Lookup` / `Picker` requests, owned for the app's lifetime). That single change removes most context leaks without needing per-request thread teardown.
  - For per-object contexts that remain (`Engine` pump, `FaileEngine` worker), call `@context.shutdown` after the pump/worker has exited in `close` (note `Fiber::ExecutionContext::Parallel#shutdown` closes the queues and joins worker threads — verify pump fiber has finished reading EOF first so `shutdown` doesn't block).
  - Stop constructing throwaway `Coach`s in `TrendsScreen#restart` and `PuzzlesScreen#goto_puzzle`: reuse one `Coach` and reset its conversation (`messages`, `turns`, `comments` state), or give `Coach` a `close` and call it before dropping. Finishes `IDEAS.md` Phase 4 #17. Heap retention from `Engine` `at_exit` is separate and smaller to fix — see #33.

### 10. Scoresheet still assumes White moves first for FEN games *(partly fixed)*
- **Where:** `Window#draw_moves` (`src/chessclub.cr:1796-1871`: `"White"` / `"Black"` headers at line 1804, `game_rows` at line 1822, row label and ply pairing at lines 1825–1828); `Window#moves_offset_for` (`src/chessclub.cr:1004-1008`).
- **Problem:** The engine and coach attribution half of the original report **is fixed**: `Game#white_moves_first?` (`src/game.cr:135-137`) is used by `Review.mover_of` in `Review.of` (`src/engine.cr:497`), `Accuracy.game` (`src/engine.cr:661`), `CoachContext` (`src/llm.cr:523, 588, 754, 787`) and captured-material logic (`src/chessclub.cr:1233`). But `Window#draw_moves` still hardcodes the `"White"` and `"Black"` headers, places `[index * 2 + 1, index * 2 + 2]` in them, and labels every row `"#{index + 1}."`.
  For a PGN starting from a `[FEN "... b ..."]` position (Black to move), ply 1 is **Black's** move and is drawn in the **White** column — every move in the scoresheet is attributed to the wrong player, contradicting `Review` grades and the coach's move labels on the same screen. Row count, row pairing and `moves_offset_for`'s `ply // 2` scroll math all assume ply 1 belongs in the first (White) slot of a pair.
- **Fix:** Build scoresheet rows from `@game.white_moves_first?` (and the FEN full-move number when present, e.g. move `n` when `[FEN ... 0 n]` starts mid-game): when Black moves first, the opening row has an empty White cell, label `n...`, and ply 1 in the Black cell; subsequent rows pair `(Black, White)` with the matching move numbers. Make `moves_offset_for` compute the row index from that same mapping. Add a spec exercising `Window` scoresheet row construction for a Black-to-move FEN (extract the row-mapping helper to a pure function so a spec can test it without drawing a window).

### 32. Saving settings without changing user/source leaves `Picker` with the old piece set and old depth
- **Where:** `Shell#apply_settings` (`src/chessclub.cr:696-721`, `list_moved` at line 700 and `if list_moved` at line 711); `Picker` stores `@pieces` and `@depth` (`src/picker.cr:69-70, 99-100`) and uses them at `src/picker.cr:392` (`made.piece_set = @pieces` for card board images) and `src/picker.cr:161` (`Facts.of(game, @user, @fingerprints, @depth)` for card accuracy/blunders). `Shell#drive_picker` passes the new `@pieces` and `@depth` to `Window` (`src/chessclub.cr:614`).
- **Problem:** `list_moved` (`values.user != @user || values.source != @source`) guards rebuilding `@picker`, but `Picker` also depends on `@pieces` and `@depth`:
  - **Change only the piece set and Save:** `@pieces` becomes a new `PieceSet` (`src/chessclub.cr:706`), while `@picker` keeps drawing its cards with the old `PieceSet`. The list cards and the review window opened from them show different piece sets until user or source changes (or restart).
  - **Change only the depth and Save:** `@picker` keeps reading cached verdicts at the old depth for its card badges (`src/picker.cr:161`), so cards show old-depth grades or none. A running `@preheat` batch (built with the old depth at `src/chessclub.cr:652`) is also only cancelled inside `if list_moved`, so background warm-up keeps spending CPU judging games at the depth the user just changed away from.
  - **Every Save reopens `PieceSet` even when unchanged:** `PieceSet.open` calls `new` every time (`src/piece_set.cr:49-52`, never memoized), so `@pieces` is replaced on every Save. Textures already uploaded on a discarded `PieceSet` (`src/piece_set.cr:63` caches `LibCui.image_load_scaled` results in `@textures`) are never freed with `LibCui.image_destroy`, so saves leak GPU textures into CUI's image list whenever old `PieceSet` instances stop being referenced.
- **Fix:** Capture `pieces_changed = values.pieces_name != @pieces_name` and `depth_changed = values.depth != @depth` **before** mutating `@pieces_name` and `@depth`. Only call `PieceSet.open` when `pieces_changed` (and destroy the old set's textures with `LibCui.image_destroy`, or cache one `PieceSet` per set name so instances are shared). Rebuild `@picker` — or update `Picker`'s `@pieces`/`@depth` and refresh its `Facts` — when `list_moved || pieces_changed || depth_changed`, and cancel/restart `@preheat` when `depth_changed` as well.

### 36. Grading and accuracy use two different probability curves, and accuracy / fallback docs overclaim
- **Where:** `Score#expected` (`src/engine.cr:33-40`); `Review.classify` (`src/engine.cr:521-557`); `Accuracy` (`src/engine.cr:597-650`, header comment at lines 601–610); `spec/engine_spec.cr:151-152`; `README.md:21-25`; cache-version comments referring to refits (`src/cache.cr:18-19, 139`).
- **Problem:**
  - **Two curves for one idea.** `Score#expected` (used by `Review.judge` for `ep_loss`) is the Elo expected-score logistic `1 / (1 + 10 ** (-cp / 400.0))` and its comment calls it "the scale chess.com grades moves on". `Accuracy.win_percent` uses a different logistic, `100 / (1 + exp(-0.00368208 * cp))` (`src/engine.cr:632`). Elo expected score is not win probability (+300 cp is 0.85 by Elo formula vs ~0.75 by win%), so the move labels (`Review`) and the accuracy score (`Accuracy`) measure different quantities.
  - **Harsh, ad-hoc accuracy curve.** `Accuracy.move` (`src/engine.cr:639-648`) combines `lost**0.7` (pawns) and `win% drop` (0–100) in one exponent (`PAWN_WEIGHT = 0.05`, `PAWN_POWER = 0.7`, `WIN_WEIGHT = 0.11`). Losing one pawn from equality (`0` → `-100` cp) scores **35.0 accuracy**, asserted in `spec/engine_spec.cr:152`. For comparison, the commonly published reverse-engineered chess.com win%-drop curve (`~103.17 * exp(-0.04354 * drop) - 0.46`) gives ~69 accuracy for the corresponding ~9-point win% drop.
  - **Comments contradict each other.** `Accuracy`'s header says it "lands within a fraction of a point of [chess.com's model] on ordinary games" (`src/engine.cr:601-602`), then states 10 lines later that the constants were fitted on **four games of one player** with **RMSE 6.7 points, worst 16** (`src/engine.cr:609-610`). 6.7 RMSE and 16 worst error is not "a fraction of a point", and 3 nonlinear constants fitted to 4 observations will overfit.
  - **README overpromises the fallback engine.** `README.md:25` claims Faile is "a touch weaker and slower, same verdicts, same accuracy". An engine several hundred Elo weaker searching shallower cannot return the same verdicts on positions where Stockfish sees deeper tactics; moves Stockfish grades as blunders get graded as fine by Faile.
- **Fix:**
  - Unify on one win-probability function (e.g. `Accuracy.win_percent` / its 0..1 form) for both `Review.judge`'s expected-points loss and `Accuracy`.
  - Either use published win%-drop accuracy coefficients (if chess.com parity is the goal) or label accuracy explicitly as Chessclub's own curve and calibrate on a large multi-game, multi-player sample rather than four games. Update `spec/engine_spec.cr:152` and the cache `VERSION`s when the curve changes (bumping the cache version is already the established pattern).
  - Rewrite the `Accuracy` header comment to state the real fit and error, and change README to say Faile is a built-in fallback whose verdicts approximate rather than match Stockfish's.

---

## Low / Cleanup

### 17. Monolith growth in `src/chessclub.cr` *(size updated; refactor still deferred)*
- **Where:** `src/chessclub.cr` — now **2,091** lines: `Layout` (lines 122–181), `EvalBar` (405–458), `PieceMark` (460–493), `Shell` (495–724), `CoachFace` (726–770), `CapturedRow` (772–834), `Window` (836–2091, ~1,255 lines). `USAGE` is lines 29–97 and CLI helpers lines 188–404.
- **Problem:** Earlier notes cited 1,811 (here) and ~1,900 (`IDEAS.md` Phase 0 #2) lines; it has kept growing while deferred. Some extractions did happen (`CoachPanel`, `TrendsScreen`, `EvalGraph` live in their own files now), but `Window` still combines analysis orchestration, what-if branch engine lifecycle and scoresheet rows, coach polling/caching, move-mark rendering and clock formatting in one class. (`IDEAS.md` Phase 0 #2.)
- **Fix:** Extract in small pieces that each have their own tests: what-if branch state + engine (`src/what_if.cr`), pure scoresheet row/cell view models (`src/scoresheet.cr`, which also gives #10 a testable seam), `Layout` (`src/layout.cr`), then move `Window` and `Shell` into `src/review_window.cr` and `src/shell.cr` leaving `src/chessclub.cr` for `USAGE`, config resolution and `run`.

### 20. Long-prompt token cap can be unlocked by padding *(accepted for now)*
- **Where:** `Proxy::Handler#cap_for` (`src/proxy.cr:191-194`); size limits in `chess?` (`src/proxy.cr:167-178`) and `MAX_PROMPT_CHARS = 80_000` (`src/proxy.cr:41`).
- **Problem:** `cap_for` grants `max_tokens_long` (8,000) whenever `payload["messages"]?.to_json.size > long_prompt_chars` (6,000). A short prompt padded past 6,000 characters with chess-looking text unlocks the 8,000-token cap. The `chess?` filter (`about_chess?`, `src/proxy.cr:180-185`) is also only a soft regex guard: a FEN match, two SAN-shaped tokens, or two chess words pass. Accepted for now by the maintainer as low risk for a small beta.
- **Fix:** If abuse appears, key `max_tokens_long` to the actual per-move-comments request shape (presence of `Coach::COMMENTS_QUESTION` or the ply-listing format, not just character count), tighten `cap_for` for other prompts, and note that rate limiting per IP (`DEFAULT_RATE_PER_MIN = 30`, `src/proxy.cr:18`) is the harder cost control.

### 41. Time-class labels disagree with chess.com on 10-minute games, and Lichess misses bare controls
- **Where:** `TimeClass.of` (`src/summary.cr:44-55`); `Game#time_control_label` (`src/game.cr:176-186`); `Chesscom` `Summary` construction (`src/chesscom.cr:64`); `Lichess.time_class_of` (`src/lichess.cr:105-115`).
- **Problem:** (Reconciles the unnumbered "Left as found" footnote that used to sit at the bottom of this file — now tracked with a number and current lines.)
  - **Class mismatch on 600s controls.** `TimeClass.of` calls anything with estimated total `< 780` seconds `blitz`, so `TimeClass.of(600, 0)` is `"blitz"`. Chess.com's API calls a 600-second control `"rapid"`, and `Chesscom` uses the API's `time_class` directly (`src/chesscom.cr:64`). So one 10+0 chess.com game has `Summary#time_class == "rapid"` (grouped under rapid in Trends and the picker filter) while its review header badge prints `"10+0 blitz"` via `Game#time_control_label` (`src/game.cr:180`). Lichess `Summary` uses `TimeClass.of` (`src/lichess.cr:111`), so 10+0 lichess games are filed under `blitz` too.
  - **Bare integer controls on Lichess.** `Lichess.time_class_of` matches only `/^(\d+)\+(\d+)$/` (`src/lichess.cr:110`), returning `"?"` for a bare `"600"` header even though `Game#time_control_label` accepts bare seconds (`src/game.cr:176`).
- **Fix:** Pick one source of truth for a game's class: where `Summary#time_class` is known, pass it (or the source's `time_class`) into the review label instead of recomputing with different thresholds; if computing from `TimeControl` everywhere, use boundaries that match the site(s) intentionally and document them. Make `Lichess.time_class_of` accept `/^(\d+)(?:\+(\d+))?$/` with increment defaulting to 0. Add specs for `"600"`, `"600+0"` and `"300+2"` covering both `Game#time_control_label` and `Summary#time_class`.

---

## Not a bug / left as found on purpose

- **#13. Unreachable `"engine off"` option in the depth menu** — *not a bug (maintainer decision from pass 3, confirmed still applicable):* depth `0` is reachable via `--depth 0`, the YAML config file, and the settings screen depth input (`src/settings.cr:228-231` clamps to `0..20`). `DEPTHS` (`src/chessclub.cr:186`) is the menu's depth presets only, and `draw_engine_badge` (`src/chessclub.cr:1633`) labels the button `"engine off"` whenever `@depth` is 0. (Kept ID #13 for reference.)
- **`Engine#stop_searching` sleep placement** — `src/engine.cr:214-224` (line 221: `sleep 5.milliseconds unless @searching.get`): raised in review as a suspected inverted `if`/`unless`; maintainer stated it is intentional because moves were too fast. Left as found by maintainer decision. (Separate, unaffected pacing mechanism for engine moves in practice: `MOVE_DELAY = 0.5.seconds` holding `@held`, `src/practice.cr:38, 430`.)

---

## Fixed (archive)

Verified against the tree on 2026-12-28 unless an older fix commit is named. Original IDs preserved.

### High (fixed)

- **#31. Engine death mid-run raises unrescued `Engine::Error`** — **Fixed 2026-12-28.** `Analyst` now has `error : String?` and catches `Engine::Error` in both `start` and `poll`, closing the engine and finishing the run (`src/engine.cr`). `Window` routes analysis errors through `fail_analysis` (`src/chessclub.cr`); `Trends::Batch#poll` and `#step` record `analyst.error` into `@note` and call `finish` so background warm-up and `--preheat` exit cleanly (`Preheat.run` returns 1) (`src/trends.cr`). What-if `evaluate`/`poll`, puzzle `attempt`/`drive_attempt` and practice `drive_bar`/`update_bar` rescue `Engine::Error` and reset thinking/branch/bar state. Specs in `spec/engine_spec.cr` and `spec/trends_spec.cr`.

- **#1. Settings "back" button does nothing** — **Fixed.** The header back chevron sets `back = true` and `frame` returns `:back` (`src/settings.cr:86, 177`).
- **#2. Saving settings crashes on non-string YAML values** — **Fixed.** `require "yaml"` is explicit (`src/settings.cr:1`), and `SettingsScreen.save_config` merges `Hash(String, YAML::Any)` keeping existing non-string `YAML::Any` values untouched (`src/settings.cr:236-249`).
- **#3. Analysis cache key drops `base_url` and ignores language** — **Fixed in `721b880`.** `open_the_conversation` passes model and `base_url` as separate values plus `Lang.code` and `@user` (`src/chessclub.cr:1439-1440`), and `AnalysisCache.key` hashes `VERSION`, `model`, `base_url`, `lang`, `user`, game and depth (`src/cache.cr:26, 38-41`). No pipe-splitting remains.
- **#4. Fixed-buffer `copy_to` can crash with `IndexError`** — **Crash fixed.** Settings `buffer_of` truncates to `{text.bytesize, BUF - 1}.min` on a UTF-8 boundary before `copy_to` (`src/settings.cr:278-284`); the coach copy buffer moved to `CoachPanel#fill_copy_buffer` and grows its `Bytes` to fit the text before copying (`src/coach_panel.cr:188-197`), so `copy_to` no longer overflows. (Its remaining no-NUL-left edge case is also fixed — see #40 below.)
- **#5. First run with no args or `user` config calls `abort`** — **Fixed.** A bare launch with empty `@user` sets `@onboarding = true` and shows `welcome_settings` (`src/chessclub.cr:514-520, 672-687`) instead of exiting.
- **#6. `Engine#close` can hang indefinitely** — **Fixed.** `close` sends `quit`, waits up to 2s, sends `terminate` (1s), then `terminate(graceful: false)` (`src/engine.cr:241-264`).
- **#7. `Process.new` uses `shell: true` for the engine command** — **Fixed.** `Engine#initialize` runs `Process.parse_arguments(command)` and `Process.new(program, arguments, input: :pipe, output: :pipe, error: :close)` directly, no shell (`src/engine.cr:160-172`).
- **#8. Unsynchronized flags shared across `ExecutionContext::Parallel` threads** — **Fixed.** `Engine`'s `@dead`, `@closed` and `@searching` are `Atomic(Bool)` (`src/engine.cr:142-144`); `FaileEngine`'s `@stop` and `@running` are `Atomic(Bool)` (`src/faile.cr:322, 351`), and search results/errors cross via `@lock` (`src/faile.cr:369-397`). `FaileEngine#@closed` is still a plain `Bool` (`src/faile.cr:352`) but is only read and written on the caller thread (`evaluate` at line 366 and `close` at line 401), never on `@worker`.

### Medium (fixed)

- **#11. Time-control parsing misses increment-less controls and renders `"-"` as a badge** — **Fixed.** `Game#time_control_label` matches `/^(\d+)(?:\+(\d+))?$/` and returns `nil` for `"-"`/`"?"` placeholders (`src/game.cr:171-186`), and `Window#initial_time` matches `/^(\d+)(?:\+\d+)?$/` for the base seconds (`src/chessclub.cr:2048`). (How `"600"` is classed as blitz vs rapid is separate — #41.)
- **#12. `chesscom.cr` does not URL-encode usernames** — **Fixed.** URLs use `URI.encode_path(username.strip)` (`src/chesscom.cr:35`).
- **#18. Rate limiter ignores reverse-proxy client IP headers** — **Fixed.** `--trust-proxy` flag (`src/proxy_main.cr:11, 29, 64`) enables reading `X-Forwarded-For` (first entry) / `CF-Connecting-IP` only when explicitly enabled; otherwise uses `request.remote_address` (`src/proxy.cr:262-273`).
- **#19. Clients can re-enable hidden reasoning/thinking** — **Fixed.** `payload["reasoning"]` (`effort: none`) and `payload["thinking"]` (`type: disabled`) are forced unconditionally (`src/proxy.cr:111-112`).
- **#21. Resigning during the engine's turn lets the engine play and overwrite `@over`** — **Fixed 2026-12-27.** Resigning drops held/thinking state and `apply_held_answer` returns when `@over` is set; spec `"does not let the engine answer a resignation"` (`spec/practice_spec.cr:139`).
- **#22. `engine.poll` errors in practice games are not rescued** — **Fixed 2026-12-27** for `take_engine_turn` (`src/practice.cr:417-422`); spec `"ends the game when the engine dies, instead of the app"` (`spec/practice_spec.cr:158`). (Other screens/paths are covered under #31 below.)
- **#23. Practice UI checks `@thinking` instead of `waiting?` during `MOVE_DELAY`** — **Fixed 2026-12-27.** Status and controls use `waiting?` (`src/practice.cr:716` etc.).
- **#24. Redundant `glide_last` calls and broken unused `backwards` branch** — **Fixed 2026-12-27.** Glide runs on play/undo with the unused `backwards` branch removed.
- **#25. `glide_back` skips move 1 undo (ply 2 → 0)** — **Fixed 2026-12-27.** Spec `"animates the undo of the opening pair"` (`spec/practice_spec.cr:210`).
- **#26. Practice Resign button is enabled on White's first move** — **Fixed 2026-12-27.** Resign disabled before the player has moved and once the game is over.
- **#27. Practice screen has no visible Back button or scoresheet auto-scroll** — **Reconciled from "partly fixed" to Fixed.** Both reported parts are now present: the header's back chevron (`src/practice.cr:144`, returning `:back` at `src/practice.cr:174`) and scoresheet auto-scroll (`follow_movesheet` at `src/practice.cr:614-621`, called from `frame` at `src/practice.cr:170`).
- **#33. `at_exit { close }` retains every `Engine` until exit** — **Fixed 2026-12-28.** Replaced per-instance `at_exit` closures with a `Set(Engine)` registry guarded by a `Mutex` and one process-wide `at_exit` (`Engine.live_count` for checks); `close` removes the engine from the registry (`src/engine.cr`). Spec `"keeps only live engines in the process exit registry (#33)"` in `spec/engine_spec.cr`.
- **#34. Practice → review handoff leaves practice engine running** — **Fixed 2026-12-28.** Added `PracticeScreen#release_engine` (closes and nils `@engine` and clears turn/bar flags without ending the screen); `Shell#drive_practice` calls it on the `take_review_pgn` handoff (`src/practice.cr`, `src/chessclub.cr`). Spec in `spec/bugfixes_spec.cr`.
- **#35. `Engine#read_lines` pipe line framing** — **Fixed 2026-12-28.** Incomplete trailing bytes after the last newline are kept in `@carry` until the next batch (byte-exact, UTF-8 safe), and lines after `bestmove` in the same batch are drained without mutating the finished search (`src/engine.cr`). Spec with partial chunks and a split multi-byte UTF-8 char in `spec/engine_spec.cr`.
- **#37. Verdict cache determinism and transposition tables** — **Fixed 2026-12-28.** Added `EngineBase#new_game` (`Engine` sends `ucinewgame`, `FaileEngine` clears `@tt` under `@lock`); `Analyst#start` calls it once per analyzed game, so `Window` and `Batch` judge every game on cold TT (`src/engine.cr`, `src/faile.cr`). Bumped `VerdictsCache::VERSION` to 2 (`src/cache.cr`). Spec asserting `ucinewgame` per game in `spec/engine_spec.cr`.

### Low / Proxy (fixed)

- **#14. Inconsistent `DEMO_PGN` termination header** — **Fixed.** `DEMO_PGN` now sets `[Termination "Normal"]` (`src/demo.cr:15`).
- **#15. Dead code and duplicate logic** — **Fixed.** `read_available` / `make_non_blocking` / `CHUNK` are gone from `src/engine.cr`, the duplicate assignment in `Engine#initialize` is gone, and `Game` calls `TimeClass.of` (`src/game.cr:180`) instead of its own `time_class` helper.
- **#16. Deprecated `sleep` calls in specs** — **Fixed.** No numeric `sleep` calls remain in `spec/`; `crystal spec` runs without `sleep` deprecation warnings.
- **#28. Empty `@user` mismatch when reviewing a practice game** — **Fixed 2026-12-27.** `drive_practice` passes `@user.presence || "you"` to `Window.new` (`src/chessclub.cr:593`).
- **#29. Unused `"Show strength bar"` translation key** — **Fixed.** Key removed from all dictionaries in `src/lang.cr` (verified by grep and the `Lang` key-parity spec).
- **#30. Practice specs do not cover delay, mid-turn resignation, or glide state** — **Fixed 2026-12-27.** Covered by `spec/practice_spec.cr` (`"does not let the engine answer a resignation"` line 139, `"ends the game when the engine dies, instead of the app"` line 158, `"keeps the delay before the engine's move, and plays it after"` line 183, `"animates the undo of the opening pair"` line 210).

- **#38. Engine spawned on a cache hit** — **Fixed 2026-12-28.** `Window#start_analysis` resolves `Trends::Identity.of` first, checks `VerdictsCache.load` by identity fingerprint/depth and returns without calling `EngineBase.build` on a hit (`src/chessclub.cr`). Spec with `CHESSCLUB_STOCKFISH=false` asserting no engine was spawned and cached verdicts loaded (`spec/bugfixes_spec.cr`).
- **#39. Non-atomic cache writes** — **Fixed 2026-12-28.** Added `CacheIO.write` writing to `"#{path}.tmp.#{Process.pid}"` and `File.rename` onto the destination with temp cleanup in `ensure`; all three cache `save` methods use it (`src/cache.cr`). Specs in `spec/cache_spec.cr`.
- **#40. Copy buffer loses its last byte at exact capacity** — **Fixed 2026-12-28.** `CoachPanel#fill_copy_buffer` sizes for `text.bytesize + 1` so a NUL byte always follows the text (`src/coach_panel.cr`). Spec covering 16,383/16,384/16,385-byte strings ending in a multi-byte UTF-8 character in `spec/bugfixes_spec.cr`.

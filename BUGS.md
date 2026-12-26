# Known Bugs & Issues

Audit snapshot as of `fbd1e75` (`crystal spec`: 140/140 passing, `bin/test-c`: OK, `bin/ameba`: 53/53 passing).

## Status

Second pass, 2026-12-26. Fixed: **1, 2, 4, 5, 6, 7, 8, 11, 12, 14, 15, 16, 18, 19**, and the wasted half of **9** (the games list is only fetched again when the user or the site changed). **10** is fixed too: the mover now comes from the game's starting position, not from ply parity. **5** landed after all: a bare launch opens a welcome settings screen, and saving a name leads to the games list.

Not done, on purpose:

- **9**, the rest (one shared worker pool, contexts shut down on close): a refactor of how every worker is made.
- **13**: not a bug. Depth 0 is reachable through `--depth` and the config file; only a dead ternary went.
- **17** (split `src/chessclub.cr`): a refactor.
- **20**: accepted for now, as noted below.

Left as found: chess.com calls a 600-second control rapid where `TimeClass.of` calls it blitz (the boundary is 780 seconds there). Pre-existing and shared with the picker, so it was not touched.

---

## High

### 1. Settings "back" button does nothing
- **Where:** `src/settings.cr:146`
- **Problem:** `screen.button(Lang.t("back"))` ignores its return value, so clicking **back** never leaves the settings screen. Only pressing `Escape` returns `:back`.
- **Fix:** Return `:back` when the button is clicked (or set a `@back_requested` flag inside the layout block and return `:back` at the end of `frame`).

### 2. Saving settings crashes on non-string YAML values
- **Where:** `src/settings.cr:209` (also missing explicit `require "yaml"`)
- **Problem:** `SettingsScreen.save_config` copies existing keys with `merged[key.as_s] = value.as_s`. If a user hand-edited `config.yml` with an unquoted number or boolean (e.g. `depth: 12`, which `docopt/config` explicitly supports), clicking **Save** raises `TypeCastError`. The file also relies on a transitive `require "yaml"` instead of requiring it directly.
- **Fix:** Add `require "yaml"` to `src/settings.cr`, and preserve raw `YAML::Any` values (or convert with `value.to_s` / merge on `Hash(String, YAML::Any)`).

### 3. ~~Analysis cache key drops `base_url` and ignores language~~ *(fixed in `721b880`)*
- **Where:** `src/chessclub.cr:619`, `src/chessclub.cr:976-977`, `src/cache.cr:24-27`
- **Problem:** `@coach_key_part` is built as `"#{coach.provider}|#{coach.base_url}|#{coach.model}"`, but `open_the_conversation` splits it as:
  ```crystal
  model, _, base = @coach_key_part.partition("|")
  _, _, base = base.partition("|")
  ```
  This passes `(provider, model)` to `AnalysisCache.key(model, base_url, ...)` instead of `(model, base_url)`. Switching `base_url` while keeping the same provider + model reuses stale cache entries. Separately, `AnalysisCache.key` omits `Lang.code`, so switching interface language serves cached coach summaries and comments in the old language.
- **Fix:** Store `provider`, `base_url`, and `model` separately (instead of pipe-joining and re-splitting), and include `Lang.code` (plus a prompt version if needed) in `AnalysisCache.key`.

### 4. Fixed-buffer `copy_to` can crash with `IndexError`
- **Where:** `src/chessclub.cr:573`, `src/chessclub.cr:1653-1659` (`@copy_buffer`, 16,384 bytes) and `src/settings.cr:11`, `src/settings.cr:236` (`BUF`, 384 bytes)
- **Problem:** `text.to_slice.copy_to(buffer)` raises `IndexError` when the source slice is larger than the destination buffer. A long game with coach summary, follow-up chat, and per-move comments can exceed 16 KB; a long URL or API key can exceed 384 bytes.
- **Fix:** Resize the buffer when needed (e.g. for `@copy_buffer`) or slice to `{source.size, dest.size - 1}.min` on a UTF-8 boundary before copying.

### 5. First run with no args or `user` config calls `abort`
- **Where:** `src/chessclub.cr:266`
- **Problem:** Launching the binary without `<pgn>`, `--demo`, or a configured `user` exits immediately with a CLI error instead of opening a UI.
- **Fix:** Launch an onboarding/settings screen (planned).

---

## Medium

### 6. `Engine#close` can hang indefinitely
- **Where:** `src/engine.cr:209-216`
- **Problem:** After sending `"quit"`, `close` calls an unbounded `@process.wait`. If the UCI engine hangs or ignores `quit`, closing a review window or exiting the app blocks forever.
- **Fix:** Wait with a short timeout (or signal/terminate after a deadline before calling `wait`).

### 7. `Process.new` uses `shell: true` for the engine command
- **Where:** `src/engine.cr:142`
- **Problem:** `Engine#initialize` spawns `command` via a shell. Aside from unnecessary shell overhead, unusual paths/arguments in `CHESSCLUB_STOCKFISH` (e.g. spaces or metacharacters) can break or behave unexpectedly.
- **Fix:** Split arguments cleanly (e.g. `Process.parse_arguments`) and invoke `Process.new(exe, args, shell: false, ...)`.

### 8. Unsynchronized flags shared across `ExecutionContext::Parallel` threads
- **Where:** `src/faile.cr:313`, `src/faile.cr:341`, `src/faile.cr:363-373`, `src/faile.cr:395-397`, `src/faile.cr:967`; `src/engine.cr:150-155`, `src/engine.cr:180-194`, `src/engine.cr:201`, `src/engine.cr:210-212`, `src/engine.cr:241`, `src/engine.cr:279`
- **Problem:** Plain `Bool` fields (`@stop`, `@running` in `FaileEngine`; `@dead`, `@searching`, `@closed` in `Engine`) are read and written across separate OS execution-context threads without `Atomic` or `Mutex`.
- **Fix:** Use `Atomic(Bool)` or guard reads/writes with the existing `@lock`.

### 9. Worker execution contexts are never shut down on navigation
- **Where:** `src/picker.cr:27`, `src/openings.cr:84`, `src/llm.cr:88`, `src/faile.cr:348`, `src/engine.cr:159`, `src/chessclub.cr:391`
- **Problem:** Each `Picker`, `Openings::Lookup`, `Coach`, `FaileEngine`, and `Engine` allocates its own `Fiber::ExecutionContext::Parallel`. Opening/closing games or returning from Settings (which unconditionally constructs a new `Picker`) creates new contexts without shutting down the previous ones, and re-fetches games even if nothing changed.
- **Fix:** Reuse a shared worker context (or shut down workers in `close`), and only rebuild `Picker` in `Shell` when `user` or `source` actually changed.

### 10. `Review.mover_of` assumes odd ply is always White
- **Where:** `src/engine.cr:560` (used by `Review`, `Accuracy`, `CoachContext`, and `Window`)
- **Problem:** `ply.odd? ? Side::White : Side::Black` is wrong for PGNs with a custom `[FEN]` header where Black moves first. Move numbering in `draw_moves` / `CoachContext.summary` has the same assumption.
- **Fix:** Derive the mover from the game's starting side (`game.start_fen` side-to-move) instead of ply parity alone.

### 11. Time-control parsing misses increment-less controls and renders `"-"` as a badge
- **Where:** `src/game.cr:153-165`, `src/chessclub.cr:1761-1772`, `src/demo.cr:14`
- **Problem:**
  - `Game#time_control_label` only matches `^\d+\+\d+$` and `^1\/`. Controls like `"600"` (10+0 rapid) show up as raw `"600"`, and `"-"` (unknown/unlimited, used in `DEMO_PGN`) renders as a bare `-` badge (visible in `docs/review.png`).
  - `Window#initial_time` only matches `/^\d+\+/`, so increment-less games fall back to the largest recorded clock instead of the base control.
- **Fix:** Handle `^\d+$` as `base` with `increment = 0`, and return `nil` (or `"unlimited"`) for `"-"` / `"?"`.

### 12. `chesscom.cr` does not URL-encode usernames
- **Where:** `src/chesscom.cr:28-29`
- **Problem:** `username` is interpolated directly into the request URL, unlike `src/lichess.cr:18` which calls `URI.encode_path(username)`.
- **Fix:** Use `URI.encode_path(username)` (and strip whitespace if coming from user input).

---

## Low / Cleanup

### 13. Unreachable `"engine off"` option in the depth menu
- **Where:** `src/chessclub.cr:163`, `src/chessclub.cr:1170-1174`
- **Problem:** `DEPTHS = [8, 10, 12, 14, 16, 18, 20]` does not include `0`, so the `depth.zero? ? "engine off"` branch in `draw_engine_badge` is unreachable from the UI menu.
- **Fix:** Either add `0` to `DEPTHS` or remove the dead branch.

### 14. Inconsistent `DEMO_PGN` termination header
- **Where:** `src/demo.cr:15`
- **Problem:** `[Termination "Unterminated"]` is set on the Immortal Game even though `[Result "1-0"]` and move 23 is `Be7#`. When stepping through earlier plies, `Game#outcome` reports `"Unterminated"` instead of `"White wins"` / checkmate.
- **Fix:** Change to `"Normal"` (or remove the header).

### 15. Dead code and duplicate logic
- **Dead methods referencing undefined `CHUNK`:** `src/engine.cr:259-272` (`read_available`, `make_non_blocking`). Remove them.
- **Duplicate assignment:** `src/engine.cr:151` and `155` both set `@closed = false`.
- **Duplicated helper:** `Game#time_class` (`src/game.cr:169`) duplicates `TimeClass.of` (`src/summary.cr:45`). Call `TimeClass.of(base, increment)`.

### 16. Deprecated `sleep` calls in specs
- **Where:** `spec/engine_spec.cr:163, 184, 194, 205, 229`
- **Problem:** Crystal emits 5 warnings: `Deprecated ::sleep. Use ::sleep(Time::Span) instead`.
- **Fix:** Replace `sleep 0.05` with `sleep 50.milliseconds` and `sleep 0.01` with `sleep 10.milliseconds`.

### 17. Monolith growth in `src/chessclub.cr`
- **Where:** `src/chessclub.cr` (1,811 lines)
- **Problem:** CLI parsing, widgets (`EvalBar`, `PieceMark`, `RobotFace`, `CapturedRow`), `Layout`, `Shell`, and `Window` all live in one file.
- **Fix:** Split widgets and screens into dedicated files before adding onboarding and trends views.

---

## Proxy (`src/proxy.cr`, uncommitted)

### 18. Rate limiter ignores reverse-proxy client IP headers
- **Where:** `src/proxy.cr:209-215` (`client_ip`)
- **Problem:** `client_ip` only reads `request.remote_address`. Behind Caddy, nginx, or Cloudflare, every user shares the reverse proxy's address (e.g. `127.0.0.1`), so the per-IP `rate_per_min` limit becomes a single global cap across all users.
- **Fix:** Add an opt-in `--trust-proxy` flag (or config option) that reads the first IP from `X-Forwarded-For` / `CF-Connecting-IP` when deployed behind a trusted reverse proxy.

### 19. Clients can re-enable hidden reasoning/thinking
- **Where:** `src/proxy.cr:94-97`
- **Problem:** Reasoning is only disabled when `payload["thinking"]? || payload["reasoning"]?` is absent. A client can send `"thinking": {"type": "enabled"}` (or `"reasoning": {"effort": "high"}`) and burn the entire output-token cap on hidden thinking tokens.
- **Fix:** Unconditionally force `"reasoning"` / `"thinking"` off on the public relay (unless intentionally allowed by a server flag).

### 20. Long-prompt token cap can be unlocked by padding
- **Where:** `src/proxy.cr:147-150` (`cap_for`)
- **Problem:** `cap_for` grants `max_tokens_long` (8,000 tokens) whenever `payload["messages"].to_json.size > long_prompt_chars` (6,000 chars). A short prompt padded with chess words past 6,000 characters unlocks the full 8,000-token output cap.
- **Fix:** Low risk for a small beta; if abused, tighten the trigger to match the actual per-move-comments shape (e.g. presence of the `COMMENTS_QUESTION` / ply-listing markers or a higher/tighter cap).

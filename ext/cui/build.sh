#!/bin/sh
# Builds the vendored CUI amalgamation into a static archive, only when the
# sources or the backend change. Invoked by a macro in src/cui/lib_cui.cr at
# compile time, so `shards build` from a clean checkout works without extra
# steps. CUI_BACKEND=sdl2 builds the Wayland-native SDL2 backend instead of
# the default X11 one.
set -eu
cd "$(dirname "$0")"

# Two compiles at once (parallel sessions, editor builds) must not share
# stamp or archive files. mkdir is atomic on POSIX. Only the process that
# owns a lock (matching token) ever removes $lockdir itself; stale reapers
# only remove the directory after moving it aside and re-checking its PID.
lockdir=".build.lock"
have_lock=0
token="$$.$(date +%s)"
stamp_new="libcui.backend.new.$$"
tmp_a="libcui.a.tmp.$$"
tmp_o="libcui.o.$$"
cleanup() {
  rm -f "$stamp_new" "$tmp_a" "$tmp_o" 2>/dev/null || true
  if [ "${have_lock:-0}" = 1 ]; then
    if [ "$(cat "$lockdir/token" 2>/dev/null || true)" = "$token" ]; then
      rm -rf "$lockdir" 2>/dev/null || true
    fi
  fi
}
trap cleanup 0
trap 'exit 1' INT TERM HUP

waited=0
nopid_rounds=0
while ! mkdir "$lockdir" 2>/dev/null; do
  pid=""
  if [ -f "$lockdir/pid" ]; then
    pid=$(cat "$lockdir/pid" 2>/dev/null || true)
  fi
  stale=0
  if [ -n "$pid" ]; then
    nopid_rounds=0
    if ! kill -0 "$pid" 2>/dev/null; then
      stale=1
    fi
  else
    nopid_rounds=$((nopid_rounds + 1))
    if [ "$nopid_rounds" -gt 25 ]; then
      stale=1
    fi
  fi
  if [ "$stale" = 1 ]; then
    aside="$lockdir.stale.$$"
    if mv "$lockdir" "$aside" 2>/dev/null; then
      moved_pid=$(cat "$aside/pid" 2>/dev/null || true)
      if [ "$moved_pid" = "$pid" ]; then
        rm -rf "$aside" 2>/dev/null || true
      else
        # Not the lock we inspected: put it back if the path is still free,
        # and never delete a lock that may belong to someone else.
        if [ ! -e "$lockdir" ]; then
          mv "$aside" "$lockdir" 2>/dev/null || true
        fi
      fi
    fi
    continue
  fi
  sleep 0.2
  waited=$((waited + 1))
  if [ "$waited" -gt 3000 ]; then
    echo "cui: timed out waiting for build lock" >&2
    exit 1
  fi
done
have_lock=1
printf '%s\n' "$$" > "$lockdir/pid"
printf '%s\n' "$token" > "$lockdir/token"
backend=${CUI_BACKEND:-x11}
stamp=libcui.backend

if [ -f libcui.a ] && [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$backend" ] \
   && [ libcui.a -nt cui.c ] && [ libcui.a -nt cui.h ]; then
  exit 0
fi

case "$backend" in
  x11)  flags="" ;;
  sdl2) flags="-DCUI_PLATFORM_SDL2 $(pkg-config --cflags sdl2)" ;;
  *)    echo "unknown CUI_BACKEND: $backend" >&2; exit 1 ;;
esac

${CC:-cc} -std=c99 -Os -ffunction-sections -fdata-sections $flags -c cui.c -o "$tmp_o"
ar rcs "$tmp_a" "$tmp_o"
rm -f "$tmp_o"
mv -f "$tmp_a" libcui.a
printf '%s\n' "$backend" > "$stamp_new"
mv -f "$stamp_new" "$stamp"

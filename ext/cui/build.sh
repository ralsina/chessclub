#!/bin/sh
# Builds the vendored CUI amalgamation into a static archive, only when the
# sources or the backend change. Invoked by a macro in src/cui/lib_cui.cr at
# compile time, so `shards build` from a clean checkout works without extra
# steps. CUI_BACKEND=sdl2 builds the Wayland-native SDL2 backend instead of
# the default X11 one.
set -eu
cd "$(dirname "$0")"

# See ext/libchess/build.sh: compile-time scripts can run concurrently
# when two builds overlap, so serialize them and replace artifacts by rename.
lockdir=".build.lock"
stamp_new="libcui.backend.new.$$"
tmp_a="libcui.a.tmp.$$"
tmp_o="libcui.o.$$"
cleanup() {
  rm -f "$stamp_new" "$tmp_a" "$tmp_o"
  rm -rf "$lockdir"
}
trap cleanup 0
trap 'exit 1' INT TERM HUP

waited=0
while ! mkdir "$lockdir" 2>/dev/null; do
  pid=""
  if [ -f "$lockdir/pid" ]; then
    pid=$(cat "$lockdir/pid" 2>/dev/null || true)
  fi
  if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
    if mv "$lockdir" "$lockdir.stale.$$" 2>/dev/null; then
      rm -rf "$lockdir.stale.$$"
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
printf '%s\n' "$$" > "$lockdir/pid"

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

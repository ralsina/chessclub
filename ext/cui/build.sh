#!/bin/sh
# Builds the vendored CUI amalgamation into a static archive, only when the
# sources or the backend change. Invoked by a macro in src/cui/lib_cui.cr at
# compile time, so `shards build` from a clean checkout works without extra
# steps. CUI_BACKEND=sdl2 builds the Wayland-native SDL2 backend instead of
# the default X11 one.
set -eu
cd "$(dirname "$0")"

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

${CC:-cc} -std=c99 -Os -ffunction-sections -fdata-sections $flags -c cui.c -o libcui.o
ar rcs libcui.a libcui.o
rm -f libcui.o
echo "$backend" > "$stamp"

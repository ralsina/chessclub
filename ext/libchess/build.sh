#!/bin/sh
# Builds the vendored libchess and its C face into a static archive, only
# when a source changed. Invoked by a macro in src/rules.cr at compile time,
# so `shards build` works from a clean checkout. NDEBUG turns off the
# library's assertions, which are debug checks on how its own types are
# built and cost a good share of its speed.
set -eu
script=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
cd "$(dirname "$script")"

# Two compiles at once (parallel sessions, editor builds) must not share
# stamp or archive files. mkdir is atomic on POSIX. Only the process that
# owns a lock (matching token) ever removes $lockdir itself; stale reapers
# only remove the directory after moving it aside and re-checking its PID.
lockdir=".build.lock"
have_lock=0
token="$$.$(date +%s)"
stamp_new="libchess.stamp.new.$$"
tmp_a="libchess.a.tmp.$$"
cleanup() {
  rm -f "$stamp_new" "$tmp_a" 2>/dev/null || true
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
    echo "libchess: timed out waiting for build lock" >&2
    exit 1
  fi
done
have_lock=1
printf '%s\n' "$$" > "$lockdir/pid"
printf '%s\n' "$token" > "$lockdir/token"
stamp=libchess.stamp
sources="shim.cpp $(find upstream/src -name '*.cpp' | sort)"
{
  cat "$script"
  for source in $sources; do
    cat "$source"
    cat upstream/src/libchess/*.hpp
  done
} | sha256sum | cut -d' ' -f1 > "$stamp_new"

if [ -f libchess.a ] && [ -f "$stamp" ] && cmp -s "$stamp" "$stamp_new"; then
  exit 0
fi

objs=""
for source in $sources; do
  obj="${source%.cpp}.o"
  "${CXX:-c++}" -std=c++20 -O2 -DNDEBUG -Iupstream/src -c "$source" -o "$obj"
  objs="$objs $obj"
done
ar rcs "$tmp_a" $objs
mv -f "$tmp_a" libchess.a
rm -f $objs
mv -f "$stamp_new" libchess.stamp

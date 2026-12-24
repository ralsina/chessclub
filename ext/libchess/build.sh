#!/bin/sh
# Builds the vendored libchess and its C face into a static archive, only
# when a source changed. Invoked by a macro in src/rules.cr at compile time,
# so `shards build` works from a clean checkout. NDEBUG turns off the
# library's assertions, which are debug checks on how its own types are
# built and cost a good share of its speed.
set -eu
script=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
cd "$(dirname "$script")"

stamp=libchess.stamp
sources="shim.cpp $(find upstream/src -name '*.cpp' | sort)"
{
  cat "$script"
  for source in $sources; do
    cat "$source"
    cat upstream/src/libchess/*.hpp
  done
} | sha256sum | cut -d' ' -f1 > "$stamp.new"

if [ -f libchess.a ] && [ -f "$stamp" ] && cmp -s "$stamp" "$stamp.new"; then
  rm -f "$stamp.new"
  exit 0
fi

objs=""
for source in $sources; do
  obj="${source%.cpp}.o"
  "${CXX:-c++}" -std=c++20 -O2 -DNDEBUG -Iupstream/src -c "$source" -o "$obj"
  objs="$objs $obj"
done
ar rcs libchess.a $objs
rm -f $objs
mv "$stamp.new" "$stamp"

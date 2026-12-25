#!/bin/sh
# Builds a static chessclub for linux/arm64 on this x86_64 machine:
# the CI plan has no arm runners, so the cross build runs here, emulated
# through qemu — slow, but it only has to work. The tree is copied to a
# scratch dir first: this checkout's artifacts are x86_64, and the
# stamp-based build scripts inside an arm64 container must not reuse
# them. The result lands in bin/chessclub-linux-arm64.
#
# Needs docker with binfmt: docker run --privileged tonistiigi/binfmt --install arm64
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
cleanup() {
  # The container works as root, so its files need a root to go.
  docker run --rm -v "$tmp:/w" alpine sh -c 'rm -rf /w/* /w/.[!.]* /w/..?*' >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT
cp -r . "$tmp"
rm -rf "$tmp/bin" "$tmp/lib" "$tmp/.shards" \
  "$tmp/ext/cui/libcui.a" "$tmp/ext/cui/libcui.backend" \
  "$tmp/ext/libchess/libchess.a" "$tmp/ext/libchess/"*.stamp
docker run --rm --platform linux/arm64 -v "$tmp:/work" -w /work \
  crystallang/crystal:1.22.1-alpine sh -c '
    apk add --no-cache g++ meson ninja xorgproto libx11-dev libx11-static \
      libxcb-dev libxcb-static libxdmcp-dev libvterm-dev
    wget -qO- https://www.x.org/releases/individual/lib/libXau-1.0.12.tar.gz | tar xz
    cd libXau-1.0.12
    meson setup build -Ddefault_library=both >/dev/null
    ninja -C build >/dev/null
    cp build/libXau.a /usr/lib/libXau.a
    cd /work
    shards install
    mkdir -p bin
    crystal build --static src/chessclub_main.cr -o bin/chessclub-linux-arm64
  '
mkdir -p bin
cp "$tmp/bin/chessclub-linux-arm64" bin/chessclub-linux-arm64
file bin/chessclub-linux-arm64

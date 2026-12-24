#!/bin/bash
# Build one cross-seed package for ARM64 and x86-64:
#   1. download the official standalone programs of cross-seed, and the libatomic
#      of Debian 12 that they need and FygoOS does not have (all pinned by SHA-256),
#   2. compile the shared gateway (gateway-fygoos, pinned in src/go.mod),
#   3. pack with fnpack, then fix file modes (fnpack on Windows packs scripts
#      as 0666).
#   FNPACK=/path/to/fnpack ./build.sh   ->  dist/cross-seed.fpk
set -e -o pipefail
cd "$(dirname "$0")"
root="$PWD"
FNPACK="${FNPACK:-fnpack}"
FNPACK="$(command -v "$FNPACK" || realpath "$FNPACK")"
# Windows has a python3 that only opens the Microsoft Store: run it to know.
PYTHON=python3
"$PYTHON" -I -c '' 2> /dev/null || PYTHON=python
"$PYTHON" -I -c '' 2> /dev/null || { echo "Python 3 not found" >&2; exit 1; }

CROSS_SEED_VERSION=7.0.0-34
CROSS_SEED_SHA256_ARM64=7d7865d9a8db38f87ebddcb732e306d7171c0113c390c53faeb468a94ff8861d
CROSS_SEED_SHA256_X64=5e74b5873f07dc471867e8578428c764566e0531bc38b09d850ae3a137957189
CROSS_SEED_SHA256_LICENSE=c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4
# Debian 12's GCC. The copyright file of libatomic1 is in gcc-12-base.
GCC_VERSION=12.2.0-14+deb12u1
LIBATOMIC_SHA256_ARM64=1693aa13ce2b30d061a519fc28b77b9bab8c8e45804ced5969d99821e1bc2159
LIBATOMIC_SHA256_AMD64=fbd4e154a6b444229ea002cc209df099209c0adc09102e5fd21239a3d2b55e2d
GCC_BASE_SHA256=1896a2aacf4ad681ff5eacc24a5b0ca4d5d9c9b9c9e4b6de5197bc1e116ea619

PKG_VERSION="$(sed -n 's/^version=//p' package/manifest)"
[ "${PKG_VERSION%-*}" = "${CROSS_SEED_VERSION%%-*}" ] \
  || { echo "Manifest version $PKG_VERSION, cross-seed $CROSS_SEED_VERSION: x.y.z must be the same" >&2; exit 1; }

CACHE="$root/.cache/$CROSS_SEED_VERSION"
stage="$root/.build/stage" app="$root/.build/stage/app"
rm -rf "$stage"
mkdir -p "$CACHE" "$stage" dist
cp -r package/. "$stage/"
mkdir -p "$app/bin" "$app/licenses"

fetch() { # url, file, SHA-256
  if [ ! -f "$CACHE/$2" ]; then
    curl -fsSL --retry 3 "$1" -o "$CACHE/$2.part"
    mv "$CACHE/$2.part" "$CACHE/$2"
  fi
  (cd "$CACHE" && echo "$3  $2" | sha256sum -c --quiet -) \
    || { rm -f "$CACHE/$2"; echo "Wrong SHA-256: $1" >&2; exit 1; }
}

release="https://github.com/cross-seed/cross-seed/releases/download/v$CROSS_SEED_VERSION"
gcc="https://deb.debian.org/debian/pool/main/g/gcc-12"
base="gcc-12-base_${GCC_VERSION}_amd64.deb"
fetch "https://raw.githubusercontent.com/cross-seed/cross-seed/refs/tags/v$CROSS_SEED_VERSION/LICENSE" \
  LICENSE "$CROSS_SEED_SHA256_LICENSE"
fetch "$gcc/$base" "$base" "$GCC_BASE_SHA256"
cp "$CACHE/LICENSE" "$app/licenses/cross-seed-LICENSE"
"$PYTHON" -I tools/debfile.py "$CACHE/$base" usr/share/doc/gcc-12-base/copyright "$app/licenses/libatomic1-copyright"
echo "libatomic.so.1 is the unmodified file of the Debian 12 package libatomic1 $GCC_VERSION. Source code: $gcc/ (gcc-12 $GCC_VERSION)." \
  > "$app/licenses/libatomic1-source"

for arch in arm64 amd64; do
  case "$arch" in
    arm64) cpu=arm64 triplet=aarch64-linux-gnu sha="$CROSS_SEED_SHA256_ARM64" libsha="$LIBATOMIC_SHA256_ARM64" ;;
    amd64) cpu=x64 triplet=x86_64-linux-gnu sha="$CROSS_SEED_SHA256_X64" libsha="$LIBATOMIC_SHA256_AMD64" ;;
  esac
  fetch "$release/cross-seed-linux-$cpu" "cross-seed-linux-$cpu" "$sha"
  cp "$CACHE/cross-seed-linux-$cpu" "$app/bin/cross-seed-$arch"

  # Under the name the program looks for: a package cannot hold symlinks.
  deb="libatomic1_${GCC_VERSION}_$arch.deb"
  fetch "$gcc/$deb" "$deb" "$libsha"
  mkdir -p "$app/lib-$arch"
  "$PYTHON" -I tools/debfile.py "$CACHE/$deb" "usr/lib/$triplet/libatomic.so.1.2.0" "$app/lib-$arch/libatomic.so.1"

  (cd src && CGO_ENABLED=0 GOOS=linux GOARCH=$arch \
    go build -trimpath -ldflags="-s -w" -o "$app/bin/gateway-$arch" \
    github.com/ValentinDoche/gateway-fygoos/cmd/gateway)
done

(cd "$stage" && "$FNPACK" build --nosign)
mv "$stage"/*.fpk dist/cross-seed.fpk
"$PYTHON" -I tools/fixperms.py dist/cross-seed.fpk
rm -rf "$stage"
echo "Built dist/cross-seed.fpk (cross-seed $CROSS_SEED_VERSION, package $PKG_VERSION)"

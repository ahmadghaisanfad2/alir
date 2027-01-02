#!/bin/bash
# Builds TinyASR (Telegram's CPU speech recognizer) as a static XCFramework.
#
# Output: Vendor/tinyasr/tinyasr.xcframework (git-ignored), Swift module
# `tinyasr`. Package.swift links it into TypesterCore when it exists and then
# defines TYPESTER_TINYASR. Without it Alir still builds, and Settings says
# TinyASR is not part of this build.
#
# Also fetches TinyASR's language detector (tinylid.bin.gz, 3.9 MB) from Hugging
# Face, pinned and checksummed. build-release.sh puts it in the app, so dictating
# in several languages needs no extra download.
#
# Static for the same reason as llama.cpp: a hardened-runtime app signed with
# the self-signed identity cannot load embedded dylibs (see build-llama.sh).
#
# The source is the GitHub repository at a pinned commit, which is Apache 2.0.
# Do not switch to the crates.io package without checking its license: it was
# reported as still GPL-3.0. The repository also carries about 1.3 GB of models
# (Alir downloads those per language from Hugging Face), so this fetches the
# commit without `models/` and `web/`. Git checks every object it fetches
# against the pinned commit id.
#
# Needs Rust. The crate has no dependencies, so the build itself is offline.
set -euo pipefail

TINYASR_COMMIT="c2e03f26442ab2e4b9e14c3919a85eede2f86d84"   # 2026-12-29
TINYASR_REPO="https://github.com/dkaraush/tinyasr.git"
# The same revision as the language packs (TinyASRCatalog.revision).
DETECTOR_URL="https://huggingface.co/TelegramMessenger/TinyASR/resolve/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/models/tinylid.bin.gz"
DETECTOR_SHA256="40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876"
export MACOSX_DEPLOYMENT_TARGET="13.0"
TARGETS=(aarch64-apple-darwin x86_64-apple-darwin)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
OUT_DIR="$PROJECT_DIR/Vendor/tinyasr"
XCFRAMEWORK="$OUT_DIR/tinyasr.xcframework"
DETECTOR="$OUT_DIR/tinylid.bin.gz"
# The suffix changes with what this script packages, not only with the source.
STAMP="$OUT_DIR/.built-${TINYASR_COMMIT:0:10}-2"
WORK="$PROJECT_DIR/.build/tinyasr-${TINYASR_COMMIT:0:10}"

detector_ok() {
    [[ -f "$1" ]] && echo "$DETECTOR_SHA256  $1" | shasum -a 256 -c - >/dev/null 2>&1
}
if ! detector_ok "$DETECTOR"; then
    echo "==> Fetching TinyASR's language detector..."
    mkdir -p "$OUT_DIR"
    curl -fsSL --retry 3 -o "$DETECTOR.partial" "$DETECTOR_URL"
    detector_ok "$DETECTOR.partial" || { rm -f "$DETECTOR.partial"; echo "ERROR: the language detector does not match its checksum." >&2; exit 1; }
    mv "$DETECTOR.partial" "$DETECTOR"
fi

if [[ -f "$STAMP" && -d "$XCFRAMEWORK" ]]; then
    echo "==> TinyASR ${TINYASR_COMMIT:0:10} already built: $XCFRAMEWORK"
    exit 0
fi

command -v cargo >/dev/null 2>&1 || { echo "ERROR: Rust is required (https://rustup.rs)." >&2; exit 1; }
command -v xcodebuild >/dev/null 2>&1 || { echo "ERROR: Xcode is required." >&2; exit 1; }
if command -v rustup >/dev/null 2>&1; then
    INSTALLED="$(rustup target list --installed)"
    for TARGET in "${TARGETS[@]}"; do
        grep -qx "$TARGET" <<< "$INSTALLED" || rustup target add "$TARGET"
    done
fi

echo "==> Fetching TinyASR ${TINYASR_COMMIT:0:10} (without models)..."
SRC="$(mktemp -d "${TMPDIR:-/tmp}/alir-tinyasr.XXXXXX")"
trap 'rm -rf "$SRC"' EXIT
git -C "$SRC" init -q --template=
git -C "$SRC" remote add origin "$TINYASR_REPO"
git -C "$SRC" sparse-checkout set --no-cone '/*' '!/models/' '!/web/'
git -C "$SRC" fetch -q --depth 1 --filter=blob:none origin "$TINYASR_COMMIT"
git -C "$SRC" checkout -q FETCH_HEAD
[[ "$(git -C "$SRC" rev-parse HEAD)" == "$TINYASR_COMMIT" ]] || { echo "ERROR: unexpected TinyASR commit." >&2; exit 1; }
grep -q "Apache License" "$SRC/LICENSE" || { echo "ERROR: TinyASR's license changed; review before shipping." >&2; exit 1; }

STAGE="$WORK/stage"
rm -rf "$STAGE"
# In a folder named after the module: Xcode's build system copies the headers of
# every XCFramework into one place, where a module.modulemap at the top level
# would collide with llama.xcframework's. Clang also looks for a module there.
MODULE="$STAGE/Headers/tinyasr"
mkdir -p "$MODULE"
SLICES=()
for TARGET in "${TARGETS[@]}"; do
    echo "==> Building TinyASR ($TARGET, macOS $MACOSX_DEPLOYMENT_TARGET)..."
    # Fat LTO makes rustc emit plain machine code. With the crate's default,
    # the archive holds LLVM bitcode that Apple's older tools cannot read.
    CARGO_PROFILE_RELEASE_LTO=fat cargo build --quiet --release --offline --features c-api \
        --manifest-path "$SRC/Cargo.toml" --target-dir "$WORK/target" --target "$TARGET"
    SLICES+=("$WORK/target/$TARGET/release/libtinyasr.a")
done

echo "==> Packaging static XCFramework..."
lipo -create "${SLICES[@]}" -output "$STAGE/libtinyasr.a"
lipo -info "$STAGE/libtinyasr.a"
cp "$SRC/include/tinyasr.h" "$SRC/include/tinylid.h" "$MODULE/"
cat > "$MODULE/module.modulemap" << 'MAP'
module tinyasr {
    header "tinyasr.h"
    header "tinylid.h"
    export *
}
MAP

# Prove that both slices link before anything depends on them.
cat > "$STAGE/check.c" << 'CHECK'
#include "tinyasr.h"
#include "tinylid.h"
int main(void) {
    return tinyasr_version() == 0 || tinyasr_file_new(0, "en", 0, 0, 0) != 0 || tinylid_load(0, 0) != 0;
}
CHECK
for ARCH in arm64 x86_64; do
    clang -arch "$ARCH" -I "$MODULE" "$STAGE/check.c" "$STAGE/libtinyasr.a" -o "$STAGE/check-$ARCH"
done
"$STAGE/check-$(uname -m)"

rm -rf "$XCFRAMEWORK"
mkdir -p "$OUT_DIR"
xcodebuild -create-xcframework -library "$STAGE/libtinyasr.a" -headers "$STAGE/Headers" -output "$XCFRAMEWORK" >/dev/null
cp "$SRC/LICENSE" "$OUT_DIR/LICENSE-tinyasr"
rm -f "$OUT_DIR"/.built-*
touch "$STAMP"
echo "==> Built $XCFRAMEWORK"

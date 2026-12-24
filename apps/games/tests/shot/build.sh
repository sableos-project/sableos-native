#!/bin/sh
# Builds the picture maker in $1: sh apps/games/tests/shot/build.sh DIR
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app=$here/../..
out=$1
mkdir -p "$out"
CARGO_TARGET_DIR=$out/cargo cargo build --release --locked --manifest-path "$app/core/Cargo.toml"
c++ -std=c++17 -O2 -fPIC "$here/main.cpp" "$app/src/Playback.cpp" "$out/cargo/release/libsable_games.a" \
	$(pkg-config --cflags --libs Qt6Gui) -lpthread -ldl -lm -o "$out/shot"

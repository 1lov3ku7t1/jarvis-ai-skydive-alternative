#!/bin/zsh
# Compiles the Rust core into the library named by the first argument. Uses only the compiler, no packages.
set -e
rustc="$HOME/.local/share/kestrel-rust/bin/rustc"
[ -x "$rustc" ] || rustc=$(command -v rustc) || { echo "Rust isn't installed. Get it from https://rustup.rs"; exit 1; }
MACOSX_DEPLOYMENT_TARGET=14.0 "$rustc" --edition 2021 --crate-name kestrel_core --crate-type staticlib -C opt-level=3 -C lto=fat -D warnings \
  "${0:A:h}/lib.rs" -o "$1"

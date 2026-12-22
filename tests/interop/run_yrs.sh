#!/bin/sh
# The oracle is test-only. Keep Cargo resolution and build files out of Ymo.
set -eu
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/src"
cp tests/interop/yrs.rs "$scratch/src/main.rs"
cat > "$scratch/Cargo.toml" <<'TOML'
[package]
name = "ymo-yrs-oracle"
version = "0.0.0"
edition = "2021"
publish = false

[dependencies]
yrs = "=0.28.2"
TOML
if [ -n "${YMO_YRS_LOCK:-}" ]; then
    cp "$YMO_YRS_LOCK" "$scratch/Cargo.lock"
fi
mojo build -I . tests/interop/driver.mojo -o "$scratch/ymo-peer"
cargo run --quiet --manifest-path "$scratch/Cargo.toml" -- "$scratch/ymo-peer"

#!/bin/sh
# Run from a Ymo checkout, or set YMO_REPO to one. Test artifacts stay in /tmp.
set -eu
source_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=${YMO_REPO:-$PWD}
scratch=$(mktemp -d /tmp/ymo-yrs-run.XXXXXX)
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/src"
cp "$source_dir/Cargo.toml" "$scratch/Cargo.toml"
cp "$source_dir/src/main.rs" "$scratch/src/main.rs"
if [ -n "${YMO_YRS_LOCK:-}" ]; then
    cp "$YMO_YRS_LOCK" "$scratch/Cargo.lock"
fi
cc -std=c11 -Wall -Wextra -Werror -c "$repo/native/journal.c" -o "$scratch/journal.o"
mojo build -I "$repo" -Xlinker "$scratch/journal.o" -Xlinker -lsqlite3 "$source_dir/driver.mojo" -o "$scratch/ymo-peer"
cargo run --quiet --manifest-path "$scratch/Cargo.toml" -- "$scratch/ymo-peer" "$scratch"

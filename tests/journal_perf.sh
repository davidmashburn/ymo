#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cc -std=c11 -Wall -Wextra -Werror -O2 -c native/journal.c -o "$tmp/journal.o"
mojo build -O3 -I . -Xlinker "$tmp/journal.o" -Xlinker -lsqlite3 tests/journal_perf.mojo -o "$tmp/bench"
case "${1:-}" in
    "") modes=(full cached) ;;
    --growth) modes=(growth) ;;
    *) echo "usage: $0 [--growth]" >&2; exit 2 ;;
esac
for mode in "${modes[@]}"; do
    echo "$mode"
    db="$tmp/$mode.db"
    "$tmp/bench" "$db" "$mode"
    sqlite3 "$db" 'select sqlite_version(); pragma journal_mode; select count(*),sum(length(payload)) from ymo_updates'
    wc -c < "$db"
done

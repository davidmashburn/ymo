#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cc -std=c11 -Wall -Wextra -Werror -DYMO_FAULT_TEST -c native/journal.c -o "$tmp/journal.o"
mojo build -I . -Xlinker "$tmp/journal.o" -Xlinker -lsqlite3 tests/journal.mojo -o "$tmp/run"
"$tmp/run" "$tmp/mixed.db" mixed
"$tmp/run" "$tmp/rolling.db" rolling
for point in before after; do
    db="$tmp/$point.db"
    "$tmp/run" "$db" seed
    status=0
    YMO_CRASH=$point "$tmp/run" "$db" write || status=$?
    test "$status" = 77
    "$tmp/run" "$db" "$point"
    "$tmp/run" "$db" after
    sqlite3 "$db" "UPDATE ymo_updates SET payload=zeroblob(length(payload)) WHERE seq=2"
    "$tmp/run" "$db" damaged
done

"$tmp/run" "$tmp/missing.db" memory
test ! -e "$tmp/missing.db"
for event in "INSERT ON ymo_updates" "UPDATE ON ymo_head"; do
    db="$tmp/ignored-$event.db"
    "$tmp/run" "$db" seed
    sqlite3 "$db" "CREATE TRIGGER skip BEFORE $event BEGIN SELECT RAISE(IGNORE); END"
    "$tmp/run" "$db" blocked
    test "$(sqlite3 "$db" 'SELECT count(*) FROM ymo_updates')" = 1
done

db="$tmp/race.db"
"$tmp/run" "$db" seed
"$tmp/run" "$db" write &
first=$!
"$tmp/run" "$db" write &
second=$!
wait "$first"
wait "$second"
"$tmp/run" "$db" after
test "$(sqlite3 "$db" 'SELECT count(*) FROM ymo_updates')" = 2

db="$tmp/contention.db"
"$tmp/run" "$db" seed
writers=()
for actor in 2 3 4 5; do
    "$tmp/run" "$db" writer "$actor" &
    writers+=("$!")
done
failed=0
for writer in "${writers[@]}"; do wait "$writer" || failed=1; done
test "$failed" = 0
"$tmp/run" "$db" competition

db="$tmp/checkpoint.db"
"$tmp/run" "$db" seed
sqlite3 "$db" "CREATE TRIGGER fail BEFORE INSERT ON ymo_updates BEGIN SELECT RAISE(ABORT,'no space'); END"
"$tmp/run" "$db" blocked
sqlite3 "$db" "DROP TRIGGER fail"
"$tmp/run" "$db" before
"$tmp/run" "$db" checkpoint
"$tmp/run" "$db" append
status=0
YMO_CRASH=checkpoint "$tmp/run" "$db" checkpoint || status=$?
test "$status" = 77
test "$(sqlite3 "$db" 'SELECT seq FROM ymo_checkpoint')" = 2
"$tmp/run" "$db" tail
cp "$db" "$tmp/prefix.db"
sqlite3 "$tmp/prefix.db" 'UPDATE ymo_updates SET actor=99 WHERE seq=1'
"$tmp/run" "$tmp/prefix.db" corrupt-prefix
sqlite3 "$db" 'UPDATE ymo_checkpoint SET checksum=checksum+1'
"$tmp/run" "$db" tail
# Rebuilding a damaged cache must read the retained log and replace it.
"$tmp/run" "$db" checkpoint
test "$(sqlite3 "$db" 'SELECT seq FROM ymo_checkpoint')" = 3
"$tmp/run" "$db" tail
sqlite3 "$db" 'UPDATE ymo_head SET version=99'
"$tmp/run" "$db" invalid
sqlite3 "$db" 'UPDATE ymo_head SET version=1; DELETE FROM ymo_updates WHERE seq=1'
"$tmp/run" "$db" invalid
"$tmp/run" "$tmp/dependencies.db" pending
"$tmp/run" "$tmp/merged-gap.db" merged-gap
"$tmp/run" "$tmp/late-delete.db" late-delete
"$tmp/run" "$tmp/admission.db" admission
sqlite3 "$tmp/other.db" 'CREATE TABLE unrelated(n)'
"$tmp/run" "$tmp/other.db" foreign
test "$(sqlite3 "$tmp/other.db" .tables)" = unrelated
echo 'PASS crash recovery, failed writes, checkpoints, offline deletes, dependencies and damage'

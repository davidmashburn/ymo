#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
umask 077
work=$(mktemp -d /tmp/ymo-local.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
trial=experiments/local_sync
"${CC:-cc}" -std=c11 -O2 -Wall -Wextra -Werror -c "$trial/transport.c" -o "$work/transport.o"
"${CC:-cc}" -std=c11 -O2 -Wall -Wextra -Werror -c native/journal.c -o "$work/journal.o"
mojo build -I . -Xlinker "$work/transport.o" -Xlinker "$work/journal.o" \
    -Xlinker -lsqlite3 "$trial/peer.mojo" -o "$work/peer"
cd "$work"
for phase in cut resume retry; do
    ./peer server "$phase" &
    server=$!
    status=0
    ./peer client "$phase" || status=$?
    wait "$server" || status=$?
    if [ "$status" -ne 0 ]; then exit "$status"; fi
    unlink peer.sock
done

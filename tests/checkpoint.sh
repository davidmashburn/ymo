#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Test the SQLite boundary directly. The synthetic payloads are opaque to C.
cc -std=c11 -Wall -Wextra -Werror -I. -x c - -lsqlite3 -o "$tmp/check" <<'C'
#include <assert.h>
#include <stdio.h>
#include <unistd.h>
#include "native/journal.c"

static intptr_t ymo_open(const char *path, intptr_t expected) {
    return ymo_open_journal(path, expected, 0, 2000);
}

static intptr_t ymo_open_reader(const char *path, intptr_t expected) {
    return ymo_open_journal(path, expected, 1, 2000);
}

static intptr_t append(intptr_t h, int base, uint8_t byte) {
    return ymo_append(h, base, 1, 1, base+1, "seed", 4, &byte, 1, "Lx", 2);
}

static void open_while_writing(void) {
    assert(!ymo_open_journal("live.db", 0, 0, -1));
    assert(!ymo_open_journal("live.db", 0, 0, (intptr_t)INT32_MAX + 1));
    assert(access("live.db", F_OK) == -1);
    intptr_t writer = ymo_open("live.db", 0);
    assert(writer && ymo_head(writer) == 0 && ymo_audit(writer));
    intptr_t id = ymo_identity(writer);
    assert(id > 0 && append(writer, 0, '1') == 1);
    sqlite3 *db = (sqlite3 *)writer;
    // Readers must see the committed identity while another writer holds
    // a reservation. Both a new window and a pinned reopen use this path.
    assert(exec(db, "BEGIN IMMEDIATE; UPDATE ymo_head SET workspace=workspace+1"));
    intptr_t pinned = ymo_open("live.db", id);
    assert(pinned && ymo_identity(pinned) == id && ymo_audit(pinned));
    intptr_t fresh = ymo_open("live.db", 0);
    assert(fresh && ymo_identity(fresh) == id && ymo_head(fresh) == 1);
    assert(!ymo_open("live.db", id+1));
    assert(exec(db, "ROLLBACK"));
    assert(append(pinned, 1, '2') == 2 && ymo_head(fresh) == 2);
    intptr_t reader = ymo_open_reader("live.db", id);
    assert(reader && sqlite3_db_readonly((sqlite3 *)reader, "main") == 1);
    assert(ymo_audit(reader) && ymo_head(reader) == 2);
    assert(append(reader, 2, '3') < 0 && ymo_head(reader) == 2);
    assert(!ymo_save(reader, 1, 2, (const uint8_t *)"x", 1));
    assert(!ymo_open_reader("live.db", id+1));
    assert(!ymo_open_reader("absent.db", 0) && access("absent.db", F_OK) == -1);
    assert(!ymo_open("file::memory:?cache=shared", 0));
    ymo_close(reader);
    ymo_close(fresh);
    ymo_close(pinned);
    ymo_close(writer);

    assert(!ymo_open("missing.db", id) && access("missing.db", F_OK) == -1);
    FILE *file = fopen("bad.db", "wb");
    assert(file && fputs("invalid SQLite file", file) >= 0 && !fclose(file));
    assert(!ymo_open("bad.db", 0) && !ymo_open("bad.db", id));
}

static void transplant(const char *path, int same_workspace, intptr_t original) {
    intptr_t h = ymo_open(path, 0);
    assert(h);
    sqlite3 *db = (sqlite3 *)h;
    assert(exec(db, "ATTACH 'source.db' AS src"));
    if (same_workspace)
        assert(exec(db, "UPDATE main.ymo_head SET workspace=(SELECT workspace FROM src.ymo_head)"));
    else
        assert(ymo_identity(h) != scalar(db, "SELECT workspace FROM src.ymo_head"));
    // Isolate each input to the checksum. Different workspaces have identical
    // logs. The fork shares the workspace and last record but differs earlier.
    uint8_t first = same_workspace ? '9' : '1';
    assert(append(h, 0, first) == 1 && append(h, 1, '2') == 2);
    intptr_t current = ymo_prefix(h, 2);
    assert(current >= 0 && (current != original) == same_workspace);
    assert(exec(db, "INSERT INTO main.ymo_checkpoint SELECT * FROM src.ymo_checkpoint"));
    assert(ymo_audit(h));
    assert(!ymo_load(h, 1, 2, NULL, 0));
    uint8_t out;
    assert(ymo_read(h, 1, 1, &out, 1) == 1 && out == first);
    ymo_close(h);
}

int main(void) {
    open_while_writing();
    intptr_t h = ymo_open("source.db", 0);
    assert(h);
    sqlite3 *db = (sqlite3 *)h;
    assert(append(h, 0, '1') == 1 && append(h, 1, '2') == 2);
    assert(ymo_prefix(h, -1) == -1 && ymo_prefix(h, 3) == -1);
    assert(ymo_prefix(h, 0) >= 0);
    intptr_t original = ymo_prefix(h, 2);
    assert(original >= 0);
    const uint8_t cache[] = {'1','2'};
    assert(ymo_save(h, 1, 2, cache, 2) == 2);
    // Simulate a slower worker trying to install an older checkpoint.
    assert(ymo_save(h, 1, 1, cache, 1) == 2);
    assert(exec(db, "UPDATE ymo_checkpoint SET checksum=checksum+1"));
    assert(!ymo_save(h, 1, 1, cache, 1));
    assert(ymo_save(h, 1, 2, cache, 2) == 2);
    assert(exec(db, "CREATE TRIGGER skipped BEFORE INSERT ON ymo_checkpoint "
                    "BEGIN SELECT RAISE(IGNORE); END"));
    assert(!ymo_save(h, 1, 2, cache, 2));
    assert(exec(db, "DROP TRIGGER skipped"));
    ymo_close(h);
    transplant("other.db", 0, original);
    transplant("fork.db", 1, original);

    h = ymo_open("source.db", 0);
    assert(h);
    db = (sqlite3 *)h;
    assert(append(h, 2, '3') == 3);
    assert(ymo_prefix(h, 2) == original);
    uint8_t out[2];
    assert(!ymo_load(h, 1, 1, NULL, 0));
    assert(ymo_load(h, 1, 3, NULL, 0) == 2);
    assert(ymo_load(h, 1, 3, out, 2) == 2 && !memcmp(cache, out, 2));
    assert(exec(db, "CREATE TEMP TABLE original AS SELECT * FROM ymo_updates"));
    const char *damage[] = {
        "UPDATE ymo_updates SET actor=1.5 WHERE seq=1",
        "UPDATE ymo_updates SET actor=99 WHERE seq=1",
        "UPDATE ymo_updates SET stream=1.5 WHERE seq=1",
        "UPDATE ymo_updates SET command=1.5 WHERE seq=1",
        "UPDATE ymo_updates SET checksum=checksum+0.5 WHERE seq=1",
        "UPDATE ymo_updates SET request=CAST(request AS TEXT) WHERE seq=1",
        "UPDATE ymo_updates SET binding=CAST(binding AS TEXT) WHERE seq=1",
        "UPDATE ymo_updates SET payload=CAST(payload AS TEXT) WHERE seq=1"
    };
    for (size_t i=0; i<sizeof(damage)/sizeof(*damage); ++i) {
        assert(exec(db, damage[i]));
        assert(!ymo_audit(h));
        assert(ymo_prefix(h, 2) == -1);
        assert(ymo_lookup(h, 1, 1, 1, "seed", 4) == -1);
        assert(ymo_read(h, 1, 1, NULL, 0) == -1);
        assert(!ymo_load(h, 1, 3, NULL, 0));
        assert(ymo_append(h, 3, 1, 1, 1, "seed", 4, cache, 2, "Lx", 2) == -1);
        assert(scalar(db, "SELECT count(*) FROM ymo_updates") == 3);
        assert(exec(db, "DELETE FROM ymo_updates; INSERT INTO ymo_updates SELECT * FROM original"));
        assert(ymo_audit(h) && ymo_lookup(h, 1, 1, 1, "seed", 4) == 1);
    }

    const char *bad_cache[] = {
        "UPDATE ymo_checkpoint SET seq=2.5",
        "UPDATE ymo_checkpoint SET payload=CAST(payload AS TEXT)",
        "UPDATE ymo_checkpoint SET checksum=checksum+0.5"
    };
    for (size_t i=0; i<sizeof(bad_cache)/sizeof(*bad_cache); ++i) {
        assert(exec(db, bad_cache[i]));
        assert(ymo_audit(h) && !ymo_load(h, 1, 3, NULL, 0));
        assert(ymo_save(h, 1, 2, cache, 2));
        assert(ymo_load(h, 1, 3, out, 2) == 2 && !memcmp(cache, out, 2));
    }
    assert(exec(db, "UPDATE ymo_head SET workspace=1.5"));
    assert(!ymo_identity(h) && ymo_head(h) == -1 && !ymo_audit(h));
    ymo_close(h);
    assert(!ymo_open("source.db", 1));
    return 0;
}
C
(cd "$tmp" && ./check)
echo 'PASS SQLite concurrent opens, storage classes, receipt retries, workspace and fork checkpoint isolation'

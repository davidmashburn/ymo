// SQLite boundary for an append-only, single-workspace ymo journal.
// Every call finishes its statement before returning to Mojo.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sqlite3.h>
#ifdef YMO_FAULT_TEST
#include <unistd.h>
static void crash_at(const char *point) {
    const char *value = getenv("YMO_CRASH");
    if (value && !strcmp(value, point)) _exit(77);
}
#else
#define crash_at(point) ((void)0)
#endif

static int exec(sqlite3 *db, const char *sql) {
    return sqlite3_exec(db, sql, NULL, NULL, NULL) == SQLITE_OK;
}

static sqlite3_stmt *prepare(sqlite3 *db, const char *sql) {
    sqlite3_stmt *s = NULL;
    if (sqlite3_prepare_v2(db, sql, -1, &s, NULL) != SQLITE_OK) return NULL;
    return s;
}

static int64_t scalar(sqlite3 *db, const char *sql) {
    sqlite3_stmt *s = prepare(db, sql);
    int64_t result = -1;
    if (s && sqlite3_step(s) == SQLITE_ROW && sqlite3_column_type(s,0) == SQLITE_INTEGER)
        result = sqlite3_column_int64(s,0);
    sqlite3_finalize(s);
    return result;
}

static intptr_t identity(sqlite3 *db) {
    int64_t id = scalar(db, "SELECT workspace FROM ymo_head WHERE singleton=1"
                            " AND typeof(singleton)='integer'");
    return id > 0 ? id : 0;
}

intptr_t ymo_identity(intptr_t handle) { return identity((sqlite3 *)handle); }

// Only the initial open may create a workspace. Reopens must find the
// same logical database, even if another workspace has an equal head.
intptr_t ymo_open_journal(const char *path, intptr_t expected,
        intptr_t read_only, intptr_t busy_ms) {
    if (busy_ms < 0 || busy_ms > INT32_MAX) return 0;
    sqlite3 *db = NULL;
    int flags = read_only ? SQLITE_OPEN_READONLY
        : SQLITE_OPEN_READWRITE | (expected ? 0 : SQLITE_OPEN_CREATE);
    // Accept filesystem paths only. A URI may select a memory database
    // when the embedding application enables SQLite URI handling.
    if (!*path || !strcmp(path, ":memory:") || !strncmp(path,"file:",5)
            || sqlite3_open_v2(path, &db, flags, NULL) != SQLITE_OK) goto fail;
    if (sqlite3_busy_timeout(db, (int)busy_ms) != SQLITE_OK) goto fail;
    if (!exec(db, read_only ? "PRAGMA query_only=ON; BEGIN;"
                            : "PRAGMA synchronous=FULL; BEGIN;")) goto fail;
    int64_t id = scalar(db, "PRAGMA application_id");
    // Existing journals need only a read snapshot. Reserve the writer for
    // initialization, then recheck in case another opener initialized first.
    if (!read_only && !expected && id == 0) {
        if (!exec(db, "ROLLBACK; BEGIN IMMEDIATE;")) goto fail;
        id = scalar(db, "PRAGMA application_id");
    }
    // Never install tables in an unrelated database, or recreate a missing
    // head in a damaged journal. YMO1 describes the entire file format.
    if (!read_only && !expected && id == 0 && scalar(db, "SELECT count(*) FROM sqlite_master") == 0) {
        if (!exec(db,
            "PRAGMA application_id=0x594d4f31;"
            "CREATE TABLE ymo_head("
            " singleton INTEGER PRIMARY KEY CHECK(singleton=1),"
            " version INTEGER NOT NULL, seq INTEGER NOT NULL,"
            " workspace INTEGER NOT NULL CHECK(workspace>0));"
            "INSERT INTO ymo_head VALUES(1,1,0,1+abs(random()%9223372036854775806));"
            "CREATE TABLE ymo_updates("
            " seq INTEGER PRIMARY KEY CHECK(seq>0), stream INTEGER NOT NULL,"
            " actor INTEGER NOT NULL, command INTEGER NOT NULL,"
            " request BLOB NOT NULL, payload BLOB NOT NULL,"
            " binding BLOB NOT NULL, checksum INTEGER NOT NULL, UNIQUE(stream,actor,command));"
            "CREATE TABLE ymo_checkpoint("
            " stream INTEGER PRIMARY KEY, seq INTEGER NOT NULL,"
            " payload BLOB NOT NULL, checksum INTEGER NOT NULL);")) goto fail;
    } else if (id != 0x594d4f31) goto fail;
    intptr_t actual = identity(db);
    if (actual <= 0 || (expected && actual != expected)) goto fail;
    if (!exec(db, "COMMIT")) goto fail;
    return (intptr_t)db;
fail:
    sqlite3_close(db);
    return 0;
}

#ifdef YMO_FAULT_TEST
// Hold a real lock on another connection until ymo_close rolls it back.
intptr_t ymo_test_lock(const char *path, intptr_t expected, intptr_t exclusive) {
    intptr_t h = ymo_open_journal(path, expected, 0, 0);
    if (!h || exec((sqlite3 *)h, exclusive ? "BEGIN EXCLUSIVE" : "BEGIN IMMEDIATE"))
        return h;
    sqlite3_close((sqlite3 *)h);
    return 0;
}
#endif

void ymo_close(intptr_t handle) { sqlite3_close((sqlite3 *)handle); }

intptr_t ymo_head(intptr_t handle) {
    return scalar((sqlite3 *)handle,
        "SELECT seq FROM ymo_head WHERE singleton=1 AND version=1"
        " AND typeof(singleton)='integer' AND typeof(version)='integer'"
        " AND typeof(workspace)='integer' AND workspace>0"
        " AND seq=(SELECT count(*) FROM ymo_updates)"
        " AND seq=(SELECT coalesce(max(seq),0) FROM ymo_updates)");
}

// Detect accidental damage to framing, request identity and update bytes.
// This is a local integrity check. It provides no peer authentication.
static uint32_t extend(uint32_t value, const void *buf, int size) {
    const uint8_t *data = buf;
    for (int i = 0; i < size; ++i) value = (value ^ data[i]) * 16777619u;
    return value;
}

static uint32_t extend_number(uint32_t value, uint64_t number) {
    for (int j=0; j<64; j+=8) {
        uint8_t byte = number >> j;
        value = extend(value, &byte, 1);
    }
    return value;
}

static uint32_t checksum(int64_t seq, int64_t stream, int64_t actor,
        int64_t command, const void *request, int length,
        const void *data, int size, const void *binding, int n) {
    uint32_t v = 2166136261u;
    const uint64_t header[] = {seq,stream,actor,command,length,size,n};
    for (size_t i=0; i<sizeof(header)/sizeof(*header); ++i)
        v = extend_number(v, header[i]);
    return extend(extend(extend(v,request,length),data,size),binding,n);
}

#define RECORD "seq,stream,actor,command,request,payload,checksum,binding"

static int intact(sqlite3_stmt *s) {
    // Check storage before calling any getter that can convert the column.
    static const int types[] = {
        SQLITE_INTEGER, SQLITE_INTEGER, SQLITE_INTEGER, SQLITE_INTEGER,
        SQLITE_BLOB, SQLITE_BLOB, SQLITE_INTEGER, SQLITE_BLOB
    };
    for (int i=0; i<8; ++i)
        if (sqlite3_column_type(s,i) != types[i]) return 0;
    const void *request = sqlite3_column_blob(s,4);
    int length = sqlite3_column_bytes(s,4);
    const void *payload = sqlite3_column_blob(s,5);
    int size = sqlite3_column_bytes(s,5);
    const uint8_t *binding = sqlite3_column_blob(s,7);
    int n = sqlite3_column_bytes(s,7);
    return binding && n > 1 && (binding[0] == 'L' || binding[0] == 'R')
        && payload && size > 0 && (request || !length)
        && checksum(sqlite3_column_int64(s,0),sqlite3_column_int64(s,1),
            sqlite3_column_int64(s,2),sqlite3_column_int64(s,3),
            request,length,payload,size,binding,n) == sqlite3_column_int64(s,6);
}

// The caller holds a snapshot. Include every verified row in sequence order
// so forks with the same workspace ID and final row cannot exchange caches.
static int prefix(sqlite3 *db, intptr_t through, uint32_t *fingerprint) {
    sqlite3_stmt *s = prepare(db,"SELECT " RECORD " FROM ymo_updates"
                                " WHERE seq<=? ORDER BY seq");
    intptr_t seen = 0;
    int rc = SQLITE_ERROR;
    *fingerprint = 2166136261u;
    if (s && !sqlite3_bind_int64(s,1,through)) {
        while ((rc = sqlite3_step(s)) == SQLITE_ROW) {
            if (!intact(s) || ++seen != sqlite3_column_int64(s,0)) break;
            *fingerprint = extend_number(*fingerprint, sqlite3_column_int64(s,6));
        }
    }
    sqlite3_finalize(s);
    return seen == through && rc == SQLITE_DONE;
}

static int valid_log(intptr_t handle, intptr_t head) {
    uint32_t fingerprint;
    return head >= 0 && prefix((sqlite3 *)handle,head,&fingerprint);
}

// A history discriminator for a caller that separately pins the workspace.
// Validate the requested prefix and its bounds in one committed snapshot.
intptr_t ymo_prefix(intptr_t handle, intptr_t through) {
    sqlite3 *db = (sqlite3 *)handle;
    if (through < 0 || !exec(db,"BEGIN")) return -1;
    uint32_t fingerprint;
    int ok = through <= ymo_head(handle) && prefix(db,through,&fingerprint);
    if (!exec(db,"ROLLBACK") || !ok) return -1;
    return (intptr_t)(fingerprint & INTPTR_MAX);
}

intptr_t ymo_audit(intptr_t handle) {
    sqlite3 *db = (sqlite3 *)handle;
    if (!exec(db,"BEGIN")) return 0;
    int ok = valid_log(handle,ymo_head(handle));
    return exec(db,"ROLLBACK") && ok;
}

// Positive values are prior receipts. Zero is unseen. Never treat errors as misses.
intptr_t ymo_lookup(intptr_t handle, intptr_t stream, intptr_t actor,
        intptr_t command, const char *request, intptr_t length) {
    sqlite3 *db = (sqlite3 *)handle;
    if (!exec(db,"BEGIN")) return -1;
    intptr_t head = ymo_head(handle);
    sqlite3_stmt *s = prepare(db,
        "SELECT " RECORD ",request=?4 FROM ymo_updates"
        " WHERE stream=?1 AND actor=?2 AND command=?3");
    intptr_t result = -1;
    if (head >= 0 && s && !sqlite3_bind_int64(s,1,stream) && !sqlite3_bind_int64(s,2,actor)
            && !sqlite3_bind_int64(s,3,command)
            && !sqlite3_bind_blob64(s,4,request,length,SQLITE_TRANSIENT)) {
        int rc = sqlite3_step(s);
        // A damaged key can disappear from the index even if the replacement
        // is still an integer. Validate misses against the same log snapshot.
        if (rc == SQLITE_DONE && valid_log(handle,head)) result = 0;
        if (rc == SQLITE_ROW && intact(s) && sqlite3_column_type(s,8)==SQLITE_INTEGER)
            result = sqlite3_column_int(s,8) ? sqlite3_column_int64(s,0) : -2;
    }
    sqlite3_finalize(s);
    return exec(db,"ROLLBACK") ? result : -1;
}

// Sequence zero checks the first record's length-prefixed root and kind.
// An exact sequence checks the complete edit description, if supplied.
// Successful reads also identify the origin for echo suppression.
intptr_t ymo_binding(intptr_t handle, intptr_t stream, intptr_t seq,
        const char *expected, intptr_t n) {
    sqlite3_stmt *s = prepare((sqlite3 *)handle, seq
        ? "SELECT " RECORD " FROM ymo_updates WHERE stream=?1 AND seq=?2"
        : "SELECT " RECORD " FROM ymo_updates WHERE stream=?1 ORDER BY seq LIMIT 1");
    intptr_t result = -1;
    if (s && n >= 0 && !sqlite3_bind_int64(s,1,stream)
            && (!seq || !sqlite3_bind_int64(s,2,seq))) {
        int rc = sqlite3_step(s);
        if (rc == SQLITE_DONE && !seq) result = 0;
        if (rc == SQLITE_ROW && intact(s)) {
            const uint8_t *binding = sqlite3_column_blob(s,7);
            int size = sqlite3_column_bytes(s,7);
            if (!n || (seq ? (size == n && !memcmp(binding,expected,n))
                           : (size > n && !memcmp(binding+1,expected,n))))
                result = binding[0] == 'R';
        }
    }
    sqlite3_finalize(s);
    return result;
}

intptr_t ymo_append(intptr_t handle, intptr_t base, intptr_t stream,
        intptr_t actor, intptr_t command, const char *request, intptr_t length,
        const uint8_t *payload, intptr_t size, const char *binding, intptr_t n) {
    sqlite3 *db = (sqlite3 *)handle;
    if (n <= 1 || n > INT32_MAX || length < 0 || length > INT32_MAX || size <= 0 || size > INT32_MAX || base < 0 || base == INTPTR_MAX ||
        !exec(db, "BEGIN IMMEDIATE")) return -1;
    sqlite3_stmt *s = NULL;
    // Recheck under the write lock, even after a successful lookup.
    if (ymo_head(handle) != base || !valid_log(handle,base)) goto fail;
    s = prepare(db, "INSERT INTO ymo_updates"
        "(seq,stream,actor,command,request,payload,checksum,binding) VALUES(?,?,?,?,?,?,?,?)");
    if (!s || sqlite3_bind_int64(s,1,base+1) || sqlite3_bind_int64(s,2,stream)
        || sqlite3_bind_int64(s,3,actor) || sqlite3_bind_int64(s,4,command)
        || sqlite3_bind_blob64(s,5,request,length,SQLITE_TRANSIENT)
        || sqlite3_bind_blob64(s,6,payload,size,SQLITE_TRANSIENT)
        || sqlite3_bind_int64(s,7,checksum(base+1,stream,actor,command,request,(int)length,payload,(int)size,binding,(int)n))
        || sqlite3_bind_blob64(s,8,binding,n,SQLITE_TRANSIENT)
        || sqlite3_step(s) != SQLITE_DONE || sqlite3_changes(db) != 1) goto fail;
    sqlite3_finalize(s);
    s = NULL;
    if (!exec(db, "UPDATE ymo_head SET seq=seq+1 WHERE singleton=1")
            || sqlite3_changes(db) != 1 || ymo_head(handle) != base+1) goto fail;
    crash_at("before");
    if (!exec(db, "COMMIT")) goto fail;
    crash_at("after");
    return base+1;
fail:
    sqlite3_finalize(s);
    exec(db, "ROLLBACK");
    return -1;
}

// Query length first, then copy to caller-owned storage. Rows are immutable.
intptr_t ymo_read(intptr_t handle, intptr_t seq, intptr_t stream,
        uint8_t *dest, intptr_t capacity) {
    sqlite3_stmt *s = prepare((sqlite3 *)handle,
        "SELECT " RECORD " FROM ymo_updates WHERE seq=?");
    intptr_t result = -1;
    if (s && !sqlite3_bind_int64(s,1,seq) && sqlite3_step(s)==SQLITE_ROW) {
        if (intact(s)) {
            const uint8_t *data = sqlite3_column_blob(s,5);
            int size = sqlite3_column_bytes(s,5);
            if (sqlite3_column_int64(s,1)!=stream) result = 0;
            else if (!capacity) result = size;
            else if (capacity==size) {
                memcpy(dest,data,size);
                result = size;
            }
        }
    }
    sqlite3_finalize(s);
    return result;
}

// Reuse the checksum's two identity fields for the workspace and log prefix.
// Old unbound caches fail this check and are rebuilt from the original log.
static int checkpoint_checksum(sqlite3 *db, intptr_t stream, intptr_t seq,
        const uint8_t *data, int size, uint32_t *sum) {
    intptr_t workspace = identity(db);
    uint32_t fingerprint;
    if (!workspace || !prefix(db,seq,&fingerprint)) return 0;
    *sum = checksum(seq,stream,workspace,fingerprint,NULL,0,data,size,NULL,0);
    return 1;
}

// Get a size on the first call and the actual covered sequence on the
// second. A racing replacement or damaged cache falls back to full replay.
static intptr_t read_checkpoint(intptr_t handle, intptr_t stream, intptr_t through,
        uint8_t *out, intptr_t capacity, intptr_t *covered) {
    sqlite3_stmt *s = prepare((sqlite3 *)handle,
        "SELECT seq,payload,checksum FROM ymo_checkpoint WHERE stream=? AND seq<=?"
        " AND typeof(stream)='integer'");
    intptr_t result = 0;
    if (s && !sqlite3_bind_int64(s,1,stream) && !sqlite3_bind_int64(s,2,through)
            && sqlite3_step(s)==SQLITE_ROW
            && sqlite3_column_type(s,0)==SQLITE_INTEGER
            && sqlite3_column_type(s,1)==SQLITE_BLOB
            && sqlite3_column_type(s,2)==SQLITE_INTEGER) {
        int64_t seq = sqlite3_column_int64(s,0);
        const void *data = sqlite3_column_blob(s,1);
        int size = sqlite3_column_bytes(s,1);
        uint32_t sum;
        // Keep the SELECT active so the prefix is read in the same snapshot.
        if (seq>0 && data && size>0 && checkpoint_checksum(
            (sqlite3 *)handle,stream,seq,data,size,&sum) && sum==sqlite3_column_int64(s,2)) {
            if (covered) *covered = seq;
            if (!capacity) result = size;
            else if (size==capacity) {
                memcpy(out,data,size);
                result = seq;
            }
        }
    }
    sqlite3_finalize(s);
    return result;
}

intptr_t ymo_load(intptr_t handle, intptr_t stream, intptr_t through,
        uint8_t *out, intptr_t capacity) {
    return read_checkpoint(handle,stream,through,out,capacity,NULL);
}

// Checkpoints are replaceable caches. The authoritative log and receipts
// remain intact. A concurrent checkpoint may advance, never regress.
intptr_t ymo_save(intptr_t handle, intptr_t stream, intptr_t seq,
        const uint8_t *data, intptr_t size) {
    sqlite3 *db = (sqlite3 *)handle;
    if (seq < 1 || size <= 0 || size > INT32_MAX || !exec(db,"BEGIN IMMEDIATE"))
        return 0;
    sqlite3_stmt *s = prepare(db,
        "INSERT INTO ymo_checkpoint(stream,seq,payload,checksum) VALUES(?,?,?,?)"
        " ON CONFLICT(stream) DO UPDATE SET seq=excluded.seq,"
        " payload=excluded.payload,checksum=excluded.checksum"
        " WHERE typeof(ymo_checkpoint.seq)!='integer' OR excluded.seq>=ymo_checkpoint.seq"
        " OR ymo_checkpoint.seq>(SELECT seq FROM ymo_head WHERE singleton=1)");
    uint32_t sum;
    intptr_t head = ymo_head(handle);
    int ok = s && seq <= head
        && checkpoint_checksum(db,stream,seq,data,(int)size,&sum)
        && !sqlite3_bind_int64(s,1,stream)
        && !sqlite3_bind_int64(s,2,seq)
        && !sqlite3_bind_blob64(s,3,data,size,SQLITE_TRANSIENT)
        && !sqlite3_bind_int64(s,4,sum)
        && sqlite3_step(s)==SQLITE_DONE;
    sqlite3_finalize(s);
    if (ok && sqlite3_changes(db) == 0) {
        // A newer checkpoint can win while we build ours outside the
        // transaction. Only a verified, strictly later cache covers us.
        intptr_t newer = 0;
        read_checkpoint(handle,stream,head,NULL,0,&newer);
        ok = newer > seq;
        seq = newer;
    }
    if (ok) {
        crash_at("checkpoint");
        if (exec(db,"COMMIT")) return seq;
    }
    exec(db,"ROLLBACK");
    return 0;
}

# Recovering a shared array

The optional `ymo.journal` provider stages an edit on a disposable document
and publishes one update-v1 packet after SQLite commits. The prototype
supports one flat Any array or plain text root per stream. It retains the
full history, including request receipts. Restored replicas disable garbage
collection to preserve deleted payloads for byte-exact update replay. Checkpoints
also retain those payloads, so deletion does not erase sensitive data. The codec has no SQLite dependency.

## Try it

Run these commands from the ymo root with Pixi, a C11 compiler, the SQLite
headers, library and CLI, and a Unix host for the socket trial.

```sh
pixi run --locked test
pixi run --locked test-journal
pixi run --locked bench-journal
pixi run --locked experiments/local_sync/run.sh
```

To link a separate program, compile `native/journal.c` and pass its object
and SQLite to Mojo. Use a fresh file in a private directory for this trial.

```sh
cc -std=c11 -O2 -c native/journal.c -o journal.o
pixi run --locked mojo build -I . -Xlinker ./journal.o -Xlinker -lsqlite3 example.mojo
```

```mojo
from ymo.any import any_int
from ymo.doc import Edit, delete_edit, insert_any_edit
from ymo.journal import Journal, Request

def main() raises:
    var db = Journal("example.db")
    db.audit()
    var seed = List[Edit]()
    for i in range(5):
        seed.append(insert_any_edit(i, any_int(i + 1)))
    var first = db.edit(Request(1, 1, 1, "seed"), 0, "data", "array", seed)
    var change = Request(1, 2, 1, "set third to 7")
    var saved = db.edit(change, first, "data", "array", [
        delete_edit(2, 1), insert_any_edit(2, any_int(7)),
    ])
    var doc = db.restore(1, 1, "data", "array", saved)
    print(doc.to_json())  # [1,2,7,4,5]
```

Run twice to recover the same receipts. To inspect an existing file, open
`Journal(path, read_only=True)`. This uses SQLite read-only mode, skips
initialization and fails on a missing file. Call `prefix(seq)` to verify the
history through a chosen sequence before restoring it. A reader can still
see new commits between calls. Choose a sequence once and use it throughout.
The provider takes filesystem paths. SQLite URIs and memory databases are
unsupported.

The command ID is scoped to its
stream and actor. The request body should encode any application preconditions.
Keep the original body and operation for retries. The host owns identity and
access control. Use `edit_receipt(req, root, kind, edits)` to check the
exact local operation without writing. It returns zero when unseen. A plain
`lookup` checks only the request key and body. An exact edit retry returns
the original sequence even when the supplied base is stale. A changed body, edit, root, origin or remote
packet under that ID is a conflict. The sequence is local to the whole file.
It orders commits across streams. A replica's state vector and the UI's
visible revision answer different questions.

## What may go wrong

- A transaction can fail after its first operation. Only the temporary
  document sees that prefix. The provider rechecks the expected head inside
  an immediate transaction. If another writer wins, reopen and reconsider
  the edit against the new state. A retry of the winner recovers its receipt.
- A writer can die after commit and before returning. Check the stable request
  on restart. Recover by replaying the committed packets. Present success,
  notify observers and send outbound updates only after commit.
- A peer can send a suffix before its dependencies or merge nonadjacent
  updates into a packet with a Skip marker. The journal retains the packet
  and integrates the pending items when the missing clocks arrive.
  Continue receiving missing updates, but defer local writes and checkpoints
  while dependencies are unresolved. Even another actor's suffix may refer
  to a clock that a stale local writer could otherwise reuse. Client IDs must
  remain unique across writers. Never give an agent the peer admission API.
- `Journal(path, expected=old.identity())` refuses to create a replacement or
  open another workspace at that path. Two copies of a backup can diverge
  under the same identity and revision. Retain `prefix(revision)` alongside
  the identity and check it on the connection used for the edit. It detects
  accidental changes and is unsuitable for authentication. Call `audit()`
  on recovery. A missing record, invalid version or damaged row is an error.
  The optional checkpoint covers one stream through a known sequence.
  Its checksum binds it to the workspace and history. Each refresh starts
  at the last verified checkpoint and applies the tail. A slower writer can lose the race to install a checkpoint.
  In that case `checkpoint` verifies the newer cache against its log prefix
  and returns the sequence it actually covers. A damaged or mismatched
  cache falls back to replay on restore. Compare with
  `restore(..., use_checkpoint=False)`. A checkpoint is a full update, unlike
  the in-memory snapshot of clocks and deletions. No history is pruned.
- SQLite uses synchronous FULL on the writer. The fresh test databases used
  the delete journal mode. Fault injection exits a process before or after
  commit or interrupts checkpoint creation. It also simulates refused writes.
  These checks do not establish power-loss durability, tamper resistance or
  safety with untrusted peers. The checksums detect accidental changes.

## Competing writers

`test-journal` launches four processes against the same seed. Each prepends
eight unique values, retries every successful request by identity and
periodically builds a checkpoint. A fresh process checks all 32 receipts
against the visible order and compares cached and full recovery. A separate
32-run stress trial checked 1,024 receipts across 128 writer processes and
observed 162 stale retries. The interleaving and retry count vary by run.

A stale base can be retried here because "prepend this value" still has the same
meaning on the new document. Recheck positional edits and approvals after
a conflict. Never replay them blindly against a changed array.

`Journal(path, busy_ms=25)` shortens the provider's default SQLite wait of
2,000 ms per lock conflict. Zero disables waiting. The setting applies from
the initial open through subsequent reads and writes. It is neither a
transaction deadline nor a guarantee about storage latency.

## Replication and observers

`tests/simulated.mojo` logs the queue seed, directions and bytes. Exchange
both diffs even when state vectors agree. A delete can leave all clocks
unchanged. Concurrent replacements can preserve both insertions. The
[Unix socket trial](experiments/local_sync/README.md) disconnects partway
through a frame and reconnects with both journals on disk. Use `is_remote`
to avoid resending an admitted packet to its sender.

Use `apply_observed_array_update` from `ymo.observed` for live updates on an
array. It returns a JSON delta for a notification and an empty string for
silence. A tombstone-only transaction can notify with `[]`.
`Doc.apply_update` records remote transactions and notifies observers.
`Journal.restore` replays on a fresh replica and clears those transient
events before returning it. The observer helper mutates its document
immediately. Feed it committed data. It rejects nested delivery and documents
with editing observers before applying a packet. A follow-up edit can replace
the remote delta before the call returns. Use `Doc.apply_update` and handle
each event in a callback when those edits are needed.

For an independent check, expose Yjs 13.6.33 through Node's module search path
and run the following. Node is optional. The fixed fixtures run without it.

```sh
node tests/fixtures/simulated.cjs | diff -u tests/fixtures/simulated.mojo -
node tests/fixtures/array_oracle.cjs 17 400
node tests/fixtures/array_oracle.cjs 17 400 --durable
```

The second command generated 10,192 rows on macOS arm64. It checks local
updates, remote notifications and visible arrays. The durable run passed
the same 10,192 rows, including 296 delete-only notifications, through
SQLite with checkpoints and reopens. In one regression, replacing
a zero with a zero preserved the visible array but changed the update bytes
and the event order. The new insertion must stop before tombstones at the
requested boundary.

Another fixture appends a letter from each of 12 clients in causal order.
Yjs groups the full update by descending client ID. The receiver may need a
pass per letter. Both v1 and v2 now stop when all blocks are integrated or a
whole pass makes no progress. A shrinking pass limit used to leave known
content pending. The journal test alternates authors over 16 successive
checkpoint generations and compares each restore, an offline delete and the
following update against full replay.

## Measured recovery cost

On Apple M4, macOS 27.2.1, Mojo 1.2.0 and SQLite 3.54.0, the benchmark
seeded five values and alternated the third between 7 and 3 for 128 commits.
One run used no checkpoints. The other saved a checkpoint after replacements
24, 56, 88 and 120, leaving eight entries to replay on restart. Both used
synchronous FULL and delete journal mode. Each retained all 129 rows, with
2,199 update bytes in a 36,864-byte file after the run.

| Operation | Count per run | Full replay, median / p95 (µs) | Cached, median / p95 (µs) |
|---|---:|---:|---:|
| Stage and commit | 128 | 3,707 / 8,791 | 1,593 / 7,893 |
| Read and apply eight entries | 16 | 238 / 716 | 222 / 1,049 |
| Open, audit and restore | 21 | 4,306 / 7,590 | 1,158 / 1,770 |
| Build and save checkpoint | 4 in cached run | — | 3,019 / 8,291 |

The reader advanced its cursor only after each successful apply. Reopens
used fresh connections with warm filesystem caches. The table reports
checkpoint cost separately. The host was shared and timing varied under load.

### Longer histories

Run `pixi run --locked bench-journal --growth` to continue the same pattern
through 1,024 replacements. The following medians are milliseconds. Each
row summarizes edits, checkpoints and reader catch-ups since the previous
row. Each recovery column uses 21 opens of that same file at the indicated
revision. The full reader ignores the available checkpoint.

| Records | Edit | Checkpoint | Catch up 8 | Full recovery | Cached recovery |
|---:|---:|---:|---:|---:|---:|
| 129 | 1.23 | 1.47 | 0.21 | 4.20 | 1.33 |
| 257 | 2.34 | 2.77 | 0.28 | 9.58 | 1.62 |
| 513 | 5.23 | 4.95 | 0.48 | 27.27 | 3.36 |
| 1,025 | 11.51 | 10.64 | 0.66 | 78.93 | 10.55 |

The last file was 180,224 bytes including 20,117 update bytes. Rebuilding
every checkpoint from the beginning in an earlier run took 59.98 ms at
the median over the final 16 checkpoints. Reusing a verified prefix lowered
that cost, but the final 512 edits still reached 21.65 ms at p95 and 101.57
ms at maximum. Audit work grows with history and the full update retains
tombstones. Keep a latency-sensitive caller off this synchronous path for
long histories. Pruning would also require a policy for historical reads,
offline peers and request receipts.

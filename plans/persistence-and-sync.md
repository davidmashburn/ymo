# Durable updates and peer synchronization

Proposed December 17, 2026. The first consumer is the [Moxi numerical scratchpad](https://github.com/davidmashburn/moxi/blob/project-planning/docs/design/collaborative-scratchpad.md). Prove that an acknowledged edit survives restart and that offline peers can reconcile. Keep this provider outside the Yjs codec and document core. It advances the [synchronization proposal](mojo-roadmap.md#separate-synchronization-provider) without waiting for async support.

## Prototype implemented on December 22, 2026

Ymo’s [optional provider](https://github.com/davidmashburn/ymo/blob/10d4df1bfeebbdcddf4c54f20dd719ad626b8326/JOURNAL.md) supports one flat Any array or plain text root per stream. The core works without SQLite. The implementation on `main` includes the Mojo 1.1 undo fix (`bc127db`), recovery and two-peer trial (`bd700c1`), and admission of merged updates with missing clocks (`10d4df1`). The original proposal below records the starting assumptions.

### Evidence from the merge review

- All 63 native suites passed on `bd700c1` with Mojo 1.2.0 on macOS arm64. The export checks matched 106 XML and 88 typed embed projections. The direct and SQLite runs each matched 10,192 Yjs 13.6.33 array rows with seed 17 and 400 random cases.
- The original journal rejected a valid merge of the first and third text edits. The [regression test](https://github.com/davidmashburn/ymo/blob/10d4df1bfeebbdcddf4c54f20dd719ad626b8326/tests/journal.mojo) now checks that a duplicate leaves one receipt, a checkpoint waits for the second edit, and both replay paths recover `abc`. The durable Yjs run passed again after the fix, including 296 delete-only notifications.
- On the corrected tree, Mojo 1.1.0 and 1.2.0 passed the SQLite fault, contention, and checkpoint tests and the [two-process reconnect trial](https://github.com/davidmashburn/ymo/blob/10d4df1bfeebbdcddf4c54f20dd719ad626b8326/experiments/local_sync/README.md). Both peers reached `[1,2,7,4,5]` at revision 3 after restart and retry. The short benchmark retained 129 records in both modes. The longer growth measurements in the provider guide come from earlier runs.

### Independent replay on December 22, 2026

On [main at `6e3be01`](https://github.com/davidmashburn/ymo/tree/6e3be01283dd2d08feaf45534a527adaaab72935/tests/interop/journal), `pixi run interop-yrs-journal` passed with Yrs 0.28.2. A fresh process recovered a local delete-only change and a second stream with a Yrs suffix and deletion delivered before the missing seed. It verified that incomplete checkpointing failed and that a complete checkpoint was used. Cached and full replay agreed before and after the next edit. Yrs checked duplicate delivery, text and state vectors. This covers ASCII text and v1 journal packets.

The final macOS arm64 run also passed the eight bidirectional Yrs exchanges, both 10,192-row Yjs array runs, the SQLite tests and the two-process reconnect trial. Both peers reached revision 3 with `[1,2,7,4,5]` after retry.

### Before using this in an application

1. Define who can edit each stream, how writer IDs survive restart, and when a stale UI revision invalidates a command. Test a retry after a lost acknowledgement and a concurrent replacement. If one value must win per cell, choose a stable cell identity and conflict rule first.
2. Choose a retention policy before storing sensitive data. Deleted values remain recoverable in the log and checkpoints. Any pruning design must preserve pending updates, offline reconciliation, retry receipts and the agreed historical read window.
3. Keep the current socket trial local to cooperating peers. Require authentication, bounded resource use and disconnect handling before admitting remote clients. Test the target filesystem and failure model before promising power-loss durability. Linux, power-loss behavior and Yrs journal replay for arrays remain unverified.

## Original baseline and first edit

The Mojo 1.2.0 implementation, tests and lockfile inspected over `main` at `210d0c7` were uncommitted. Pin a reproducible revision or record source and fixture digests before testing. In `ymo/doc.mojo`, `transact` applies edits in sequence before returning encoded bytes. A failed edit or append could leave the live document ahead of durable storage. Test that failure first.

Seed one array with `[1, 2, 3, 4, 5]` and initialize the other replica from that update. Give each writer a distinct client identity. Try deleting the third element and inserting 7 with `insert_any` in one transaction. Verify array indices, update bytes, observer boundaries and the remote result against Yjs 13.6.33. If the pair cannot represent one visible replacement, isolate that gap before promising atomic replacement. Test simultaneous replacements separately. Convergence may retain both insertions. Define a stable cell model if the application requires exactly one value per cell.

## Build the provider, borrow SQLite

Use a small [SQLite C adapter](https://sqlite.org/c3ref/bind_blob.html) with explicit buffer lifetimes. Record journal mode, synchronous settings, filesystem and fault model with the results. Start with one serialized writer per document and these distinct identifiers.

| Identifier | Purpose |
|---|---|
| Document ID and local sequence | Order durable records and resume local readers. Sequences are local and may have gaps. |
| Stable request ID scoped to document and actor | Recognize retries across restart. Bind to the original request content and outcome. Reject reuse with different content. |
| Yjs state vector and delete information | Determine missing CRDT data across peers. Test delete-only changes even when clocks agree. |
| Application revision | Invalidate stale observations after visible changes, including deletions. Invalidate old sessions on reopen. |

1. Stage the edit on isolated state reconstructed from committed data for the first prototype. Hold observer notifications, outbound updates and UI success until commit. Verify that staging preserves writer identity and clock continuity.
2. In one database transaction store the document, sequence, update encoding and bytes, plus request identity and outcome. On failure discard staged state. On ambiguous commit, look up the request before retrying. After commit publish the staged state or rebuild from the journal if publication fails. Keep remote origin metadata to avoid echo loops.
3. On reopen replay committed updates in order. Compare materialized state and subsequent sync behavior with uninterrupted execution. Treat invalid versions, damaged bytes and missing required history as explicit recovery errors. Keep the original records for diagnosis.
4. Add durable reader positions only for consumers that require independent replay. Advance after successful processing and design for redelivery. Keep presence, transient proposals and [derived numerical results](https://github.com/davidmashburn/mojj/blob/project-planning/plans/incremental-expressions.md) out of document history.

## Prove recovery before pruning

In the inspected source, `snapshot` contains clocks and a delete set. `doc_from_snapshot` still needs the original document. Test a self-contained checkpoint at a known sequence in a fresh process with no access to the origin. Preserve pending dependencies, deletion history and retry identities, or retain the records required to recover them.

Compare checkpoint plus tail with full replay, including updates arriving after restore from a previously offline peer. Interrupt checkpoint creation and prove fallback to the last valid state. Keep the full journal until these tests pass. Bound later pruning by recovery, lagging readers, retry guarantees and the promised time-travel window. Keeping only the latest record for a document key can discard required CRDT history.

## Simulate the wire first

Use a seeded queue between two real documents. Log the seed, bytes and delivery order. Exchange state vectors and diffs using the [Yjs update model](https://docs.yjs.dev/api/document-updates). Cover duplicates, reordering, delayed dependencies, partition, loss followed by resync, concurrent offline edits and restart of either peer. Compare against Yjs fixtures and use Yrs as a second check where practical. Distinguish document updates from provider framing and ephemeral awareness.

| Fault or action | Required evidence |
|---|---|
| Fail the second edit, inject a storage error or kill before commit | No success or leaked intermediate state. Reopen on the previous committed document. |
| Kill after commit before acknowledgement, then retry | One accepted effect and the original outcome. Conflicting retries fail. |
| Deliver duplicate updates and reconnect after loss | Both arrays settle on `[1, 2, 7, 4, 5]` for the single replacement. No extra visible delta or endless rebroadcast. |
| Delete while disconnected, restore, then exchange diffs | Compare content, deletion behavior and a subsequent shared edit. Matching state vectors alone cannot pass. |

Run the existing `pixi run test` suite alongside the new recovery and interoperability cases. Measure commit latency, restart time, database growth and reader lag under a recorded workload. Add Unix sockets for a real second process, then borrow WebSocket and TLS implementations when a browser or remote client needs them. Extract a general log only if independent consumers share replay and retention requirements. Revisit storage when measured write contention, recovery costs or deployment constraints demand it. Distributed consensus and broker operation remain outside this trial.

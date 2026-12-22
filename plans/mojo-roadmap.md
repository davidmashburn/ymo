# Adopt Mojo features without changing Yjs behavior

## Results on December 22, 2026

The implementation and reproducible checks are on [main at `6e3be01`](https://github.com/davidmashburn/ymo/tree/6e3be01283dd2d08feaf45534a527adaaab72935). The baseline was `10d4df1`. On macOS arm64 with Mojo 1.2.0, all 63 baseline and 66 final native suites passed. Both runs matched 106 XML and 88 typed embed projections. All 59 live differential cases passed with Yjs 13.6.33. The export inventory accounted for all 103 names, subject to the limits in the feature ledger.

- [Any codec](https://github.com/davidmashburn/ymo/blob/6e3be01283dd2d08feaf45534a527adaaab72935/tests/any_contract.mojo) checks the same raw, v1 and v2 bytes on the baseline and candidate, plus malformed input and noncanonical values. The [nightly scalar experiment](https://github.com/davidmashburn/ymo/tree/6e3be01283dd2d08feaf45534a527adaaab72935/experiments/compiler) passed five suites. Stable compilers reject the union syntax. Keep the existing public representation.
- [Store compaction](https://github.com/davidmashburn/ymo/tree/6e3be01283dd2d08feaf45534a527adaaab72935/experiments/store) separates payload operations from links while retaining public block fields for filters. The old 128-item workload aborted. In-place merging completed through 256 items. Reordered v1 and v2 deliveries converge with matching snapshot clocks and deletions and no pending work.
- The [formula trial](https://github.com/davidmashburn/ymo/blob/6e3be01283dd2d08feaf45534a527adaaab72935/tests/formula_collaboration.mojo) verifies offline edits, local selective undo and a fresh reader. It uses a synthetic evaluator, independent local cursor state and direct update exchange. It does not integrate an application or an awareness provider.
- The [journal trial](persistence-and-sync.md) now includes an independent Yrs replay. A precompiled package worked in an external consumer. Six focused suites passed on both Mojo 1.1.0 and the December 21 nightly.

### Remaining conditions

Keep document mutation synchronous. Revisit a cancellable adapter when a consumer needs remote networking and the toolchain can run suspended tasks. None of the tested async entry points ran. Revisit the Doc layout when struct extensions and access control are supported. Keep numeric and recursive payload migration conditional on the scalar compiler gate and on measured ownership and memory costs. Application policies are tracked in the journal plan.

## Original proposal

Proposed on December 17, 2026. The observed implementation, tests, `FEATURES.md` and Pixi files were uncommitted over `main` at `210d0c7`. That commit alone cannot reproduce this snapshot. The local lock selected Mojo 1.2.0 despite the README mentioning 1.1. Before any experiment, identify the implementation revision or record a source and fixture digest. Recheck the feature ledger against the actual tree.

Keep document mutation deterministic and synchronous. Yjs 13.6.33 wire fixtures and convergence behavior define correctness. Yrs can serve as an independent oracle. Continue interoperability, transaction and differential testing while Mojo evolves.

## First experiment — preserve the bytes of one value

`ymo/any.mojo` represents a value with an integer tag, a number and text. Start by recording the existing codec’s input, decoded value, encoded bytes and errors for null, undefined, both booleans, integer boundaries, strings and binary data. Include raw floating-point encodings, signed zero and NaN payloads, nested arrays and objects, bad tags and truncated buffers. Distinguish supported fixtures from current rejections.

When payload unions work, prototype just null, undefined and boolean cases inside the codec. Keep the legacy representation for untouched cases and convert tags explicitly at the wire boundary. Never infer a protocol byte from case order. Preserve the public constructors and the distinction between absent keys and stored values.

1. Run `pixi run test` on baseline and candidate against the same fixtures in `tests/binary.mojo`, `tests/delete_set.mojo` and `tests/text.mojo`. Add focused cases where coverage is missing.
2. Require byte equality for canonical Yjs fixtures in each supported encoding, including v1 and v2 updates. Compare decoded semantics for equivalent noncanonical encodings and preserve documented rejection behavior. A self-round-trip alone cannot demonstrate compatibility.
3. Expand to numeric and compound payloads only after checking width, bit preservation, recursion, ownership and memory cost. If a case loses information, keep its old representation.

## Store and document API

- **Block content.** Separate the payload in `ymo/store.mojo` from common identity and linkage. Match explicitly on text, deleted content, binary, embeds, formatting, nested types and subdocuments. Preserve the distinction between deletion state and content kind. Exercise splitting, integration, merging, snapshots, undo and garbage collection before widening the change.
- **Borrowing.** Try a scoped borrow in one split or merge. Compare lookup counts, copies and allocation costs on many small inserts. Grow and compact the backing list while testing invalidation. Retain client/clock IDs and causal origins across mutation. Mojo lifetime origins cannot stand in for CRDT identities.
- **Convergence.** Replay concurrent inserts, UTF-16 surrogate splits, duplicate updates, delayed same-client prefixes and delete-before-insert across replicas. After exchanging missing updates, compare visible content, state vectors, deletion sets and remaining pending work. Require the same outcome under reordered delivery.
- **Extensions and access control.** Move coherent snapshot, XML, undo or update helpers behind the existing `Doc` surface only when supported. Compile an external consumer and protect internal mutation invariants. Avoid a broad API reorganization during a codec experiment.

## Separate synchronization provider

The [persistence and sync trial](persistence-and-sync.md) now covers array replacement, a SQLite journal, deterministic delivery faults and a two-process Unix socket trial. The application still needs a policy for concurrent replacements and retained data.

The in-memory queue exercises state vectors, diffs, offline edits, reconnection and duplicate delivery. If a consumer needs asynchronous networking, test a transport adapter with cancellation, persistence replay and delayed delivery. Serialize document mutations and keep transport, awareness, presence and server policy outside the core Yjs export ledger. A distributed runtime does not establish protocol compatibility.

For the joint Moxi and Mojj trial, replicate formula text, dataset identity and version, plus the agreed evaluation settings. Leave cursors in awareness and numerical intermediates local. Reconnect after concurrent edits and verify that both views receive the same document. Undo one local edit without rolling back a remote edit. Evaluator results must never be written back as fresh edits by default.

## Compiler checks shared with the other projects

The [Mojo roadmap](https://mojolang.org/project/roadmap/#phase-2) has no delivery dates. The [reference](https://mojolang.org/docs/reference/enum-union-declarations/) documents syntax ahead of the installations checked here. On December 17, 2026, Mojo 1.1.0 and 1.2.0 rejected separate `enum` and `union` declarations. Both accepted an unused async function. Version 1.2.0 warned that async was experimental. The probes never reached matching or exercised a running task.

Use the same small examples across Moxi, ymo and Mojj. Run each separately on the locked compiler and an isolated nightly. Record compiler build, target, flags, exit status, diagnostics and observed output. Distinguish unsupported syntax, accepted syntax, correct execution and expected compile failures. Start with a payload round trip and an omitted match case. Add an owned dynamic callback with a destructor, collection borrows across growth and removal, disjoint versus overlapping mutations, and cancellation during suspension as specifications appear. Keep nightly results advisory. Require the relevant project checks on a supported compiler before changing defaults.

At proposal time, no compatibility suite, provider or alternative representation had been run for this plan. The first deliverable is a reproducible fixture baseline, followed by the smallest codec comparison.

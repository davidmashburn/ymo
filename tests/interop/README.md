These deterministic tests execute Yjs 13.6.33 as a live oracle. They check both
directions of text updates, UTF-16 edits, state vectors, v1/v2 encoding, delayed
dependency chains, pending delete and struct relays, duplicate deliveries,
gapped pending ranges, and seeded concurrent edits across three replicas. They
also compare concurrent text properties and characters, maps and arrays, delayed nested deletion and relays,
rich-text edits and concurrent formatting, multiple named roots (including the
empty root name), shared client clocks, XML roots, and snapshot restoration.
The formatting matrix compares exact bytes for 45 combinations of initial
marks, partial ranges, value changes, and attribute removal in each wire format.
The insertion matrix checks 140 combinations per format, including marked
boundaries, replacing and clearing attributes, duplicate attribute keys, Unicode,
and deleted format nodes. Separate matrices check plain insertion inheritance
and embedded values at five formatting boundaries. The delta matrix checks 62
cases per format with three attributes, marked embeds, omitted attributes,
multiple-key retains, compound cursor boundaries, zero-length formatting,
clamped deletes, and retain operations extending past the document end.
Cleanup cases cover automatic remote and explicit cleanup, both GC modes,
delayed deletes, duplicate deliveries, and concurrent formatting. Three mixed
seeds (`0x7a11ce`, `0x51a7c0de`, `0xc0ffee`) each exercise 18 text, array, and map
edits across three replicas, out-of-order and duplicate delivery, alternating
wire APIs, native-generated diffs, pending relays, and eventual convergence.
Pending relay controls also compare inferred map metadata with integrated-only
exports. Attribute comparison cases cover key reordering, shallow arrays and
objects, nested object references, typed bytes, and primitive numeric values.
Raw attribute cases compare the JSON projection separately from wire values:
v1 passes formatting values through JSON, while v2 retains raw JS Any values.
The oracle registers its text root before receiving updates, matching native
Doc construction and avoiding Yjs 13.6.33 late-root promotion search markers.
Cleanup receivers do not read the oracle event's lazy `delta` or `changes`
getter: in Yjs 13.6.33 that getter can itself delete a different redundant
marker. The native event payload is eager. The separate `observer_edits.cjs`
check reproduces both outcomes and checks queued edits and deferred user
attribution against the native fixtures. Explicit cleanup also follows this
Yjs version's initial-gap behavior; redundant marks after live content can
remain until a deletion joins their formatting gap.

Install the oracle outside the source tree, build the small Mojo replay driver,
and run the Node harness from the repository root:

```sh
oracle_dir=$(mktemp -d)
driver_dir=$(mktemp -d)
npm install --prefix "$oracle_dir" --no-package-lock --no-save yjs@13.6.33
pixi run mojo build -I . tests/interop/driver.mojo -o "$driver_dir/ymo-interop"
NODE_PATH="$oracle_dir/node_modules" node tests/interop/differential.cjs "$driver_dir/ymo-interop"
rm -rf "$oracle_dir" "$driver_dir"
```

The harness requires exactly Yjs 13.6.33 and exits nonzero if any case fails.
Every expected update is generated at runtime; no machine paths or stored oracle
fixtures are required. The text concurrency seed is fixed at `0x51a7c0de`;
mixed edits use the three seeds above. Each driver invocation replays the same
native edit history, so a failed check can be reproduced without a long-lived
server. An optional third command argument filters
scenario labels, for example `"rich-text"`. Collection edits currently use integer
values; nested coverage focuses on deletion and late children, XML coverage on
named root elements, and rich text on strings, embeds, formatting, and deltas.
This is a deterministic regression suite, not exhaustive coverage of every Yjs
content type or delivery history.

The standalone native fixtures are included by `pixi run test`. To run focused
groups in one compilation, pass their paths to the test runner:

```sh
pixi run sh tests/run.sh tests/rich_text.mojo tests/format_cleanup.mojo tests/format_values.mojo tests/nested_delete.mojo tests/multi_root.mojo
```

The native suites additionally cover transactions and update observers, nested
edits and JSON, deep events, relative positions, undo scopes and retention,
GC and snapshots, permanent users, XML, binary values, numeric Any values,
JSON wire normalization, codec bounds and conversions, and inspection/logging.
`format_cleanup.mojo` checks callback order, unchanged transactions, retained
format payloads, and undo/redo against fixed Yjs fixtures; the live matrix checks
delivery permutations against newly generated oracle updates.
`format_values.mojo` checks shallow equality and proves that local restoration
and undo retain the value object identity, while decoding each format struct
creates independent objects. The JSON APIs create fresh objects on each call;
custom JavaScript equality traits and application-side object mutation are not
represented by those APIs.

To validate the native XML and typed embed checkpoints directly in Yjs,
run `NODE_PATH="$oracle_dir/node_modules" pixi run interop-exports`.
This builds both native suites and compares 106 XML serializations and 88
text deltas after applying their v1 and v2 updates to fresh Yjs documents.
Set `YMO_CHECK_EXPORTS=1` on a full native run to include the same checks
without a separate build.

## Independent Yrs exchange

With Rust and Cargo available, run `pixi run interop-yrs`. This optional
test builds a temporary Yrs 0.28.2 peer. It exercises overlapping UTF-16
replacements, dependent insertions, forward and reversed delivery, duplicates
and all four combinations of v1 and v2 sends. Every exchange compares visible
text and state vectors, then restores a fresh Yrs reader from a Ymo v2 update.
Child documents, rich text and undo are outside this Rust test.

Cargo resolves the pinned Yrs release in a temporary directory. Set
`YMO_YRS_LOCK` to an existing compatible Cargo.lock to reproduce an offline
environment together with `CARGO_NET_OFFLINE=true`. Only the tests need Cargo.

## Journal replay with Yrs

Run `pixi run interop-yrs-journal` with the same Cargo setup, a C compiler
and SQLite. The test creates two temporary databases. Yrs replays a local
seed and a delete-only row, checking that deletion leaves the vector unchanged.
In the other direction the journal receives a Yrs suffix and deletion before
the seed. An incomplete checkpoint must fail. After the missing seed arrives,
the test checks the stored packet bytes, reopens the database in another
process and verifies the checkpoint was used. Full replay and cached recovery
must agree before and after the next local edit. Yrs compares the text and
vectors after duplicate delivery and after receiving each recovered update.

This exercise covers ASCII text and v1 updates. The separate Yjs array
oracle covers concurrent array replacements and durable array recovery.

## Any wire fixtures

`node tests/interop/any_contract.cjs --print` emits the three constants for
`tests/any_contract.mojo` with the same Node setup. The live suite checks
them against lib0 and Yjs. The document stores the values in one nested
array so the data passes through the Any encoder, including undefined and
binary values. The native test also checks preserved NaN bits, signed zero,
noncanonical integers and rejected inputs.

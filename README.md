# ymo

ymo is an experimental native Mojo implementation of the Yjs document CRDT.
It reads and writes Yjs 13.6.33 updates in v1 and v2. Neither JavaScript nor
Rust is required at runtime. The [compatibility inventory](FEATURES.md)
tracks the 103 upstream exports and remaining differences.

## Two offline editors

```mojo
from ymo.doc import Doc


def main() raises:
    var left = Doc(1, "body")
    var right = Doc(2, "body")
    left.insert(0, "hi")
    right.apply_update(left.encode_update())
    left.insert(1, "L")
    right.insert(1, "R")
    var to_right = left.encode_diff_v2(right.encode_state_vector())
    var to_left = right.encode_diff_v2(left.encode_state_vector())
    left.apply_update_v2(to_left)
    right.apply_update_v2(to_right)
    right.apply_update_v2(to_right)  # redelivery
    if left.to_string() != right.to_string():
        raise Error("replicas diverged")
    print(left.to_string())
```

Use `Doc()` for an automatically generated client ID. An automatic ID rotates
when a remote update advances that client's clock. The explicit IDs above
stay fixed for reproducibility. Assign distinct IDs to independent writers.
A state vector reports integrated clocks, so a delete-only change can leave
it unchanged. Exchange the diffs even then. Missing dependencies stay pending
and are included when forwarding state.

## Using the package

Put the directory containing `ymo/` on the Mojo import path with `-I`.
Both `from ymo import Doc` and `from ymo.doc import Doc` work. To cache a
local build with Mojo 1.2, run the following from the repository root.

```sh
cache=$(mktemp -d)
pixi run mojo precompile ymo -o "$cache/ymo.mojoc"
```

Pass `-I "$cache"` when building a consumer outside this checkout. Rebuild
the cache after changing compiler versions or editing the sources.

## Working with a document

Call `doc.select_root("settings", "map")` to bind a name and direct subsequent
operations to it. Bind names consistently across peers because updates omit
root kinds. The document clock, updates and snapshots cover all roots.

| Kind | Operations |
| --- | --- |
| `text` | Insert, delete, format and apply deltas. Offsets count UTF-16 code units. |
| `array` | Read with `array_get` and `array_slice`. Write with `array_splice`, `array_push` and `array_unshift`. |
| `map` | Use `map_put` for Any values and byte buffers. Read with `map_value`, `map_entries` and `map_keys`. |
| `xml` | Insert elements, fragments, hooks and rich text. Use item IDs to edit nested content. |

Typed collection reads return `SnapshotValue` records. Their kind distinguishes
ordinary values, shared targets, subdocuments and individual surrogate units.
Use a `Target` to address a different named root or a nested collection.
`to_json_all()` projects every bound root. JSON cannot preserve all wire types.
Use v2 for relaying raw embedded values that v1 JSON cannot represent.

Text observers receive `event.text_delta`. Each `TextChange` provides an
action and length in UTF-16 units. An insert carries either `text` or an
`embed` with its original value or shared target. A retain can change marks
through `attributes`, where null removes a mark. Use these fields when
`event.payload` would lose BigInt, typed bytes, undefined or nonfinite numbers.

Use `text_delta` and `apply_text_delta` from `ymo.delta` to read and replay
typed operations. The default preserves a final newline. Passing
`sanitize=False` strips one trailing newline from a final insert at the
physical end of the sequence, matching Yjs. A shared reference points to its
original document. Replay rejects it before writing any operations.

With retained history, use `text_delta_snapshot(doc, snap, previous)` to
compare two snapshots or omit `previous` to read a single one. Use
`text_delta_previous(doc, previous)` to compare the live document with a
snapshot. A `compute_ychange` callback can supply a typed annotation for
each change. Snapshot cuts leave the source document unchanged.

Use `DetachedType` from `ymo.detached` to build a fresh value before insertion.
`clone_type` copies an integrated tree, optionally from a retained snapshot.
`insert_clone` and `set_clone` create a child. `integrate_type` fills an empty
matching destination. Text clones copy inline marks and omit whole-text
attributes. Build fresh shared embeds with `append_embed_type`. Cloning
already attached text embeds, shared XML attributes, subdocuments or XML
attributes named `__proto__` raises an error.

For inline marks, pass an Any object to `insert_with_attributes` or
`format_attributes` and read it back with `text_attributes(index)`.
`insert_embed_value` and `embed_value` preserve typed values in v2, including
nested BigInt, byte arrays and undefined fields. A string embed inserts text.
Use `insert_embed_type` for a shared child. Array and map type insertion
also accept `xml-element`, `xml-fragment`, `xml-hook` and `xml-text`.
Supply `name` for an element or hook.

The `ymo.tree` module navigates live XML nodes by `Target`. Use `first_child`,
`next_sibling` and `prev_sibling` for individual steps. `walk_xml` returns a
preorder list of descendants. `query_selector` and `query_selector_all` match
tag names with ASCII case folding. Deleted subtrees are skipped.

`set_attribute`, `get_attribute`, `get_attributes` and `remove_attribute`
act on a whole text block or XML element. These properties stay out of
inline deltas. A text event can carry both property changes and edits to
characters. A transaction capture filter sees changed parents and metadata
from direct and deep observers.

Use `transact` to group edits with an optional string origin. For a binding
with a distinct identity, create an `OriginToken` from `ymo.origin` and pass
it as `origin_token=` to transactions and update readers. Copies match the
same tracked token. Equal labels alone do not match. Track a family token
to include instances created with `family=` that token. An exception
leaves completed edits in place. `observe` follows one root and
`observe_target` follows a named or nested target. `observe_deep` receives
a batch ordered by depth. Array and XML events include `sequence_delta`.
Map events include typed old values in `keys`. The `keys_changed` list
also includes keys written and removed in the same transaction. Targets
and keys follow first-edit order. If a type observer throws, remaining
observers and update delivery run before the error escapes. Event data is
captured before garbage collection. `observe_transaction` reports transaction phases and
`observe_update` emits document-wide updates in the selected wire format.

Use `observe_edit` for a callback that needs to edit the same document. It
receives the mutable document before the event, transaction and metadata.
Edits take effect immediately. Their observers run in order after the current
transaction, even if a listener raises. Each transaction has its own delete
set. The outer update can include newly inserted structs from listener edits.

Text change values are available eagerly. Set `read_delta=True` on a
subscription to reproduce the extra transaction and redundant format
deletions that Yjs triggers when a listener reads `event.delta`. A direct
and a deep listener reading the same event trigger this only once.

## History and identity

Attach `manager(doc)` to track the selected root. Use `add_to_scope` and
`add_tracked_origin` for more targets and origins. By default a peer's
originless update stays out of local undo, and a later peer map value wins.
The optional `ignore_remote_map_changes=True` allows undo to overwrite it.
`capture_transaction` and `delete_filter` can exclude transactions or protect
individual items. `clear_undo` releases selected stacks. `destroy_undo` clears
both stacks and detaches the selected manager.

Use `manager(doc, name="alice")` to attach an independent history. Every
attached history sees eligible transactions. `select_undo_manager(doc, "alice")`
selects the one to configure, observe, undo, redo or clear. The original
history uses the empty name. `all_roots=True` includes future roots.
`track_remote=True` includes originless peer edits as in Yjs. Undo and redo
identify the originating manager and leave other histories independent.

Pass `gc=False` when creating a document whose earlier snapshots must remain
restorable. Use `doc_from_snapshot` to reconstruct the saved state. The
list snapshot helper follows Yjs block visibility, so a later append merged
into an earlier block can appear in that projection.

A `SubdocSession` from `ymo.subdocs` owns a parent and its immediate child
documents. Use `session.doc(handle)` to sync a child independently. Loading
or unloading leaves parent update bytes unchanged. Reconcile after direct
changes to the parent or child lifecycle, outside parent transactions.
Unloading or undoing a removal creates a fresh child. Stale handles fail
even if the replacement has the same GUID.

`set_user` keeps names local. `set_user_mapping` replicates names and
delete ranges in the users map. Ymo records them synchronously by default.
Pass `defer_deletes=True` and call `flush_user_data(doc)` between transactions
to produce separate attribution updates as in Yjs. The filter then sees
observer metadata. Flush before changing the writer, since a new registration
discards pending attribution. After a concurrent same-name overwrite Ymo repairs observed
client mappings and preserves historical deletes that Yjs can lose. Removing
the mapping explicitly ends recording.
A live user reader keeps the most recently observed client assignment. As
in Yjs, a late reader resolves duplicate assignments in map iteration order.
Transport, persistence and awareness are left to consumers.

## Input limits

Any values support 128 levels, counting the outer value and the leaf.
For example, 127 arrays around a number are valid. The reader and collection
builders reject deeper values.

When converting v2 to v1, Yjs can coerce a non-string child GUID by joining
an array or an object with inherited array properties. A forged length can
turn a small input into a large string. Ymo limits each join to 65,536 slots.
Nested joins share a UTF-8 output budget of 1 MiB or 72 bytes plus four
times the byte length of the stored Any text, whichever is smaller.
The text of a container is its hex-encoded payload. Ordinary string GUIDs
bypass the join limits. Conversion rejects invalid property assignments
even in options that are overwritten or discarded.

## Verification

Pixi selects Mojo 1.1 or newer within the 1.x series. These tests ran on Mojo 1.2.0. Run from the repository root.

```sh
pixi run test
pixi run mojo run -I . tests/update_ranges.mojo
```

The first command builds and runs all native suites. The second runs one
suite directly. The [live interoperability tests](tests/interop/README.md)
also require Node and exactly Yjs 13.6.33, installed outside the checkout.

```sh
oracle=$(mktemp -d)
npm install --prefix "$oracle" --no-package-lock --no-save yjs@13.6.33
NODE_PATH="$oracle/node_modules" pixi run interop
NODE_PATH="$oracle/node_modules" pixi run interop-exports
```

The fixture suite checks canonical bytes. The live tests exchange updates
in both directions and compare replicated state under reordered and duplicate
deliveries. Equivalent updates can have different block boundaries. This
library is still under development. Review the inventory before relying on
an API or treating remote input as trusted.

For a separate Rust interoperability check, run `pixi run interop-yrs` with Cargo installed. It builds a temporary Yrs 0.28.2 peer.

See the [compiler checks](experiments/compiler/README.md) for the isolated
scalar union trial and [store measurements](experiments/store/README.md)
for the compaction workload. The [formula example](tests/formula_collaboration.mojo)
shares text, dataset identity and settings. It keeps evaluation and cursors
local and tests selective undo after reconnecting.

## Durable array trial

The [SQLite journal](JOURNAL.md) stages local edits, recovers saved updates
and checks retries against durable receipts. Run `pixi run --locked test-journal`
and `pixi run --locked experiments/local_sync/run.sh` for the separate storage
and two-process checks. Run
`pixi run interop-yrs-journal` to replay journal rows and recovered text
against Yrs. The core document API does not require SQLite.

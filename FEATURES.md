# Yjs 13.6.33 compatibility

The table covers the public exports of Yjs 13.6.33. **Present** means the
described Mojo behavior has executable coverage. **Partial** means an
identified in-scope behavior remains open. Neither label promises that a
JavaScript class has a one-to-one Mojo counterpart or that every input is
interoperable. The names below follow the upstream exports for lookup.

Of 103 exports, 103 are present and 0 are partial.

## Verification

- `tests/text.mojo` covers wire fixtures, edits, events and document helpers.
- `tests/interop` runs deterministic exchanges against a live, version-checked Yjs installation.
- `tests/update_ranges.mojo`, `tests/update_codec.mojo` and `tests/wire_bounds.mojo` exercise both encodings and malformed inputs.
- `tests/multi_root.mojo`, `tests/nested_edit.mojo`, `tests/nested_delete.mojo` and `tests/nested_json.mojo` cover shared structure and projection.
- `tests/collections.mojo`, `tests/array_replace.mojo`, `tests/sequence_delta.mojo` and `tests/key_changes.mojo` cover collection ordering, typed values and callbacks.
- `tests/observer_order.mojo`, `tests/transaction_phases.mojo`, `tests/deep_events.mojo` and `tests/update_observer.mojo` check transaction boundaries and notifications.
- `tests/undo_options.mojo`, `tests/undo_events.mojo`, `tests/undo_scope.mojo` and `tests/undo_regression.mojo` cover history and retention.
- `tests/attributes.mojo`, `tests/text_changes.mojo`, `tests/typed_text.mojo`, `tests/non_json.mojo` and `tests/format_values.mojo` check text properties, inline marks, typed embeds and wire preservation.
- `tests/xml_rich.mojo` and `tests/typed_embed.mojo` exercise XML, shared-type embeds and observer payloads. `tests/interop/exports.cjs` reads their emitted updates with Yjs.
- `tests/reentrant.mojo`, `tests/delta_read.mojo`, `tests/origin_tokens.mojo`, `tests/undo_managers.mojo` and `tests/deferred_users.mojo` cover listener edits, cleanup, origins and independent histories.
- `tests/snapshot_delta.mojo`, `tests/typed_delta.mojo`, `tests/detached.mojo`, `tests/subdoc_sessions.mojo` and `tests/search_markers.mojo` cover typed history, detached trees, child identity and cached insertion.
- `tests/conversion.mojo`, `tests/conversion_edges.mojo` and `tests/content_json.mojo` check v2 to v1 materialization, input limits and malformed child options.
- `pixi run interop-yrs` checks concurrent text edits and redelivery against Yrs 0.28.2 in both update formats.
- Other suites check numeric values, user attribution, relative positions, subdocuments and snapshot restoration.

## Exports

| Export | Disposition | Implemented behavior and limits |
| --- | --- | --- |
| `Doc` | present | Named roots, automatic or pinned client IDs, GC, lifecycle and sync events, update subscriptions and child documents. observe_edit allows immediate edits with FIFO event delivery. |
| `Transaction` | present | Before and after clocks, delete ranges, first-touch targets and keys, changed parents, manager identity and metadata. Supports string and token origins. Nested apply retains the outer origin and marks it remote. |
| `transact` | present | Accepts an edit list or a Mojo function. Nested edits form one outer event. Returns only the transaction’s new structs and deletions, or an empty byte list for a no-op. |
| `Text` | present | UTF-16 edits, typed marks and embeds, whole-text properties, nested text and shared-type embeds. Typed deltas support both sanitize modes, historical comparisons and custom change annotations. |
| `Array` | present | Typed indexed reads, slices, splice, push, unshift, binary, Any values, subdocuments and shared types. Supports nested targets. Inserting at the end and pushing can choose different origins after deletion. |
| `Map` | present | Typed reads, ordered keys, entries, size, clear, per-key conflicts, binary, Any values, subdocuments and shared types. Iteration uses a snapshot in each peer’s integration order. |
| `XmlFragment` | present | The xml root. Its name is the root string, and an empty fragment encodes 0000. A nested fragment is type ref 4. to_string joins the live children and adds no tag of its own. Deleted children are omitted. The tree module provides first-child and sibling navigation, preorder walking and ASCII tag queries. There is no DOM. |
| `XmlElement` | present | A name, attributes, and children. to_string is <name attrs>children</name>. The name in the string is the stored name lowercased for ASCII. The stored name and xml_name stay as written. Attributes are the live keys, sorted by name. Each attribute is a space, the key, =", the value, and ". Values are not escaped. Deleted attributes are omitted. There is still no DOM. |
| `XmlText` | present | Inline marks, whole-text properties, typed deltas, nested types, sibling navigation and rendering. Detached clones preserve rich content and omit whole-text attributes like Yjs. Existing shared embeds require a fresh detached value. |
| `XmlHook` | present | A named map inside the fragment. to_string is the fifteen characters [object Object]. There is still no DOM. |
| `YEvent` | present | Direct and batched deep observations with relative paths, typed key changes and sequence item sets captured before GC. Detached text deltas are eager. Set read_delta=True to request the cleanup side effects of reading the JS getter. |
| `YTextEvent` | present | `Event.text_delta` carries typed insert, retain and delete operations alongside whole-text key changes. Attributes and embeds preserve Any values and shared target IDs. The JSON payload remains lossy. Events are eager as described under YEvent. |
| `YArrayEvent` | present | sequence_delta groups typed inserted values, retain and delete counts. added and deleted hold block copies. Tests cover BigInt properties, byte arrays, nested types, subdocuments, transient edits and remote delivery. |
| `YMapEvent` | present | keys maps each changed key to an add, update or delete action. Old values preserve binary, undefined and shared IDs even after collection. Insert-then-delete within one transaction is omitted. |
| `YXmlEvent` | present | child_list_changed and keys_changed distinguish sequence edits from touched attributes. Typed deltas retain child IDs. Combined edits include transient keys in attributesChanged while omitting them from final key changes. XML text and hooks use text and map events. |
| `Item` | present | Integration, split, merge, deletion, redo links and undo retention in Block. Bounded search markers accelerate array and XML insertions. Typed text scans reconstruct active marks without a cache. |
| `AbstractStruct` | present | struct_at reports the client's containing struct with start clock, length and deletion state. get_item returns a detached block. |
| `GC` | present | Unlinked deleted ranges contribute to integrated clocks and delete sets. V1 and v2 relay, split, merge and conversion are tested. |
| `Skip` | present | Gaps survive merge, diff and conversion. Skip advances decoded clocks without integrating missing data. |
| `ContentString` | present | UTF-16 length and the U+FFFD surrogate split. Formatting is a separate content ref. |
| `ContentDeleted` | present | Length-only content ref 1. Local delete with gc on produces it. |
| `ContentJSON` | present | Raw JSON strings on an array, including the word undefined, merged and split by element, not parsed. |
| `ContentBinary` | present | Individual byte buffers in maps and arrays, preserved by v1, v2 and undo. |
| `ContentEmbed` | present | Value embeds occupy one visible position and stay out of plain text. insert_embed_value and embed_value preserve typed Any values in v2. JSON projection can be lossy, and v1 cannot serialize BigInt. |
| `ContentFormat` | present | Non-countable keyed marks, null terminators, shallow comparison, identity and restoration. insert_with_attributes, format_attributes and text_attributes use typed Any values on root and nested text. |
| `ContentType` | present | One countable item for each of the seven shared type references. Array, map and text insertion preserve XML names. Coverage includes nested editing, child IDs, recursive deletion, GC, undo and v1/v2 relays. |
| `ContentAny` | present | Undefined, null, booleans, signed integers, float32, float64, signed 64-bit BigInt, strings, byte arrays, objects and arrays. JSON cannot encode BigInt. |
| `ContentDoc` | present | GUID and options travel in parent updates. Independent child documents use session handles with generations. Supports lazy loading, unload, replacement and undo. Reconcile direct lifecycle changes between parent transactions. |
| `AbstractType` | present | Named roots, nested targets, parent traversal, observers and owned preliminary trees for all seven shared types. Cloning and integration allocate fresh identities. Reuse of attached embeds and subdocuments is excluded. |
| `getTypeChildren` | present | type_children walks the root from the start pointer and follows right neighbors. nested_type_children does the same for the list inside a nested type item. Each child is client, clock, length, and deleted, in list order. Deleted items and format marks are included. Map keys are not. A map type with only keys has an empty child list. A parent item that is not a type raises. |
| `ID` | present | client and clock, both >= 0, with equality. |
| `createID` | present | create_id. |
| `compareIDs` | present | Yjs returns boolean equality and treats two nulls as equal. ymo has that equality, plus compare_ids which orders by client then clock. |
| `getState` | present | Doc.state(client) is the next clock of the last integrated block, or 0, and pending blocks are excluded. |
| `findIndexSS` | present | find_index_ss returns the containing block index in a client's integrated list. |
| `getItem` | present | get_item returns a copy of the containing block without splitting it. |
| `getItemCleanStart` | present | Splits so a clock starts a block. Covered by the middle-insert and emoji fixtures. |
| `getItemCleanEnd` | present | Splits so a clock ends a block. Covered by those same fixtures. |
| `isDeleted` | present | DeleteSet.is_deleted. Item deletion is a flag on the block. |
| `createDeleteSet` | present | Empty DeleteSet encodes as one 0 byte. |
| `createDeleteSetFromStructStore` | present | create_delete_set_from_store reads sorted integrated deletions, excluding pending ranges. |
| `mergeDeleteSets` | present | Touching ranges merge. Tested on the delete-set object. |
| `equalDeleteSets` | present | Compared by client id, not insertion order. |
| `iterateDeletedStructs` | present | deleted_structs reads only the delete set from a v1 update and ignores the update's structs. It reports each struct whose clock range overlaps a delete range, in delete-set order, as client, clock, length, and whether that struct is deleted. A struct does not have to be deleted to be reported. A client with no structs is skipped. A range whose clock is at or past that client's state is skipped. A range that starts inside an item reports the split piece Yjs would pass to the callback. A GC struct is not split, so a shorter range still reports the GC struct's full length. The document's text, values, and encode_update stay unchanged, and a GC struct does not gain a delete set. |
| `applyUpdate` | present | Integrates v1 structs and deletes across roots, revisits delayed dependencies until stable and ignores duplicates. |
| `readUpdate` | present | read_update accepts standalone v1 bytes or consumes a single update from a caller-owned UpdateDecoderV1, with optional origin. |
| `encodeStateAsUpdate` | present | encode_update and encode_diff include pending structs, gaps and deletes alongside integrated state. |
| `encodeStateVector` | present | Doc.encode_state_vector writes a v1 count, then each integrated client and its next clock in descending id order, and omits pending structs. |
| `decodeStateVector` | present | decode_state_vector reads client and clock pairs in any order, and re-encoding that map writes clients in descending id order. |
| `decodeUpdate` | present | decode_update reads a v1 update and does not apply or integrate it. It reports structs in file order as client, clock, length, and content ref. GC is content ref 0. Skip is content ref 10. It also reports the delete ranges as client, clock, and length. Writing that decoded value back produces the same bytes. A skip is written back as a skip, not dropped. A GC struct is written back with no delete-set entry. It does not call try_gc. |
| `UpdateEncoderV1` | present | Standalone ymo.update_codec primitive API for v1 IDs, lengths, strings, keys, Any, JSON, buffers and delete ranges. |
| `UpdateDecoderV1` | present | Standalone ymo.update_codec primitive API for v1 IDs, lengths, strings, keys, Any, JSON, buffers and delete ranges. |
| `mergeUpdates` | present | merge_updates unions v1 updates without integrating, so adjacent pieces stay separate structs. Per client it keeps clock-ordered coverage, slices a partial overlap the way encode_diff does, leaves a gap unfilled, writes clients in descending id order, and merges delete sets. |
| `diffUpdate` | present | diff_update slices raw v1 bytes against a state vector without applying them to a document. |
| `parseUpdateMeta` | present | parse_update_meta reads an update's structs in file order and reports each client once, in the order it first appears. from is the clock of that client's first struct, including a struct that starts after 0. to is the end of that client's last struct, its clock plus its length. A skip counts in the span, and a later struct still extends to across a gap. The delete set is parsed and ignored. |
| `encodeStateVectorFromUpdate` | present | encode_state_vector_from_update walks an update's structs and writes each client, in first-seen order, whose first struct starts at clock 0, with the end of that contiguous prefix. A skip at clock 0 sets the clock and later structs on that client do not extend it. The delete set is not included. |
| `logUpdate` | present | Compact summaries or detailed deterministic diagnostics for v1 structs, origins, content, GC, skips and delete ranges. |
| `obfuscateUpdate` | present | Supports formatting, subdocs and yxml switches. Root names, clocks and document structure remain visible. |
| `applyUpdateV2` | present | V2 decoding uses the same integration, pending and event machinery as v1. |
| `readUpdateV2` | present | read_update_v2 accepts standalone v2 bytes or an initialized UpdateDecoderV2, preserving trailing fields for its caller. |
| `encodeStateAsUpdateV2` | present | encode_update_v2 and encode_diff_v2 write full or differential state including pending coverage. |
| `decodeUpdateV2` | present | Decodes v2 structs, skips and delete ranges without integrating. |
| `UpdateEncoderV2` | present | Standalone ymo.update_codec primitive API for v2 IDs, lengths, strings, keys, Any, JSON, buffers and delete ranges. |
| `UpdateDecoderV2` | present | Standalone ymo.update_codec primitive API for v2 IDs, lengths, strings, keys, Any, JSON, buffers and delete ranges. |
| `mergeUpdatesV2` | present | Unions overlapping and gapped client ranges and delete sets without creating a document. |
| `diffUpdateV2` | present | Slices raw v2 bytes at state-vector clocks and preserves delete ranges. |
| `parseUpdateMetaV2` | present | Reports first and ending clocks including gaps. |
| `encodeStateVectorFromUpdateV2` | present | Reports contiguous coverage beginning at zero and stops at the first gap. |
| `logUpdateV2` | present | Compact summaries or detailed deterministic diagnostics for v2 updates, including rich values and nested references. |
| `obfuscateUpdateV2` | present | Same option switches and disclosure limits as v1. |
| `convertUpdateFormatV1ToV2` | present | Transcodes decoded structs and delete sets directly, including unresolved ranges, skips and GC. |
| `convertUpdateFormatV2ToV1` | present | Transcodes without integration. Normalizes Any values, child options, parent flags and delete order. Preserves escaped legacy lone surrogates. Rejects invalid property assignments and values that v1 JSON cannot represent. Array-like GUID joins have slot and output limits documented in README. Plain string GUIDs bypass these limits. |
| `UndoManager` | present | Named independent histories, timed capture, document or type scope, origin and delete filters, map overwrite options, metadata, stack events and selective clear. GC respects overlapping claims. Set track_remote=True to include originless remote edits. |
| `RelativePosition` | present | Item, named root or nested type plus association. Anchors follow redone items by default. |
| `AbsolutePosition` | present | absolute_position returns target, index and association. absolute_index is the integer-only convenience form. |
| `createRelativePositionFromTypeIndex` | present | relative_from_index and nested_relative_from_index anchor at UTF-16 or element offsets, including end positions. |
| `createRelativePositionFromJSON` | present | relative_from_json reads one object. A missing assoc is 0. A missing type, tname, or item stays absent. An empty string tname is a root. |
| `createAbsolutePositionFromRelativePosition` | present | Resolves item chains, named and nested ends, deleted positions and optional follow-redone behavior. Missing anchors raise. |
| `compareRelativePositions` | present | relative_equal. Root names, item ids, type ids, and assocs match. Absent ids match only when both sides are absent. |
| `relativePositionToJSON` | present | relative_to_json writes one object with no spaces. Keys stay in the order type, tname, item, assoc, and a key whose id or root is absent is omitted. type and item are client and clock. assoc is always written, including 0 and -1. |
| `encodeRelativePosition` | present | Tags 0, 1 and 2 encode item IDs, root names and nested type IDs, followed by signed association. |
| `decodeRelativePosition` | present | Reads all three forms and legacy encodings without association. |
| `Snapshot` | present | Delete set followed by the state vector. |
| `emptySnapshot` | present | empty_snapshot encodes as 0000. |
| `createSnapshot` | present | create_snapshot stores a delete set and client clocks. |
| `snapshot` | present | Captures integrated state and deletions. Unresolved pending data is excluded. |
| `encodeSnapshot` | present | Writes the delete set, then the state vector. Clients in each part stay in descending id order. |
| `decodeSnapshot` | present | Reads a delete set, then a state vector, and raises on trailing bytes. |
| `encodeSnapshotV2` | present | encode_snapshot_v2 writes the delete set in v2 form, then the state vector. A v2 length is one less than the stored length. An empty delete set is a single 0, so a snapshot with no deletes matches v1. |
| `decodeSnapshotV2` | present | decode_snapshot_v2 reads a v2 delete set into absolute ranges, then the state vector, and raises on trailing bytes. |
| `equalSnapshots` | present | True when the delete sets match by client id and the clocks match by client id, regardless of list order. |
| `snapshotContainsUpdate` | present | snapshot_contains_update reads a v1 update and does not integrate it. It is true only when every struct, including a skip and a GC, ends at or before that client's snapshot clock, which is 0 when the client is absent: the clock is at least the struct's written clock plus its written length. Merging the snapshot delete set with the update delete set must leave the snapshot delete set unchanged, so the update's deletes are already covered. A delete-only update has no structs. An empty update is contained in every snapshot. |
| `createDocFromSnapshot` | present | Replays retained history through the snapshot’s clock limits and delete set. Requires gc=False on the source and rejects unavailable clocks. |
| `typeListToArraySnapshot` | present | Typed block-level projection including binary, shared references, child documents and UTF-16 units. A merged block can extend beyond the snapshot clock, as in Yjs. Use doc_from_snapshot for exact restoration. |
| `typeMapGetSnapshot` | present | Resolve historical entries at a named or nested target. Missing keys return an undefined value. The older Any-only map_get_snapshot convenience function raises for absent keys. |
| `typeMapGetAllSnapshot` | present | Return historical key/value pairs, including explicit undefined values. Includes binary, nested types and child documents. |
| `findRootTypeKey` | present | find_root_type_key resolves a registered root target even when a different root is selected. |
| `cleanupYTextFormatting` | present | Automatic remote and explicit transactional cleanup. Tested across GC modes, duplicate deliveries, concurrent marks and undo. Follows Yjs initial-gap behavior without invoking a lazy event getter. |
| `tryGc` | present | Collect deleted items using the document policy or explicit ranges and a filter, release payloads and replace deleted descendants with GC structs. Undo can keep items alive. |
| `PermanentUserData` | present | Replicated client mappings and filtered local deletes. Supports synchronous recording or separate writes through flush_user_data. Concurrent same-name replacement preserves observed mappings and historical deletes that Yjs can lose. |
| `isParentOf` | present | root_is_parent_of and is_parent_of walk from the child item through parent items. A root list item is a child of the root. An item whose parent is a nested type is a child of that type and of every ancestor, including the root. A type is not a parent of its own item. A missing child is false. Map keys are not list children, but they count for the parent walk. |
| `AbstractConnector` | present | connector borrows a document, accepts an optional Any awareness value, and supports on, once, off, emit and destroy. Transports and awareness protocols are separate. |
| `logType` | present | Compact or detailed text diagnostics for a selected root or nested target. Includes detached content and item-level information. |

## Properties shared across exports

The export count does not count these properties a second time. The last
column names executable suites in [tests](tests/), without the `.mojo` suffix.

| Property | Observable behavior | Checks |
| --- | --- | --- |
| Client ID and root names | An automatic ID rotates after a collision. A pinned ID stays fixed. Named roots share a client clock. Their kinds must agree across peers. | `identity`, `multi_root` |
| Item ID and length | A client and starting clock identify each block. String length counts UTF-16 units and Any length counts entries. Binary, embed and format items each take one clock. | `text`, `inspection`, `binary` |
| Surrogate split | A cut between the two units of a supplementary character replaces the separated halves with U+FFFD. | `text` |
| Origins, parent and key | An item without origins transmits its parent and any map key. Otherwise integration resolves the parent and key from its neighbors. Replacing a deleted array element stops before the tombstone. | `array_replace`, `nested_edit`, `v2_relay` |
| Left and right neighbors | Concurrent insertions use origins and client order to resolve a shared gap. Cached array and XML searches must choose the same origins as a traversal from the head. | `search_markers`, `collections`, `text` |
| Deleted content | Tombstones retain ordering information. Collection can release values and turn deleted descendants into GC ranges. A filter or undo history can retain content. | `gc_snapshot`, `nested_delete`, `undo_managers` |
| Delete sets and struct blocks | Integrated delete ranges coalesce when they touch. The wire groups structs by client and writes each group's starting clock. GC advances state. Skip represents a gap. | `delete_set`, `update_ranges`, `update_codec` |
| State and pending prefixes | The state vector records the next integrated clock per client. A missing prefix delays integration. Full exports can relay pending data to another peer. | `v2_relay`, `update_ranges`, `text` |
| Duplicate delivery and merging | Known clock ranges are skipped. A partially known update can contribute its suffix. Compatible adjacent blocks can merge without changing the visible result. | `text`, `update_ranges`, `search_markers` |
| Document and child lifecycle | GUID, collection ID, metadata, load flags, sync and destruction belong to document state. The parent update carries child identity and options. The child has its own update stream. | `lifecycle`, `nested_subdocs`, `subdoc_sessions` |
| Transactions and observers | Transactions expose clocks, deletes, changed targets and parents, origin and metadata. Deep events carry a target, current target and relative path. | `transaction_phases`, `deep_events`, `origin_tokens`, `update_observer` |
| History and snapshots | Capture timeouts group eligible edits. Undo stacks stay local. Snapshots include GC ranges. Restoring historical values requires retained history. | `undo_regression`, `undo_scope`, `gc_snapshot`, `update_ranges` |
| Wire values and type references | Both codecs handle signed 64-bit BigInt and the seven shared type references numbered 0 through 6. Use v2 to preserve typed embedded values that JSON cannot express. | `bigint`, `typed_embed`, `xml_rich`, `conversion_edges` |
| User attribution and connectors | User mappings and delete sets can replicate as nested items. The connector borrows a document and dispatches local events. The caller supplies any transport. | `users`, `deferred_users`, `connector` |

## Excluded

| Item | Reason |
| --- | --- |
| Awareness | `y-protocols`, not `yjs/src`. |
| Sync step 1 and 2 framing | `y-protocols`. The document update those frames carry is in scope. |
| Network providers | The caller chooses a transport. |
| Browser DOM, console object identity and JS class layout | The native equivalents use Mojo values, targets and callbacks. |
| Copying Yjs or Yrs source into this repo | The tag is the specification. The code here is original. |

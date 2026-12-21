# ymo

Native Mojo implementation of the Yjs collaborative CRDT.

The byte target is Yjs 13.6.33 update v1. Yrs is a test oracle, not a dependency. [FEATURES.md](FEATURES.md) is the inventory of that surface: every public export from `src/index.js` at that tag, and whether this tree implements it.

This tree implements one named text root. `Doc.insert`, `Doc.delete`, and `Doc.apply_update` speak update v1 for string content and deleted content. Text indexes are UTF-16 code units. A split inside a surrogate pair follows the Yjs replacement rule. Concurrent inserts use the Yjs 13.6.33 integrate rule. A missing same-client prefix stays pending until it arrives. Adjacent inserts from one client merge, which is what makes the encoded bytes match Yjs.

```mojo
var doc = Doc(1, "text")
doc.insert(0, "hi")
var update = doc.encode_update()
```

Not in this tree yet: maps, arrays, XML, rich-text attributes, update v2, relative positions, snapshots, undo, garbage collection into `GC` structs, and nested types. The ledger says so one by one.

Mojo 1.1. Tests, from this directory:

```
mojo run -I . tests/binary.mojo
mojo run -I . tests/delete_set.mojo
mojo run -I . tests/text.mojo
```

`pixi run test` runs those three. The text tests compare encoded updates with bytes produced by Yjs 13.6.33.

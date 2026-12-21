# ymo

Native Mojo implementation of the Yjs collaborative CRDT.

The byte target is Yjs 13.6.33 update v1. Yrs is a test oracle, not a dependency. [FEATURES.md](FEATURES.md) is the inventory of that surface: every public export from `src/index.js` at that tag, and whether this tree implements it.

Each document in the examples uses one named root. For text, `Doc.insert`, `Doc.delete`, and `Doc.apply_update` speak update v1 for string content and deleted content. Text indexes are UTF-16 code units. A split inside a surrogate pair follows the Yjs replacement rule. Concurrent inserts use the Yjs 13.6.33 integrate rule. A missing same-client prefix stays pending until it arrives. Adjacent inserts from one client merge, which is what makes the encoded bytes match Yjs.

```mojo
var doc = Doc(1, "text")
doc.insert(0, "hi")
var update = doc.encode_update()
```

The [durable array trial](JOURNAL.md) covers transaction staging, SQLite
recovery, duplicate requests, offline edits and a local two-process exchange.
Its provider is optional. The codec and simulated peers need no SQLite link.

From this directory, run `pixi run --locked test` for the binary, delete set,
document and simulated peer suites. The lockfile selects Mojo 1.2.0 on
macOS arm64. For the separate persistence checks, run
`pixi run --locked test-journal`.

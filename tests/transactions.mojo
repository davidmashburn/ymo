from std.collections import Dict, List
from ymo.doc import Doc, Event, Transaction, Edit, insert_edit, transact, last_transaction, apply_delta, text_event, any_int


def record(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if not event.current_target.is_root() or event.current_target.root != event.target.root:
        raise Error("wrong root")
    if "seen" in meta:
        raise Error("duplicate callback")
    meta["seen"] = event.path
    meta["payload"] = event.payload
    meta["origin"] = txn.origin


def main() raises:
    var source = Doc(1)
    var token = source.observe(record)
    var edits = List[Edit]()
    edits.append(insert_edit(0, "a"))
    edits.append(insert_edit(1, "bc"))
    var update = transact(source, edits, String("editor"))
    var local = last_transaction(source)
    if not local.local or not local.has_origin or local.meta["origin"] != "editor":
        raise Error("local origin")
    if len(local.changed) != 1 or not local.changed[0].is_root() or local.meta["seen"] != "[]":
        raise Error("root change")
    local.meta["origin"] = "detached"
    if last_transaction(source).meta["origin"] != "editor":
        raise Error("metadata escaped")
    source.unobserve(token)
    apply_delta(source, '[{"delete":1},{"insert":"X"}]')
    if "seen" in last_transaction(source).meta or source.to_string() != "Xbc":
        raise Error("unobserve")
    if text_event(source) != '[{"delete":1},{"insert":"X"}]':
        raise Error("delta event " + text_event(source))
    var peer = Doc(2)
    _ = peer.observe(record)
    peer.apply_update(update, String("peer"))
    var remote = last_transaction(peer)
    if remote.local or remote.meta["origin"] != "peer" or remote.meta["payload"] != '[{"insert":"abc"}]':
        raise Error("remote origin")
    peer.apply_update(update, String("duplicate"))
    if last_transaction(peer).origin != "peer":
        raise Error("duplicate notified")
    peer.apply_update_v2(source.encode_update_v2(), String("sync"))
    if last_transaction(peer).origin != "sync" or len(last_transaction(peer).deletes) != 1:
        raise Error("v2 transaction")
    var tree = Doc(3, "array", "array")
    var parent = tree.insert_type(0, "map")
    _ = tree.observe(record, True)
    tree.nested_map_set(3, parent, "k", any_int(7))
    var nested = last_transaction(tree)
    if nested.meta["seen"] != "[0]" or nested.meta["payload"] != '{"k":{"action":"add"}}':
        raise Error("nested map")
    var dictionary = Doc(4, "map", "map")
    var child = dictionary.map_set_type("key", "text")
    _ = dictionary.observe(record, True)
    dictionary.nested_insert(4, child, 0, "hi")
    if last_transaction(dictionary).meta["seen"] != '["key"]':
        raise Error("nested path")

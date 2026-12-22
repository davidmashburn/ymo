from std.collections import Dict
from ymo.any import ANY_BIGINT, _from_hex, _to_hex, any_bytes, any_bytes_data, any_child
from ymo.any import any_bigint, any_int, any_null, any_object
from ymo.doc import Doc, Event, Transaction, last_transaction, transact
from ymo.doc import SNAP_TYPE, SNAP_SUBDOC, DELTA_INSERT, DELTA_DELETE, DELTA_RETAIN


def changes(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    var delta = event.sequence_delta.copy()
    if len(delta) != 3 or delta[0].action != DELTA_RETAIN or delta[0].length != 1:
        raise Error("sequence retain")
    if delta[1].action != DELTA_INSERT or delta[1].length != 5 or len(delta[1].values) != 5:
        raise Error("sequence insert")
    if delta[2].action != DELTA_DELETE or delta[2].length != 1 or len(delta[2].values) != 0:
        raise Error("sequence delete")
    var values = delta[1].values.copy()
    var count = any_child(values[0].value, 0)
    if count.tag != ANY_BIGINT or count.number != 1 or _to_hex(any_bytes_data(values[1].value)) != "00ff":
        raise Error("inserted value types")
    if values[2].value.tag != any_null().tag or values[3].kind != SNAP_TYPE or values[4].kind != SNAP_SUBDOC:
        raise Error("shared value types")
    var target = values[3].target.value()
    if target.client != 1 or target.clock != 6 or target.root != "a" or values[4].subdoc.value().guid != "child":
        raise Error("shared value identities")
    meta["seen"] = "yes"


def edit(mut doc: Doc) raises:
    _ = doc.array_splice(1, 1, [any_object(["count"], [any_bigint(1)]), any_bytes(_from_hex("00ff")), any_null()])
    _ = doc.insert_type(4, "map")
    doc.insert_subdoc(5, "child", any_object([], []))


def main() raises:
    # Yjs 13.6.33 reports retain, insert, delete for this replacement.
    var doc = Doc(1, "a", "array")
    doc.array_push([any_int(1), any_int(2), any_int(3)])
    var peer = Doc(2, "a", "array")
    peer.apply_update(doc.encode_update())
    _ = doc.observe(changes)
    _ = peer.observe(changes)
    var update = transact(doc, edit)
    peer.apply_update(update)
    if last_transaction(doc).meta["seen"] != "yes" or last_transaction(peer).meta["seen"] != "yes":
        raise Error("missing array callback")

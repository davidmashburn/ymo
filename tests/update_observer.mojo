from std.collections import Dict, List
from ymo.any import _to_hex, _from_hex
from ymo.doc import Doc, Transaction, last_transaction, transact


def on_v1(data: List[UInt8], txn: Transaction, mut meta: Dict[String, String]) raises:
    if "v1" in meta or not txn.has_origin:
        raise Error("duplicate callback or absent origin")
    meta["v1"] = _to_hex(data)


def on_v2(data: List[UInt8], txn: Transaction, mut meta: Dict[String, String]) raises:
    meta["v2"] = _to_hex(data)


def change(mut doc: Doc) raises:
    doc.insert(0, "abcd")
    doc.delete(0, 1)
    doc.insert(1, "x")


def no_change(mut doc: Doc) raises:
    doc.delete(0, 0)


def fail(mut doc: Doc) raises:
    doc.delete(0, 1)
    raise Error("interrupted")


def main() raises:
    var source = Doc(1)
    var token = source.observe_update(on_v1)
    _ = source.observe_update(on_v2, True)
    var first = transact(source, change, String("editor"))
    var txn = last_transaction(source)
    if txn.meta["v1"] != _to_hex(first):
        raise Error("wrong transaction update")
    var peer = Doc(2)
    _ = peer.observe_update(on_v1)
    peer.apply_update_v2(_from_hex(txn.meta["v2"]), String("network"))
    var received = last_transaction(peer)
    if peer.to_string() != "bxcd" or received.local or received.origin != "network":
        raise Error("v2 relay")
    if received.meta["v1"] != txn.meta["v1"]:
        raise Error("remote observer")
    _ = transact(source, no_change)
    if len(last_transaction(source).meta) != 0:
        raise Error("spurious update")
    try:
        _ = transact(source, fail, String("undo"))
    except e:
        if String(e) != "interrupted":
            raise e
    else:
        raise Error("lost operation error")
    var deletion = last_transaction(source)
    if deletion.origin != "undo":
        raise Error("lost origin")
    peer.apply_update(_from_hex(deletion.meta["v1"]), String("network"))
    if peer.to_string() != "xcd":
        raise Error("delete-only relay")
    source.unobserve(token)
    source.insert(0, "z")
    var last = last_transaction(source)
    if "v1" in last.meta or "v2" not in last.meta:
        raise Error("unsubscribe")

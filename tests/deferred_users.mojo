"""Yjs PermanentUserData schedules an independent write for each local delete."""
from std.collections import List, Dict
from ymo.doc import Doc, Transaction, AFTER_TRANSACTION, set_user_mapping, flush_user_data
from ymo.doc import last_transaction, user_of_deleted, transact, delete_edit
from ymo.any import _to_hex
from ymo.delete_set import DeleteSet


def packets(data: List[UInt8], txn: Transaction, mut meta: Dict[String, String]) raises:
    var hex = _to_hex(data)
    if len(txn.deletes) > 0:
        var expected = "00012f010401" if txn.deletes[0].clock == 4 else "00012f010501"
        if hex != expected:
            raise Error("combined attribution and deletion " + hex)
    else:
        var expected = "01012f0703002f0205012f01040100" if txn.before_clients[0].clock == 7 else "01012f08832f0705012f01050100"
        if hex != expected or txn.changed[0].root != "users":
            raise Error("wrong attribution packet " + hex)
    meta["packet"] = hex


def tag(phase: String, txn: Transaction, mut meta: Dict[String, String]) raises:
    if phase == AFTER_TRANSACTION:
        meta["filter"] = txn.origin


def accepted(txn: Transaction, deletes: DeleteSet) -> Bool:
    return txn.meta.get("filter", "") == "yes" and len(txn.changed_parents) > 0


def main() raises:
    var doc = Doc(47)
    set_user_mapping(doc, 47, "writer", defer_deletes=True)
    doc.insert(0, "abc")
    _ = doc.observe_update(packets)
    doc.delete(0, 1)
    doc.delete(0, 1)
    if user_of_deleted(doc, 47, 4) != "" or doc.store.state(47) != 7:
        raise Error("early metadata")
    if flush_user_data(doc) != 2 or flush_user_data(doc) != 0:
        raise Error("did not deliver queued transactions exactly once")
    if last_transaction(doc).meta.get("packet", "") != "01012f08832f0705012f01050100":
        raise Error("missing final packet")
    var peer = Doc(48)
    set_user_mapping(peer, 48, "peer", defer_deletes=True)
    peer.apply_update_v2(doc.encode_update_v2())
    if flush_user_data(peer) != 0 or user_of_deleted(peer, 47, 5) != "writer":
        raise Error("replicated deletion was attributed locally")
    var a = Doc(49)
    set_user_mapping(a, 49, "author", filter=accepted, defer_deletes=True)
    _ = a.observe_transaction(tag)
    a.insert(0, "abcd")
    _ = transact(a, [delete_edit(0, 1)], String("no"))
    _ = transact(a, [delete_edit(0, 1)], String("yes"))
    if flush_user_data(a) != 1 or user_of_deleted(a, 49, 4) != "" or user_of_deleted(a, 49, 5) != "author":
        raise Error("filter missed observer metadata")
    _ = transact(a, [delete_edit(0, 1)], String("yes"))
    set_user_mapping(a, 49, "replacement", defer_deletes=True)
    if flush_user_data(a) != 0 or user_of_deleted(a, 49, 6) != "":
        raise Error("reassigned queued deletion")
    a.delete(0, 1)
    a.select_root("users", "map")
    a.map_delete("replacement")
    if flush_user_data(a) != 0 or user_of_deleted(a, 49, 7) != "":
        raise Error("deleted user resurrected")

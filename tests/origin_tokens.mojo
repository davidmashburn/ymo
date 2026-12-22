from std.collections import List, Dict
from ymo.doc import Doc, Edit, Transaction, UndoEvent, OriginToken, transact, last_transaction
from ymo.doc import manager, add_tracked_origin, remove_tracked_origin, insert_edit, can_undo
from ymo.doc import observe_undo, undo, select_undo_manager, read_update, read_update_v2
from ymo.doc import BEFORE_TRANSACTION, AFTER_TRANSACTION_CLEANUP


def check(ok: Bool, what: String) raises:
    if not ok:
        raise Error(what)


def on_undo(event: UndoEvent, mut meta: Dict[String, String]) raises:
    if not event.manager_origin and event.has_origin:
        check(Bool(event.origin_token), "missing stack item token")
        meta["source"] = event.origin_token.value().label


def phase(name: String, txn: Transaction, mut meta: Dict[String, String]) raises:
    if name == BEFORE_TRANSACTION:
        check(txn.has_origin and Bool(txn.origin_token), "beforeTransaction identity")
        meta["started"] = txn.origin
    elif name == AFTER_TRANSACTION_CLEANUP:
        check(txn.origin_token.value().label == meta["started"], "transaction lost token")
        meta["ended"] = txn.origin


def nested(mut doc: Doc) raises:
    var peer = Doc(102, "body")
    peer.insert(0, "x")
    doc.apply_update_v2(peer.encode_update_v2(), origin_token=OriginToken("peer"))


def main() raises:
    var doc = Doc(100, "body")
    var family = OriginToken("editor")
    var alice = OriginToken("same", family=family)
    var alice_copy = alice
    var bob = OriginToken("same", family=family)
    check(alice != bob and alice_copy == alice, "copy and identity")
    manager(doc, 0)
    add_tracked_origin(doc, alice)
    add_tracked_origin(doc, alice_copy)
    _ = observe_undo(doc, on_undo)
    manager(doc, 0, name="binding")
    add_tracked_origin(doc, family)
    var ops = List[Edit]()
    ops.append(insert_edit(0, "a"))
    _ = transact(doc, ops, String("same"))
    check(not can_undo(doc), "token collided with string")
    _ = transact(doc, ops, origin_token=bob)
    check(can_undo(doc), "family tracking")
    select_undo_manager(doc, "")
    check(not can_undo(doc), "distinct instances with same label")
    _ = transact(doc, ops, origin_token=alice_copy)
    check(can_undo(doc) and doc.undo.undo_stack[0].meta["source"] == "same", "exact token")
    remove_tracked_origin(doc, alice_copy)
    _ = transact(doc, ops, origin_token=alice)
    check(len(doc.undo.undo_stack) == 1, "duplicate registration or failed removal")
    undo(doc)
    check(doc.to_string() == "aaa", "undo by identity")
    select_undo_manager(doc, "binding")
    check(len(doc.undo.undo_stack) == 3, "manager inversion entered family history")
    var other = Doc(101, "body")
    _ = other.observe_transaction(phase)
    _ = transact(other, nested, origin_token=alice)
    var txn = last_transaction(other)
    check(not txn.local and txn.origin_token.value() == alice and txn.meta["ended"] == "same", "nested remote changed origin")
    var reader = Doc(103, "body")
    read_update(reader, other.encode_update(), origin_token=bob)
    check(last_transaction(reader).origin_token.value() == bob, "v1 read token")
    var reader2 = Doc(104, "body")
    read_update_v2(reader2, other.encode_update_v2(), origin_token=family)
    check(last_transaction(reader2).origin_token.value() == family, "v2 read token")
    try:
        _ = transact(other, ops, String("bad"), origin_token=alice)
    except:
        check(other.to_string() == "x", "ambiguous origin wrote data")
        return
    raise Error("ambiguous origin accepted")

"""Observer edits are immediate, with FIFO cleanup as in Yjs 13.6.33."""
from std.collections import List, Dict
from ymo.any import _to_hex
from ymo.doc import Doc, Transaction, Event, Target, last_transaction, transact
from ymo.doc import BEFORE_TRANSACTION, BEFORE_OBSERVER_CALLS, AFTER_TRANSACTION, AFTER_TRANSACTION_CLEANUP
from ymo.doc import manager, undo


def check(ok: Bool, why: String) raises:
    if not ok:
        raise Error(why)


def outside(mut doc: Doc) raises:
    doc.insert(0, "a")


def inside(mut doc: Doc) raises:
    doc.select_root("b", "text")
    doc.insert(0, "n")


def listener(mut doc: Doc, event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    check(txn.origin == "outer" and event.target.root == "t", "wrong outer observer")
    _ = transact(doc, inside, String("inner"))
    check(doc.to_string() == "n" and last_transaction(doc).origin == "outer", "edit immediate, callback deferred")
    meta["phase"] += ",edit"


def nested(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    check(txn.origin == "inner" and event.target.root == "b", "wrong inner observer")
    meta["phase"] += ",edit"


def phases(phase: String, txn: Transaction, mut meta: Dict[String, String]) raises:
    if phase == BEFORE_TRANSACTION:
        meta["phase"] = txn.origin
    elif phase == BEFORE_OBSERVER_CALLS:
        meta["phase"] += ",start"
    elif phase == AFTER_TRANSACTION:
        meta["phase"] += ",after"
    elif phase == AFTER_TRANSACTION_CLEANUP:
        meta["phase"] += ",cleanup"


def packet(data: List[UInt8], txn: Transaction, mut meta: Dict[String, String]) raises:
    check(meta["phase"] == txn.origin + ",start,edit,after,cleanup", "phase order")
    if txn.origin == "outer":
        check(txn.after_clients[0].clock == 1, "outer clock")
        check(_to_hex(data) == "0102570004010174016104010162016e00", "outer packet")
    else:
        check(txn.before_clients[0].clock == 1 and txn.after_clients[0].clock == 2, "inner clocks")
        check(_to_hex(data) == "0101570104010162016e00", "inner packet")
    meta["packet"] = "yes"


def main() raises:
    check_queue()
    check_cascade()
    var doc = Doc(87, "t")
    doc.select_root("b", "text")
    _ = doc.observe(nested)
    doc.select_root("t", "text")
    _ = doc.observe_edit(listener)
    _ = doc.observe_transaction(phases)
    _ = doc.observe_update(packet)
    _ = transact(doc, outside, String("outer"))
    var txn = last_transaction(doc)
    check(txn.origin == "inner" and txn.meta["packet"] == "yes", "missing nested update")
    check(doc.to_string() == "n", "nested write")
    doc.select_root("t", "text")
    check(doc.to_string() == "a", "outer write")


def remove_first(mut doc: Doc) raises:
    doc.delete(0, 1)


def append_last(mut doc: Doc) raises:
    doc.insert(doc.visible_length(), "z")


def queue_and_fail(mut doc: Doc, event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if txn.origin == "outer":
        _ = transact(doc, remove_first, String("cut"))
        _ = transact(doc, append_last, String("add"))
        check(doc.to_string() == "bcdz", "immediate edits")
        raise Error("observer interrupted")
    if txn.origin == "cut":
        check(len(txn.deletes) == 1 and txn.deletes[0].clock == 0, "cut lost deletion")
    elif txn.origin == "add":
        check(len(txn.deletes) == 0 and txn.before_clients[0].clock == 4, "wrong queued state")
    meta["seen"] = txn.origin


def append_d(mut doc: Doc) raises:
    doc.insert(3, "d")


def queued_packets(data: List[UInt8], txn: Transaction, mut meta: Dict[String, String]) raises:
    var peer = Doc(89, "t")
    var base = Doc(88, "t")
    base.insert(0, "abc")
    peer.apply_update(base.encode_update())
    if txn.origin == "outer":
        peer.apply_update(data)
        check(peer.to_string() == "abcdz", "outer must exclude queued deletes")
    elif txn.origin == "cut":
        check(_to_hex(data) == "01015804845803017a0158010001", "cut packet")
    elif txn.origin == "add":
        check(_to_hex(data) == "01015804845803017a00", "add packet")
    meta["updated"] = txn.origin


def check_queue() raises:
    var doc = Doc(88, "t")
    doc.insert(0, "abc")
    var listener_id = doc.observe_edit(queue_and_fail)
    var packet_id = doc.observe_update(queued_packets)
    try:
        _ = transact(doc, append_d, String("outer"))
    except e:
        check(String(e) == "observer interrupted", String(e))
    else:
        raise Error("missing exception")
    var tx = last_transaction(doc)
    check(tx.meta["seen"] == "add" and tx.meta["updated"] == "add", "queue interrupted by callback")
    check(doc.to_string() == "bcdz" and not doc.store.defer_merge, "cleanup left open")
    doc.unobserve(listener_id)
    doc.unobserve(packet_id)
    doc.insert(0, "!")
    check(doc.to_string() == "!bcdz", "write after error")


def cascade(mut doc: Doc, event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if doc.visible_length() < 40:
        doc.insert(doc.visible_length(), "x")


def check_cascade() raises:
    var doc = Doc(90, "t")
    var token = doc.observe_edit(cascade)
    doc.insert(0, "x")
    check(doc.visible_length() == 40 and last_transaction(doc).before_clients[0].clock == 39, "FIFO cascade")
    doc.unobserve(token)
    doc.delete(0, 40)
    check(doc.visible_length() == 0, "unsubscribe")

from std.collections import Dict, List
from ymo.any import _from_hex
from ymo.doc import Doc, Transaction, Event, last_transaction, transact, manager, can_undo
from ymo.doc import BEFORE_TRANSACTION, BEFORE_OBSERVER_CALLS, AFTER_TRANSACTION, AFTER_TRANSACTION_CLEANUP


def observe_phase(phase: String, txn: Transaction, mut meta: Dict[String, String]) raises:
    if not txn.has_origin or (txn.origin != "outer" and txn.origin != "duplicate"):
        raise Error("lost outer origin")
    if phase == BEFORE_TRANSACTION:
        if len(txn.after_clients) != 0 or len(meta) != 0 or txn.local != (txn.origin == "outer"):
            raise Error("invalid opening state")
        meta["order"] = "start"
    elif phase == BEFORE_OBSERVER_CALLS:
        if txn.local or len(txn.after_clients) != 1 or meta["order"] != "start":
            raise Error("nested apply must mark the transaction remote")
        meta["order"] += ",before"
    elif phase == AFTER_TRANSACTION:
        meta["order"] += ",after"
    elif phase == AFTER_TRANSACTION_CLEANUP:
        meta["order"] += ",cleanup"
    else:
        raise Error("unknown phase")


def direct(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    meta["order"] += ",direct"


def deep(events: List[Event], txn: Transaction, mut meta: Dict[String, String]) raises:
    meta["order"] += ",deep"


def v1(data: List[UInt8], txn: Transaction, mut meta: Dict[String, String]) raises:
    meta["order"] += ",v1"


def v2(data: List[UInt8], txn: Transaction, mut meta: Dict[String, String]) raises:
    meta["order"] += ",v2"


def remote(mut doc: Doc) raises:
    doc.apply_update(_from_hex("01010400040100017800"), String("peer"))


def reject(phase: String, txn: Transaction, mut meta: Dict[String, String]) raises:
    if phase == BEFORE_TRANSACTION:
        raise Error("interrupted")


def main() raises:
    # Yjs 13.6.33 emits the outer origin with local=true at entry. Applying
    # an update inside that transaction switches it to remote before events.
    var doc = Doc(7, "")
    var token = doc.observe_transaction(observe_phase)
    var direct_id = doc.observe(direct)
    var deep_id = doc.observe_deep(deep)
    var second = doc.observe_update(v2, True)
    var first = doc.observe_update(v1)
    _ = transact(doc, remote, String("outer"))
    if last_transaction(doc).meta["order"] != "start,before,direct,deep,after,cleanup,v1,v2":
        raise Error("phase order " + last_transaction(doc).meta["order"])
    doc.apply_update(_from_hex("01010400040100017800"), String("duplicate"))
    if last_transaction(doc).meta["order"] != "start,before,after,cleanup":
        raise Error("duplicate emitted type or wire events")
    for id in [token, direct_id, deep_id, first, second]:
        doc.unobserve(id)
    var fail = doc.observe_transaction(reject)
    try:
        doc.insert(0, "no")
    except e:
        if String(e) != "interrupted":
            raise e
    else:
        raise Error("missing opening exception")
    doc.unobserve(fail)
    doc.insert(1, "y")
    if doc.to_string() != "xy" or len(last_transaction(doc).meta) != 0:
        raise Error("transaction state leaked")
    var isolated = Doc(8, "")
    manager(isolated, 0)
    _ = transact(isolated, remote)
    if last_transaction(isolated).local or can_undo(isolated):
        raise Error("peer edit entered local undo")

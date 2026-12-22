"""Yjs 13.6.33 first-touch and callAll behavior, including observer errors."""
from std.collections import Dict, List
from ymo.doc import Doc, Target, Event, Transaction, last_transaction, transact, any_int
from ymo.doc import BEFORE_TRANSACTION, BEFORE_OBSERVER_CALLS, AFTER_TRANSACTION, AFTER_TRANSACTION_CLEANUP
from ymo.doc import manager, undo, redo


def edit(mut doc: Doc) raises:
    doc.map_delete("c")
    doc.select_root("m", "map")
    doc.map_delete("b")
    doc.map_set("tmp", any_int(1))
    doc.map_delete("tmp")
    doc.map_delete("a")


def direct(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    meta["order"] += "," + event.target.root
    if event.target.root == "n":
        if len(txn.changed_parents) != 1 or txn.changed_parents[0] != Target("n"):
            raise Error("first parent")
        raise Error("inner")
    if len(txn.changed_parents) != 2 or txn.changed_parents[1] != Target("m"):
        raise Error("second parent")
    if event.keys_changed != [String("b"), String("tmp"), String("a")] or event.child_list_changed:
        raise Error("wrong first touch order")
    if event.payload != '{"b":{"action":"delete","oldValue":2},"a":{"action":"delete","oldValue":1}}':
        raise Error("map changes " + event.payload)


def again(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    meta["order"] += ",again " + event.target.root


def deep(events: List[Event], txn: Transaction, mut meta: Dict[String, String]) raises:
    meta["order"] += ",deep " + events[0].target.root


def phase(name: String, txn: Transaction, mut meta: Dict[String, String]) raises:
    if name == BEFORE_OBSERVER_CALLS:
        if len(txn.changed_parents) or len(txn.changed) != 2:
            raise Error("premature parent event")
        meta["order"] = "before"
    elif name == AFTER_TRANSACTION:
        meta["order"] += ",after"
    elif name == AFTER_TRANSACTION_CLEANUP:
        meta["order"] += ",cleanup"


def updated(data: List[UInt8], txn: Transaction, mut meta: Dict[String, String]) raises:
    meta["order"] += ",update"


def history(name: String, txn: Transaction, mut meta: Dict[String, String]) raises:
    if not txn.manager_origin:
        raise Error("missing history origin " + name)
    if name == BEFORE_TRANSACTION:
        meta["origin"] = "manager"


def main() raises:
    var doc = Doc(7, "m", "map")
    doc.map_set("a", any_int(1))
    doc.map_set("b", any_int(2))
    doc.select_root("n", "map")
    doc.map_set("c", any_int(3))
    for target in [Target("m"), Target("n")]:
        _ = doc.observe_target(target, direct)
        _ = doc.observe_target(target, again)
        _ = doc.observe_deep(deep, target)
    _ = doc.observe_transaction(phase)
    _ = doc.observe_update(updated)
    try:
        _ = transact(doc, edit)
    except e:
        if String(e) != "inner":
            raise e
    else:
        raise Error("observer exception swallowed")
    var result = last_transaction(doc)
    if result.meta["order"] != "before,n,again n,m,again m,deep n,deep m,after,cleanup,update":
        raise Error("observer sequence " + result.meta["order"])
    if len(result.keys_changed(Target("m"))) != 3 or doc.map_size() != 0:
        raise Error("transaction data lost on error")
    var source = Doc(8, "t")
    manager(source, 0)
    source.insert(0, "hi")
    _ = source.observe_transaction(history)
    undo(source)
    redo(source)
    if last_transaction(source).meta["origin"] != "manager" or source.to_string() != "hi":
        raise Error("history phase")

"""Nested observer paths and item sets checked against Yjs 13.6.33."""
from std.collections import Dict, List
from ymo.doc import Doc, Event, Transaction, Target, any_int, any_bool, transact, last_transaction
from ymo.id import ID


def check_title(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if event.current_target.clock != 1 or event.path != "[]" or len(event.added) + len(event.deleted) != 0:
        raise Error("direct text scope")
    if not txn.deletes_id(ID(17, 2)) or txn.deletes_id(ID(17, 3)):
        raise Error("deleted span")
    if not txn.adds(ID(17, 4)) or txn.adds(ID(17, 3)):
        raise Error("inserted span")
    meta["title"] = event.payload


def check_map(events: List[Event], txn: Transaction, mut meta: Dict[String, String]) raises:
    if "title" not in meta or "map" in meta or len(events) != 2:
        raise Error("map batch")
    if events[0].path != "[]" or events[1].path != '["title"]':
        raise Error("relative path")
    if events[1].current_target.clock != 0 or events[1].current_target.client != 17:
        raise Error("map currentTarget")
    meta["map"] = events[0].payload


def check_root(events: List[Event], txn: Transaction, mut meta: Dict[String, String]) raises:
    if "title" not in meta or "root" in meta or len(events) != 3:
        raise Error("root batch")
    if events[0].path != "[]" or events[1].path != "[2]" or events[2].path != '[2,"title"]':
        raise Error("root path")
    if len(events[0].added) != 1 or events[0].added[0].length != 2 or len(events[0].deleted) != 0:
        raise Error("added items")
    for i in range(3):
        if not events[i].current_target.is_root() or events[i].depth != i:
            raise Error("depth")
    meta["root"] = events[0].payload


def removed(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if len(event.deleted) != 1 or len(event.added) != 0 or event.deleted[0].kind != 8:
        raise Error("deleted type before GC")
    meta["removed"] = String(event.deleted[0].length)


def change(mut doc: Doc) raises:
    doc.nested_delete(17, 1, 0, 1)
    doc.nested_insert(17, 1, 0, "H")
    doc.nested_map_set(17, 0, "edit", any_bool(True))
    doc.insert_any(0, [any_int(12), any_int(13)])


def main() raises:
    var doc = Doc(17, "root", "array")
    var m = doc.insert_type(0, "map")
    var t = doc.nested_map_set_type(17, m, "title", "text")
    doc.nested_insert(17, t, 0, "hi")
    var peer = Doc(18, "root", "array")
    peer.apply_update(doc.encode_update())
    _ = doc.observe_target(Target("root", 17, t), check_title)
    var outer = doc.observe_deep(check_root)
    var inner = doc.observe_deep(check_map, Target("root", 17, m))
    _ = peer.observe_target(Target("root", 17, t), check_title)
    _ = peer.observe_deep(check_map, Target("root", 17, m))
    _ = peer.observe_deep(check_root)
    var update = transact(doc, change)
    peer.apply_update(update)
    var expected = last_transaction(doc)
    var actual = last_transaction(peer)
    if expected.meta["title"] != '[{"delete":1},{"insert":"H"}]' or actual.meta["title"] != expected.meta["title"]:
        raise Error("text changes " + expected.meta["title"] + "/" + actual.meta["title"])
    if expected.meta["map"] != '{"edit":{"action":"add"}}' or actual.meta["map"] != expected.meta["map"]:
        raise Error("map changes")
    if expected.meta["root"] != '[{"insert":[12,13]}]' or actual.meta["root"] != expected.meta["root"]:
        raise Error("root changes")
    doc.unobserve(outer)
    doc.unobserve(inner)
    _ = doc.observe(removed)
    doc.delete(0, 2)
    if last_transaction(doc).meta["removed"] != "2":
        raise Error("removed")

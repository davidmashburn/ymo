from std.collections import Dict, List
from ymo.doc import Doc, Edit, Event, Transaction, Target, UndoEvent
from ymo.doc import UNDO_STACK_CLEARED
from ymo.doc import UNDO_STACK_ITEM_ADDED, UNDO_STACK_ITEM_UPDATED, UNDO_STACK_ITEM_POPPED
from ymo.doc import can_undo, can_redo, clear_undo, destroy_undo, manager, observe_undo, unobserve_undo
from ymo.doc import insert_edit, transact, remove_tracked_origin, add_tracked_origin, undo, redo


def check(condition: Bool, message: String) raises:
    if not condition:
        raise Error(message)


def type_notice(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    print("undo-event type")


def undo_notice(event: UndoEvent, mut meta: Dict[String, String]) raises:
    var selection = meta.get("selection", "-")
    var origin = String("null")
    if event.manager_origin:
        origin = "manager"
    elif event.has_origin:
        origin = event.origin
    var targets = String()
    for index in range(len(event.changed)):
        if index > 0:
            targets += ","
        var target = event.changed[index]
        targets += target.root
        if not target.is_root():
            targets += ":" + String(target.client) + ":" + String(target.clock)
    print("undo-event " + event.kind + ":" + event.stack + ":" + origin + ":" + selection + ":" + targets + ":" + String(Int(event.undo_stack_cleared)) + String(Int(event.redo_stack_cleared)))
    if event.kind == UNDO_STACK_ITEM_ADDED:
        check(len(meta) == 0, "inverse/new stack metadata starts empty")
        meta["selection"] = event.stack + "-selection"
    elif event.kind == UNDO_STACK_ITEM_UPDATED:
        check(selection == "undo-selection", "merge preserves metadata")
        meta["merged"] = "true"
    elif event.kind == UNDO_STACK_ITEM_POPPED:
        check(selection == event.stack + "-selection", "popped item preserves metadata")
        check(event.manager_origin and not event.has_origin, "undo origin identifies manager")
    elif event.kind == UNDO_STACK_CLEARED:
        check(len(meta) == 0 and len(event.changed) == 0, "clear has no stack metadata or changed types")
    else:
        raise Error("unknown undo event")


def second_notice(event: UndoEvent, mut meta: Dict[String, String]) raises:
    if event.kind == UNDO_STACK_ITEM_ADDED or event.kind == UNDO_STACK_ITEM_UPDATED or event.kind == UNDO_STACK_ITEM_POPPED:
        check("selection" in meta, "observers share metadata")


def reject_notice(event: UndoEvent, mut meta: Dict[String, String]) raises:
    raise Error("unobserved undo callback")


def insert_origin(mut doc: Doc, value: String) raises:
    var edits = List[Edit]()
    edits.append(insert_edit(doc.visible_length(), value))
    _ = transact(doc, edits, String("keyboard"))


def check_events() raises:
    var doc = Doc(300)
    manager(doc)
    add_tracked_origin(doc, String("keyboard"))
    doc.undo.use_manual_clock = True
    doc.undo.manual_time_ms = 100
    _ = doc.observe(type_notice)
    _ = observe_undo(doc, undo_notice)
    _ = observe_undo(doc, second_notice)
    var removed = observe_undo(doc, reject_notice)
    unobserve_undo(doc, removed)
    check(not can_undo(doc) and not can_redo(doc), "empty availability")
    insert_origin(doc, "a")
    doc.undo.manual_time_ms = 200
    insert_origin(doc, "b")
    check(len(doc.undo.undo_stack) == 1, "capture merge")
    check(doc.undo.undo_stack[0].meta["merged"] == "true", "updated metadata persists")
    undo(doc)
    check(doc.to_string() == "" and can_redo(doc) and not can_undo(doc), "undo availability")
    check(doc.undo.redo_stack[0].meta["selection"] == "redo-selection", "inverse metadata persists")
    redo(doc)
    check(doc.to_string() == "ab", "redo data")
    undo(doc)
    insert_origin(doc, "c")
    check(doc.to_string() == "c" and not can_redo(doc), "new edit clears redo")
    clear_undo(doc, True, False)
    clear_undo(doc)
    destroy_undo(doc)
    check(not doc.undo.attached and len(doc.undo.observers) == 0, "destroy detaches")
    doc.insert(1, "d")
    check(not can_undo(doc), "detached manager excludes edits")


def check_release() raises:
    var doc = Doc(301)
    doc.insert(0, "abcd")
    manager(doc, 0)
    doc.delete(0, 1)
    doc.delete(0, 1)
    var a = doc.store._get(doc.store._must_contain(301, 0))
    check(a.kind == 4 and a.text == "ab" and a.keep, "tracked deletion retains payload")
    undo(doc)
    check(doc.to_string() == "bcd", "restore last deletion")
    clear_undo(doc, True, False)
    a = doc.store._get(doc.store._must_contain(301, 0))
    var b = doc.store._get(doc.store._must_contain(301, 1))
    check(a.kind == 1 and a.text == "" and not a.keep, "cleared undo payload collected")
    check(b.kind == 4 and b.keep, "remaining redo retains original")
    redo(doc)
    check(doc.to_string() == "cd", "remaining redo remains usable")
    clear_undo(doc)
    for blocks in doc.store.blocks:
        for block in blocks:
            check(not block.keep, "clear releases all owned keep flags")
            if block.deleted:
                check(block.kind == 1 and block.text == "", "clear collects all tombstone payload")

    var other = Doc(310)
    other.insert(0, "ab")
    manager(other, 0)
    other.delete(0, 1)
    other.delete(0, 1)
    undo(other)
    clear_undo(other, False, True)
    check(can_undo(other) and not can_redo(other), "clear redo preserves undo")
    undo(other)
    check(other.to_string() == "ab", "remaining undo remains usable")
    clear_undo(other)
    for blocks in other.store.blocks:
        for item in blocks:
            check(not item.keep, "selective redo clear releases generated items")


def check_untracked_gc() raises:
    var doc = Doc(302)
    doc.insert(0, "ab")
    manager(doc)
    remove_tracked_origin(doc, None)
    doc.delete(0, 1)
    var block = doc.store._get(doc.store._must_contain(302, 0))
    check(block.kind == 1 and not block.keep and block.text == "", "untracked local deletion is collectible")
    var source = Doc(303)
    source.insert(0, "x")
    var peer = Doc(304)
    peer.apply_update(source.encode_update())
    manager(peer)
    source.delete(0, 1)
    peer.apply_update(source.encode_update())
    block = peer.store._get(peer.store._must_contain(303, 0))
    check(block.kind == 1 and not block.keep and not can_undo(peer), "untracked remote deletion is collectible")


def check_nested_retention() raises:
    var doc = Doc(305, "root", "map")
    var parent = doc.map_set_type("items", "array")
    var child = doc.nested_insert_type(305, parent, 0, "text")
    doc.nested_insert(305, child, 0, "payload")
    manager(doc, 0, Target("root", 305, child))
    doc.nested_delete(305, child, 0, 7)
    var block = doc.store._get(doc.store._must_contain(305, child + 1))
    check(block.kind == 4 and block.keep and block.text == "payload", "nested deleted payload retained")
    check(doc.store._get(doc.store._must_start(305, child)).keep, "immediate ancestor retained")
    check(doc.store._get(doc.store._must_start(305, parent)).keep, "all ancestors retained")
    doc.map_delete("items")
    check(doc.store._get(doc.store._must_start(305, child)).kind == 7, "untracked parent deletion preserves child type")
    check(doc.store._get(doc.store._must_start(305, parent)).kind == 7, "untracked parent deletion preserves ancestor")
    clear_undo(doc)
    check(doc.store._get(doc.store._must_contain(305, parent)).kind == 1, "released ancestor collected")
    for blocks in doc.store.blocks:
        for item in blocks:
            check(not item.keep, "descendant keeps released")
            check(item.kind == 0 or item.kind == 1, "descendant payload collected")


def check_gc_disabled_and_baseline() raises:
    var doc = Doc(306, gc=False)
    doc.insert(0, "ab")
    manager(doc)
    doc.delete(0, 2)
    clear_undo(doc)
    var block = doc.store._get(doc.store._must_contain(306, 0))
    check(block.kind == 4 and block.text == "ab" and not block.keep, "clear honors gc false")
    var kept = Doc(307)
    kept.insert(0, "keep")
    var loc = kept.store._must_start(307, 0)
    var baseline = kept.store._get(loc)
    baseline.keep = True
    kept.store._set(loc, baseline)
    manager(kept)
    kept.delete(0, 4)
    destroy_undo(kept)
    baseline = kept.store._get(kept.store._must_start(307, 0))
    check(baseline.keep and baseline.kind == 4 and baseline.text == "keep", "preexisting keeps preserved")

    var tree = Doc(311, "root", "array")
    var parent = tree.insert_type(0, "text")
    tree.nested_insert(311, parent, 0, "kept child")
    loc = tree.store._must_start(311, parent)
    baseline = tree.store._get(loc)
    baseline.keep = True
    tree.store._set(loc, baseline)
    manager(tree)
    tree.delete(0, 1)
    destroy_undo(tree)
    var content = tree.store._get(tree.store._must_contain(311, parent + 1))
    check(content.kind == 4 and content.keep and content.text == "kept child", "preexisting ancestor preserves descendant keeps")


def check_destroy() raises:
    var doc = Doc(308)
    doc.insert(0, "release")
    manager(doc)
    doc.delete(0, 7)
    doc.destroy()
    check(doc.is_destroyed and not doc.undo.attached and not can_undo(doc), "document destruction clears manager")
    var block = doc.store._get(doc.store._must_contain(308, 0))
    check(block.kind == 1 and not block.keep and block.text == "", "destroy releases retained payload")
    doc.destroy()
    destroy_undo(doc)


def check_nested_changes() raises:
    var doc = Doc(309, "root", "array")
    var child = doc.insert_type(0, "text")
    manager(doc)
    _ = observe_undo(doc, undo_notice)
    doc.nested_insert(309, child, 0, "x")
    clear_undo(doc)
    destroy_undo(doc)


def throwing_notice(event: UndoEvent, mut meta: Dict[String, String]) raises:
    if event.kind == UNDO_STACK_ITEM_ADDED:
        meta["saved"] = "before error"
        raise Error("expected observer error")


def check_throwing_observers() raises:
    var doc = Doc(312)
    manager(doc)
    var token = observe_undo(doc, throwing_notice)
    var threw = False
    try:
        doc.insert(0, "a")
    except:
        threw = True
    check(threw and doc.to_string() == "a", "observer error preserves edit")
    check(doc.undo.undo_stack[0].meta["saved"] == "before error", "observer error preserves metadata")
    threw = False
    try:
        undo(doc)
    except:
        threw = True
    check(threw and doc.to_string() == "", "undo observer error preserves inversion")
    check(doc.undo.redo_stack[0].meta["saved"] == "before error", "inverse observer metadata preserved")
    check(len(doc.undo.notifications) == 0 and not doc.undo.performing, "failed callback releases pending notifications")
    unobserve_undo(doc, token)
    redo(doc)
    check(doc.to_string() == "a", "manager remains usable after observer error")


def main() raises:
    check_events()
    check_release()
    check_untracked_gc()
    check_nested_retention()
    check_gc_disabled_and_baseline()
    check_destroy()
    check_nested_changes()
    check_throwing_observers()
    print("undo events and retention passed")

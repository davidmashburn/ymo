"""Independent author histories and shared GC claims, against Yjs 13.6.33."""
from std.collections import Dict, List
from ymo.doc import Doc, Edit, Target, UndoEvent, manager, select_undo_manager
from ymo.doc import can_undo, can_redo, clear_undo, destroy_undo, observe_undo
from ymo.doc import undo, redo, last_transaction, transact, insert_edit
from ymo.doc import remove_tracked_origin, add_tracked_origin, UNDO_STACK_ITEM_ADDED


def check(ok: Bool, why: String) raises:
    if not ok:
        raise Error(why)


def author_notice(event: UndoEvent, mut meta: Dict[String, String]) raises:
    check(event.manager_name == "A", "notification identifies its history")
    if event.kind == UNDO_STACK_ITEM_ADDED:
        meta["author"] = event.manager_name


def fail_added(event: UndoEvent, mut meta: Dict[String, String]) raises:
    if event.kind == UNDO_STACK_ITEM_ADDED:
        raise Error("history callback failed")


def authors() raises:
    var doc = Doc(71, "t")
    manager(doc, 0)
    for name in [String("A"), String("B")]:
        manager(doc, 0, name=name)
        remove_tracked_origin(doc, None)
        add_tracked_origin(doc, name)
        if name == "A":
            _ = observe_undo(doc, author_notice)
    for name in [String("A"), String("B")]:
        var edits = List[Edit]()
        edits.append(insert_edit(doc.visible_length(), name))
        _ = transact(doc, edits, name)
    check(doc.undo.name == "B" and len(doc.undo.undo_stack) == 1, "restore selection")
    select_undo_manager(doc, "A")
    check(doc.undo.undo_stack[0].meta["author"] == "A", "metadata is history-local")
    undo(doc)
    check(doc.to_string() == "B" and not can_undo(doc) and can_redo(doc), "undo A")
    check(last_transaction(doc).manager_name == "A", "inverse transaction identity")
    select_undo_manager(doc, "B")
    check(len(doc.undo.undo_stack) == 1 and not can_redo(doc), "B independent")
    undo(doc)
    check(doc.to_string() == "" and can_redo(doc), "undo B")
    select_undo_manager(doc, "A")
    redo(doc)
    check(doc.to_string() == "A", "redo A")
    select_undo_manager(doc, "B")
    redo(doc)
    check(doc.to_string() == "AB", "redo B")
    select_undo_manager(doc, "")
    check(not can_undo(doc), "originless history must skip other managers' inverses")
    doc.destroy()
    try:
        select_undo_manager(doc, "A")
    except:
        return
    raise Error("destroy left history attached")


def retention() raises:
    var doc = Doc(72, "t")
    doc.insert(0, "abc")
    manager(doc, 0, name="first")
    manager(doc, 0, name="second")
    doc.delete(1, 1)
    clear_undo(doc)
    destroy_undo(doc)
    doc.try_gc()
    check(doc.store._get(doc.store._must_start(72, 1)).keep, "other history owns deletion")
    select_undo_manager(doc, "first")
    undo(doc)
    check(doc.to_string() == "abc", "overlap survived clear, destroy and GC")
    var late = Doc(73, "t")
    late.insert(0, "abc")
    manager(late, 0)
    late.delete(1, 1)
    manager(late, 0, name="later")
    select_undo_manager(late, "")
    destroy_undo(late)
    late.try_gc()
    check(not late.store._get(late.store._must_start(73, 1)).keep, "late history did not inherit a stale claim")
    select_undo_manager(late, "later")
    check(not can_undo(late), "late attachment does not copy history")


def scopes() raises:
    var doc = Doc(74, "t")
    manager(doc, 0)
    manager(doc, 0, name="all", all_roots=True, track_remote=True)
    doc.select_root("later", "text")
    doc.insert(0, "x")
    undo(doc)
    check(doc.to_string() == "", "document scope follows newly created roots")
    doc.select_root("t", "text")
    var peer = Doc(75, "t")
    peer.insert(0, "R")
    doc.apply_update(peer.encode_update())
    check(can_undo(doc), "opted into remote null origin")
    select_undo_manager(doc, "")
    check(not can_undo(doc), "default local-only and original root")
    select_undo_manager(doc, "all")
    undo(doc)
    check(doc.to_string() == "", "remote undo")
    try:
        manager(doc, 0, Target("missing"), name="new")
    except:
        check(doc.undo.name == "all", "invalid scope changed selection")
    else:
        raise Error("unknown scope")


def failed_observer() raises:
    var doc = Doc(76, "t")
    manager(doc, 0)
    _ = observe_undo(doc, fail_added)
    manager(doc, 0, name="other")
    try:
        doc.insert(0, "x")
    except e:
        check(String(e) == "history callback failed", "unexpected callback error")
    else:
        raise Error("undo observer error swallowed")
    check(doc.undo.name == "other" and can_undo(doc), "error skipped later history")
    undo(doc)
    check(doc.to_string() == "", "later history survives callback failure")


def main() raises:
    authors()
    retention()
    scopes()
    failed_observer()

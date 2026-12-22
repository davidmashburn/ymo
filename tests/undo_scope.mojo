from std.collections import List, Optional
from ymo.any import any_int, any_to_json
from tests.nested_delete import to_hex
from ymo.doc import Doc, Edit, Target, add_to_scope, add_tracked_origin, delete_edit, insert_edit
from ymo.doc import manager, redo, remove_tracked_origin, transact, undo


def expect_text(doc: Doc, expected: String, label: String) raises:
    if doc.to_string() != expected:
        raise Error(label + ": " + doc.to_string())


def insert_origin(mut doc: Doc, text: String, origin: Optional[String]) raises:
    var edits = List[Edit]()
    edits.append(insert_edit(doc.visible_length(), text))
    _ = transact(doc, edits, origin)


def check_default_scope() raises:
    var doc = Doc(1, "a")
    manager(doc, 0)
    doc.insert(0, "A")
    doc.select_root("b", "text")
    doc.insert(0, "B")
    if len(doc.undo.undo_stack) != 1:
        raise Error("default scope follows selected root at attachment")
    undo(doc)
    expect_text(doc, "B", "undo leaves selected untracked root")
    doc.select_root("a", "text")
    expect_text(doc, "", "undo original root")
    doc.select_root("b", "text")
    redo(doc)
    expect_text(doc, "B", "redo leaves selected untracked root")
    doc.select_root("a", "text")
    expect_text(doc, "A", "redo original root")


def mixed_roots(mut doc: Doc) raises:
    doc.select_root("a", "text")
    doc.insert(0, "AA")
    doc.select_root("b", "text")
    doc.insert(0, "BB")
    doc.select_root("c", "text")
    doc.insert(0, "CC")


def check_multiple_scopes() raises:
    var doc = Doc(2, "a")
    doc.select_root("b", "text")
    doc.select_root("c", "text")
    manager(doc, 0, Target("a"))
    add_to_scope(doc, Target("b"))
    add_to_scope(doc, Target("b"))
    if len(doc.undo.scopes) != 2:
        raise Error("scope duplicates")
    _ = transact(doc, mixed_roots)
    if len(doc.undo.undo_stack) != 1:
        raise Error("one outer transaction across roots")
    undo(doc)
    expect_text(doc, "CC", "untracked third root")
    doc.select_root("a", "text")
    expect_text(doc, "", "undo first scope")
    doc.select_root("b", "text")
    expect_text(doc, "", "undo second scope")
    redo(doc)
    expect_text(doc, "BB", "redo second scope")
    doc.select_root("a", "text")
    expect_text(doc, "AA", "redo first scope")


def roots_a_b(mut doc: Doc) raises:
    doc.select_root("a", "text")
    doc.insert(0, "A")
    doc.select_root("b", "text")
    doc.insert(0, "B")


def check_expanding_scope_history() raises:
    var doc = Doc(5, "a")
    doc.select_root("b", "text")
    manager(doc, 0, Target("a"))
    _ = transact(doc, roots_a_b)
    add_to_scope(doc, Target("b"))
    undo(doc)
    expect_text(doc, "", "new scope applies to history")
    doc.select_root("a", "text")
    expect_text(doc, "", "original scope in expanded history")
    redo(doc)
    expect_text(doc, "A", "redo expanded history first root")
    doc.select_root("b", "text")
    expect_text(doc, "B", "redo expanded history added root")


def check_nested_scope() raises:
    var doc = Doc(3, "root", "array")
    var map_clock = doc.insert_type(0, "map")
    var text = doc.nested_map_set_type(3, map_clock, "body", "text")
    var sibling = doc.nested_map_set_type(3, map_clock, "other", "text")
    manager(doc, 0, Target("root", 3, text))
    _ = doc.nested_insert(3, text, 0, "A")
    _ = doc.nested_insert(3, sibling, 0, "B")
    doc.nested_map_set(3, map_clock, "outside", any_int(1))
    if len(doc.undo.undo_stack) != 1:
        raise Error("nested scope excludes sibling and parent")
    undo(doc)
    if doc.to_json() != "[{\"body\":\"\",\"other\":\"B\",\"outside\":1}]":
        raise Error("nested undo: " + doc.to_json())
    redo(doc)
    if doc.to_json() != "[{\"body\":\"A\",\"other\":\"B\",\"outside\":1}]":
        raise Error("nested redo: " + doc.to_json())
    add_to_scope(doc, Target("root", 3, map_clock))
    doc.nested_map_set(3, map_clock, "outside", any_int(2))
    undo(doc)
    if any_to_json(doc.nested_map_get(3, map_clock, "outside")) != "1":
        raise Error("expanded parent scope")
    var before = len(doc.undo.undo_stack)
    doc.delete(0, 1)
    if len(doc.undo.undo_stack) != before:
        raise Error("deleting a containing parent is outside nested scope")


def check_origins() raises:
    var doc = Doc(4)
    manager(doc, 0)
    insert_origin(doc, "i", String("ignored"))
    if len(doc.undo.undo_stack) != 0:
        raise Error("explicit origins excluded by default")
    doc.insert(1, "a")
    add_tracked_origin(doc, String("typing"))
    add_tracked_origin(doc, String("typing"))
    insert_origin(doc, "b", String("typing"))
    insert_origin(doc, "c", String("ignored"))
    undo(doc)
    expect_text(doc, "iac", "undo tracked string origin")
    undo(doc)
    expect_text(doc, "ic", "undo default local origin")
    redo(doc)
    expect_text(doc, "iac", "redo manager origin always works")
    remove_tracked_origin(doc, String("typing"))
    var before = len(doc.undo.undo_stack)
    insert_origin(doc, "x", String("typing"))
    if len(doc.undo.undo_stack) != before:
        raise Error("removed tracked origin")
    remove_tracked_origin(doc, None)
    doc.insert(doc.visible_length(), "y")
    if len(doc.undo.undo_stack) != before:
        raise Error("removed no-origin tracking")
    add_tracked_origin(doc, None)
    doc.insert(doc.visible_length(), "z")
    undo(doc)
    expect_text(doc, "iacxy", "restored no-origin tracking")
    add_tracked_origin(doc, String())
    insert_origin(doc, "e", String())
    undo(doc)
    expect_text(doc, "iacxy", "empty string is explicit origin")


def check_inert_history() raises:
    var doc = Doc(6)
    manager(doc, 0)
    doc.insert(0, "a")
    doc.insert(1, "b")
    var edits = List[Edit]()
    edits.append(delete_edit(1, 1))
    _ = transact(doc, edits, String("untracked"))
    undo(doc)
    expect_text(doc, "", "skip history invalidated by untracked edit")
    if len(doc.undo.undo_stack) != 0 or len(doc.undo.redo_stack) != 1:
        raise Error("inert stack item must not block prior history")
    redo(doc)
    expect_text(doc, "a", "redo excludes inert item")


def check_remote_origins() raises:
    var author = Doc(10)
    var peer = Doc(20)
    manager(peer, 0)
    author.insert(0, "A")
    peer.apply_update(author.encode_update())
    if len(peer.undo.undo_stack) != 0:
        raise Error("remote without origin excluded by default")
    peer.insert(1, "L")
    undo(peer)
    expect_text(peer, "A", "author scoped undo retains remote text")
    author.insert(1, "B")
    peer.apply_update(author.encode_update(), String("network"))
    if len(peer.undo.undo_stack) != 0:
        raise Error("untracked remote origin")
    add_tracked_origin(peer, String("network"))
    author.insert(2, "C")
    peer.apply_update(author.encode_update(), String("network"))
    if len(peer.undo.undo_stack) != 1:
        raise Error("tracked remote insertion")
    undo(peer)
    expect_text(peer, "AB", "undo explicitly tracked remote insertion")
    redo(peer)
    expect_text(peer, "ABC", "redo explicitly tracked remote insertion")
    author.delete(0, 1)
    peer.apply_update_v2(author.encode_update_v2(), String("network"))
    expect_text(peer, "BC", "tracked remote deletion")
    undo(peer)
    expect_text(peer, "ABC", "undo explicitly tracked remote deletion")
    redo(peer)
    expect_text(peer, "BC", "redo explicitly tracked remote deletion")
    var relay = Doc(30)
    relay.apply_update_v2(peer.encode_update_v2())
    expect_text(relay, "BC", "tracked remote undo relay")


def check_yjs_remote_fixtures() raises:
    # Exact fixtures from native Yjs 13.6.33 with an explicitly tracked string origin.
    var author = Doc(50, gc=False)
    var peer = Doc(60, gc=False)
    manager(peer, 0)
    add_tracked_origin(peer, String("network"))
    author.insert(0, "A")
    peer.apply_update(author.encode_update())
    expect_text(peer, "A", "initial")
    if to_hex(peer.encode_update()) != "0101320004010474657874014100":
        raise Error("initial Yjs wire: " + to_hex(peer.encode_update()))
    author.insert(1, "B")
    peer.apply_update(author.encode_update(), String("network"))
    expect_text(peer, "AB", "remote-insert")
    if to_hex(peer.encode_update()) != "010132000401047465787402414200":
        raise Error("remote-insert Yjs wire: " + to_hex(peer.encode_update()))
    undo(peer)
    expect_text(peer, "A", "undo-insert")
    if to_hex(peer.encode_update()) != "0102320004010474657874014184320001420132010101":
        raise Error("undo-insert Yjs wire: " + to_hex(peer.encode_update()))
    redo(peer)
    expect_text(peer, "AB", "redo-insert")
    if to_hex(peer.encode_update()) != "02013c00c432003201014202320004010474657874014184320001420132010101":
        raise Error("redo-insert Yjs wire: " + to_hex(peer.encode_update()))
    author.delete(0, 1)
    peer.apply_update_v2(author.encode_update_v2(), String("network"))
    expect_text(peer, "B", "remote-delete")
    if to_hex(peer.encode_update()) != "02013c00c432003201014202320004010474657874014184320001420132010002":
        raise Error("remote-delete Yjs wire: " + to_hex(peer.encode_update()))
    undo(peer)
    expect_text(peer, "AB", "undo-delete")
    if to_hex(peer.encode_update()) != "02023c00c4320032010142443200014102320004010474657874014184320001420132010002":
        raise Error("undo-delete Yjs wire: " + to_hex(peer.encode_update()))
    redo(peer)
    expect_text(peer, "B", "redo-delete")
    if to_hex(peer.encode_update()) != "02023c00c432003201014244320001410232000401047465787401418432000142023c01010132010002":
        raise Error("redo-delete Yjs wire: " + to_hex(peer.encode_update()))


def check_invalid_scope() raises:
    var doc = Doc(40)
    var rejected = False
    try:
        manager(doc, scope=Target("missing"))
    except:
        rejected = True
    if not rejected or doc.undo.attached:
        raise Error("unknown scope must not attach manager")
    rejected = False
    try:
        manager(doc, scope=Target("text", 40, 0))
    except:
        rejected = True
    if not rejected:
        raise Error("missing nested scope")


def main() raises:
    check_default_scope()
    check_multiple_scopes()
    check_expanding_scope_history()
    check_nested_scope()
    check_origins()
    check_inert_history()
    check_remote_origins()
    check_yjs_remote_fixtures()
    check_invalid_scope()
    print("undo scope and origin tests passed")

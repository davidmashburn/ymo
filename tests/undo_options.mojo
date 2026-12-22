from ymo.any import any_int, any_string, _to_hex
from ymo.doc import Doc, Transaction, Block, manager, undo, redo, can_undo, can_redo
from ymo.doc import insert_doc, map_set_doc, last_transaction


def without_inverse(txn: Transaction) -> Bool:
    return not txn.manager_origin


def delete_only(txn: Transaction) -> Bool:
    return txn.manager_origin or len(txn.deletes) > 0


def keep_label(block: Block) -> Bool:
    return block.text != "label"


def check_filters() raises:
    var doc = Doc(45)
    manager(doc, 0, capture_transaction=delete_only)
    doc.insert(0, "abc")
    if can_undo(doc):
        raise Error("capture rejected")
    doc.delete(1, 1)
    undo(doc)
    if doc.to_string() != "abc" or not can_redo(doc) or not last_transaction(doc).manager_origin:
        raise Error("captured deletion")
    redo(doc)
    if doc.to_string() != "ac":
        raise Error("captured inverse")
    var forward = Doc(46)
    manager(forward, 0, capture_transaction=without_inverse)
    forward.insert(0, "x")
    undo(forward)
    if forward.to_string() != "" or can_redo(forward) or can_undo(forward):
        raise Error("skipped inverse")
    var labels = Doc(47)
    manager(labels, 0, delete_filter=keep_label)
    labels.insert(0, "first")
    labels.insert(5, "label")
    # The two insertions have merged. The filter sees each stack item's
    # original slice, then pop skips the protected entry to reach "first".
    undo(labels)
    if labels.to_string() != "label" or not can_redo(labels) or can_undo(labels):
        raise Error("protected slice " + labels.to_string())
    redo(labels)
    if labels.to_string() != "firstlabel":
        raise Error("unprotected redo")


def check_peer(overwrite: Bool) raises:
    var doc = Doc(1, "m", "map")
    var peer = Doc(2, "m", "map")
    doc.map_set("k", any_int(1))
    manager(doc, 0, ignore_remote_map_changes=overwrite)
    doc.map_set("k", any_int(2))
    peer.apply_update(doc.encode_update(), "peer")
    peer.map_set("k", any_int(3))
    doc.apply_update_v2(peer.encode_update_v2(), "peer")
    undo(doc)
    if doc.map_get("k").number != (1 if overwrite else 3) or can_redo(doc) != overwrite:
        raise Error("peer overwrite")
    peer.apply_update(doc.encode_update(), "peer")
    if peer.map_get("k").number != doc.map_get("k").number:
        raise Error("peer undo divergence")
    redo(doc)
    if doc.map_get("k").number != 3:
        raise Error("restore peer value")


def check_child(array: Bool, auto: Bool, expected: String) raises:
    var doc = Doc(1, "r", "array" if array else "map")
    manager(doc, 0)
    var child = Doc(3, gc=False, guid=String("child"), auto_load=auto, meta=any_string("flag"))
    if array:
        insert_doc(doc, 0, child)
    else:
        map_set_doc(doc, "k", child)
    undo(doc)
    if len(doc.get_subdocs()) != 0:
        raise Error("subdocument undo")
    redo(doc)
    var children = doc.get_subdocs()
    if len(children) != 1 or children[0].guid != "child" or children[0].should_load != auto:
        raise Error("subdocument redo")
    if _to_hex(doc.encode_update()) != expected:
        raise Error("restored reference " + _to_hex(doc.encode_update()))
    if array:
        doc.delete(0, 1)
    else:
        doc.map_delete("k")
    undo(doc)
    if len(doc.get_subdocs()) != 1 or doc.get_subdocs()[0].meta.text != "flag":
        raise Error("undo child deletion")


def main() raises:
    check_filters()
    check_peer(False)
    check_peer(True)
    # Yjs 13.6.33 V1 state after adding, undoing and redoing a child.
    check_child(False, True, "0102010029010172016b056368696c64760302676379086175746f4c6f616478046d6574617704666c6167a90100056368696c64760302676379086175746f4c6f616478046d6574617704666c61670101010001")
    check_child(False, False, "0102010029010172016b056368696c64760202676379046d6574617704666c6167a90100056368696c64760202676379046d6574617704666c61670101010001")
    check_child(True, True, "0102010009010172056368696c64760302676379086175746f4c6f616478046d6574617704666c6167490100056368696c64760302676379086175746f4c6f616478046d6574617704666c61670101010001")
    check_child(True, False, "0102010009010172056368696c64760202676379046d6574617704666c6167490100056368696c64760202676379046d6574617704666c61670101010001")

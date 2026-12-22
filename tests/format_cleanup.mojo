"""Yjs 13.6.33 cleanup fixtures; the live delivery matrix is in interop/."""
from std.collections import Dict, List
from ymo.doc import Doc, Event, Transaction, cleanup_ytext, last_transaction
from ymo.doc import manager, can_undo, can_redo, undo, redo, clear_undo, to_delta


comptime FRAME = "010401000601047465787404626f6c64047472756586010004626f6c640474727565840101016186010204626f6c64046e756c6c00"
comptime CLEANUP_UPDATE = "000101010001"


def from_hex(text: String) raises -> List[UInt8]:
    var raw = text.as_bytes()
    var data = List[UInt8]()
    for index in range(0, len(raw), 2):
        var value = 0
        for offset in range(2):
            var byte = Int(raw[index + offset])
            value = value * 16 + (byte - 48 if byte <= 57 else byte - 87)
        data.append(UInt8(value))
    return data^


def to_hex(data: List[UInt8]) -> String:
    var digits = String("0123456789abcdef")
    var raw = digits.as_bytes()
    var result = String()
    for index in range(len(data)):
        var byte = Int(data[index])
        result += chr(Int(raw[byte // 16]))
        result += chr(Int(raw[byte % 16]))
    return result^


def check(condition: Bool, label: String) raises:
    if not condition:
        raise Error(label)


def expect(doc: Doc, v1: String, v2: String, label: String) raises:
    check(doc.to_string() == "a", label + " text")
    check(to_delta(doc) == '[{"insert":"a","attributes":{"bold":true}}]', label + " delta")
    check(to_hex(doc.encode_update()) == v1, label + " v1")
    check(to_hex(doc.encode_update_v2()) == v2, label + " v2")


def type_notice(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    # The matching Yjs observer does not read its lazy e.delta/e.changes getter.
    if txn.local:
        check(not txn.has_origin, "cleanup origin")
        check(len(txn.deletes) == 1 and txn.deletes[0].clock == 0, "cleanup transaction deletion")
        meta["phase"] = "cleanup"
        print("cleanup type local")
    else:
        check(txn.has_origin and txn.origin == "wire", "remote origin")
        check(len(txn.deletes) == 0, "remote deletion set")
        meta["phase"] = "remote"
        print("cleanup type remote")


def update_notice(data: List[UInt8], txn: Transaction, mut meta: Dict[String, String]) raises:
    check("phase" in meta, "type observer precedes update observer")
    if txn.local:
        check(meta["phase"] == "cleanup" and to_hex(data) == CLEANUP_UPDATE, "cleanup update")
        print("cleanup update local")
    else:
        check(meta["phase"] == "remote" and to_hex(data) == FRAME, "remote update before cleanup")
        print("cleanup update remote")
    meta["notified"] = "yes"


def check_automatic(gc: Bool) raises:
    var doc = Doc(99, gc=gc)
    doc.apply_update(from_hex(FRAME), String("wire"))
    var txn = last_transaction(doc)
    check(txn.local and not txn.has_origin, "automatic cleanup is a separate local transaction")
    check(len(txn.deletes) == 1 and txn.deletes[0].client == 1 and txn.deletes[0].clock == 0 and txn.deletes[0].length == 1, "automatic cleanup delete range")
    if gc:
        expect(doc, "01040100010104746578740186010004626f6c640474727565840101016186010204626f6c64046e756c6c0101010001", "0002000202410203000300000701008600840086120d74657874626f6c6461626f6c64440001040101000101010400787e0101010000", "automatic gc")
    else:
        expect(doc, "010401000601047465787404626f6c64047472756586010004626f6c640474727565840101016186010204626f6c64046e756c6c0101010001", "000300030002410203000300000706008600840086161174657874626f6c64626f6c6461626f6c64440101040101000001040078787e0101010000", "automatic retained")
    var before = to_hex(doc.encode_update())
    check(cleanup_ytext(doc) == 0, "automatic cleanup is already complete")
    doc.apply_update(from_hex(FRAME), String("duplicate"))
    check(to_hex(doc.encode_update()) == before, "duplicate update unchanged")
    check(last_transaction(doc).local and len(last_transaction(doc).deletes) == 1, "unchanged operations preserve last transaction")


def check_explicit(gc: Bool) raises:
    var doc = Doc(99, gc=gc)
    # Match a local transaction importing valid redundant Items without Yjs's remote hook.
    doc.store.apply_update(from_hex(FRAME))
    check(cleanup_ytext(doc) == 1, "explicit redundant marker count")
    check(cleanup_ytext(doc) == 0, "explicit cleanup is idempotent")
    var block = doc.store._get(doc.store._must_start(1, 0))
    check(block.deleted and block.kind == (1 if gc else 6), "explicit cleanup retention")
    check(not doc.store._get(doc.store._must_start(1, 1)).deleted, "last redundant marker survives")


def check_notifications() raises:
    var doc = Doc(99)
    _ = doc.observe(type_notice)
    _ = doc.observe_update(update_notice)
    doc.apply_update(from_hex(FRAME), String("wire"))
    check(last_transaction(doc).meta["phase"] == "cleanup" and last_transaction(doc).meta["notified"] == "yes", "cleanup observer metadata")
    doc.apply_update(from_hex(FRAME), String("duplicate"))
    check(cleanup_ytext(doc) == 0, "unchanged cleanup has no notification")


def check_undo_retention(gc: Bool) raises:
    var doc = Doc(99, gc=gc)
    manager(doc)
    doc.apply_update(from_hex(FRAME), String("wire"))
    check(can_undo(doc) and not can_redo(doc), "local cleanup tracked by undo")
    var block = doc.store._get(doc.store._must_start(1, 0))
    check(block.deleted and block.kind == 6 and block.keep, "undo retains redundant format payload")
    expect(doc, "010401000601047465787404626f6c64047472756586010004626f6c640474727565840101016186010204626f6c64046e756c6c0101010001", "000300030002410203000300000706008600840086161174657874626f6c64626f6c6461626f6c64440101040101000001040078787e0101010000", "cleanup apply")
    undo(doc)
    expect(doc, "0201630046010004626f6c6404747275650401000601047465787404626f6c64047472756586010004626f6c640474727565840101016186010204626f6c64046e756c6c0101010001", "000300030104a3014103030003000100094600060086008400861a15626f6c6474657874626f6c64626f6c6461626f6c64440201040101000002010078040078787e0101010000", "cleanup undo")
    redo(doc)
    expect(doc, "0201630046010004626f6c6404747275650401000601047465787404626f6c64047472756586010004626f6c640474727565840101016186010204626f6c64046e756c6c026301000101010001", "000300030104a3014103030003000100094600060086008400861a15626f6c6474657874626f6c64626f6c6461626f6c64440201040101000002010078040078787e026301000001010000", "cleanup redo")
    check(can_undo(doc) and not can_redo(doc), "redo restores cleanup undo item")
    clear_undo(doc)
    block = doc.store._get(doc.store._must_start(1, 0))
    check(not block.keep and block.kind == (1 if gc else 6), "cleared cleanup retention")


def main() raises:
    check_automatic(True)
    check_automatic(False)
    check_explicit(True)
    check_explicit(False)
    check_notifications()
    check_undo_retention(True)
    check_undo_retention(False)
    print("format cleanup tests passed")

"""Yjs 13.6.33 chooses different redundant marks when event.delta is read."""
from std.collections import Dict, List
from ymo.doc import Doc, Transaction, Event, last_transaction
from ymo.any import _from_hex, _to_hex


comptime BASE = "01040a0004010174026162840a010163460a0001620474727565c60a010a020162046e756c6c00"
comptime PEER = "02021400460a0001620474727565c60a010a020162046e756c6c020a0004010174026162840a01016300"
comptime MERGED = "02021400460a0001620474727565c60a010a020162046e756c6c040a0004010174026162840a010163460a0001620474727565c60a010a020162046e756c6c"


def record(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if len(event.text_delta) != 0:
        raise Error("concurrent marks " + txn.origin + " payload " + event.payload)


def batch(events: List[Event], txn: Transaction, mut meta: Dict[String, String]) raises:
    if len(events) != 1:
        raise Error("duplicate deep event")
    record(events[0], txn, meta)


def observe_only(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    meta["observed"] = "y"


def unread(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if txn.origin == "":
        if event.payload != '[{"retain":2,"attributes":{"b":true}}]':
            raise Error("unexpected cleanup delta " + event.payload)
    else:
        record(event, txn, meta)


def check_marks(consume: Bool, deep: Bool) raises:
    var doc = Doc(10, "t", gc=False)
    doc.apply_update(_from_hex(BASE))
    if consume:
        _ = doc.observe(record, read_delta=not deep)
        _ = doc.observe_deep(batch, read_delta=deep)
    else:
        _ = doc.observe(unread)
    doc.apply_update(_from_hex(PEER), String("peer"))
    var actual = _to_hex(doc.encode_update())
    var expected = String(MERGED) + ("0114010001" if consume else "010a010301")
    if actual != expected:
        raise Error("delta read " + String(consume) + " got " + actual)
    doc.apply_update(_from_hex(PEER), String("duplicate"))
    if _to_hex(doc.encode_update()) != expected:
        raise Error("duplicate changed cleanup")


def main() raises:
    check_marks(False, False)
    check_marks(True, False)
    check_marks(True, True)
    var doc = Doc(99, "t")
    _ = doc.observe(observe_only, read_delta=True)
    _ = doc.observe(observe_only, read_delta=True)
    doc.insert(0, "a")
    if len(last_transaction(doc).changed) != 0 or doc.store.defer_merge:
        raise Error("empty getter transaction was not drained")

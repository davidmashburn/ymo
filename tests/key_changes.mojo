from std.collections import Dict
from ymo.any import _from_hex, _to_hex, any_bytes_data, any_int, any_is_undefined, any_undefined
from ymo.doc import Doc, Event, Transaction, array_event, map_event, last_transaction, transact
from ymo.doc import KEY_ADD, KEY_UPDATE, KEY_DELETE, SNAP_TYPE


def changes(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if len(event.keys) != 4 or "temporary" in event.keys:
        raise Error("transient changes")
    var file = event.keys["file"]
    if file.action != KEY_UPDATE or _to_hex(any_bytes_data(file.old_value.value().value)) != "ff00":
        raise Error("old binary value")
    var item = event.keys["nested"]
    if item.action != KEY_DELETE or item.old_value.value().kind != SNAP_TYPE:
        raise Error("deleted map")
    var target = item.old_value.value().target.value()
    if target.client != 98 or target.clock != 1 or target.root != "m":
        raise Error("old identity")
    var previous = event.keys["unknown"]
    if previous.action != KEY_UPDATE or not any_is_undefined(previous.old_value.value().value):
        raise Error("old undefined")
    if event.keys["new"].action != KEY_ADD or event.keys["new"].old_value:
        raise Error("added key")
    meta["seen"] = "yes"


def edit(mut doc: Doc) raises:
    doc.map_set("file", any_int(1))
    doc.map_set("file", any_int(2))
    doc.map_set("new", any_undefined())
    doc.map_delete("nested")
    doc.map_set("unknown", any_int(8))
    doc.map_set("temporary", any_int(1))
    doc.map_delete("temporary")


def main() raises:
    var doc = Doc(98, "m", "map")
    doc.map_set_bytes("file", _from_hex("ff00"))
    _ = doc.map_set_type("nested", "map")
    doc.map_set("unknown", any_undefined())
    var other = Doc(99, "m", "map")
    other.apply_update(doc.encode_update())
    _ = doc.observe(changes)
    _ = other.observe(changes)
    var wire = transact(doc, edit)
    other.apply_update(wire)
    if last_transaction(doc).meta["seen"] != "yes" or last_transaction(other).meta["seen"] != "yes":
        raise Error("missing event")
    var binary = Doc(1, "binary", "map")
    binary.map_set_bytes("key", _from_hex("00ff"))
    binary.map_delete("key")
    if map_event(binary) != '{"key":{"action":"delete","oldValue":{"0":0,"1":255}}}':
        raise Error("binary map " + map_event(binary))
    var seq = Doc(2, "seq", "array")
    seq.insert_bytes(0, _from_hex("00ff"))
    if array_event(seq) != '[{"insert":[{"0":0,"1":255}]}]':
        raise Error("binary array " + array_event(seq))
    seq.insert_json(0, ['"word"', '{"one":1}', 'undefined', '42'])
    if array_event(seq) != '[{"insert":["word",{"one":1},null,42]}]':
        raise Error("legacy JSON " + array_event(seq))

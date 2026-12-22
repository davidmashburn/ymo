from ymo.doc import Doc, Target, snapshot, type_list_to_array_snapshot
from ymo.doc import type_map_get_snapshot, type_map_get_all_snapshot, map_set_doc
from ymo.doc import SNAP_CODE_UNIT, SNAP_TYPE, SNAP_SUBDOC
from ymo.any import any_int, any_undefined, any_is_undefined, any_bytes_data, _from_hex, _to_hex


def main() raises:
    var doc = Doc(1, "items", "array", gc=False)
    doc.insert_any(0, [any_int(1), any_undefined()])
    doc.insert_bytes(2, _from_hex("007fff"))
    var clock = doc.insert_type(3, "map")
    doc.nested_map_set(1, clock, "score", any_int(42))
    var before = snapshot(doc)
    doc.nested_map_set(1, clock, "score", any_int(99))
    doc.delete(2, 1)
    doc.select_root("options", "map")
    var items = type_list_to_array_snapshot(doc, before, Target("items"))
    if len(items) != 4 or items[0].value.number != 1 or not any_is_undefined(items[1].value):
        raise Error("snapshot values")
    if _to_hex(any_bytes_data(items[2].value)) != "007fff" or items[3].kind != SNAP_TYPE:
        raise Error("snapshot binary or type")
    var target = items[3].target.value()
    if target.client != 1 or target.clock != clock or target.root != "items":
        raise Error("snapshot target")
    if type_map_get_snapshot(doc, "score", before, target).value.number != 42:
        raise Error("nested previous score")
    if type_map_get_all_snapshot(doc, snapshot(doc), target)["score"].value.number != 99:
        raise Error("nested current score")
    var child = Doc(4)
    map_set_doc(doc, "doc", child)
    doc.map_set("unset", any_undefined())
    doc.map_set_bytes("buffer", _from_hex("00ff"))
    var previous = snapshot(doc)
    doc.map_delete("doc")
    doc.map_delete("buffer")
    var entries = type_map_get_all_snapshot(doc, previous)
    if len(entries) != 3 or entries["doc"].kind != SNAP_SUBDOC or entries["doc"].subdoc.value().guid != child.guid:
        raise Error("historical child")
    if _to_hex(any_bytes_data(entries["buffer"].value)) != "00ff" or not any_is_undefined(entries["unset"].value):
        raise Error("historical map data")
    if not any_is_undefined(type_map_get_snapshot(doc, "missing", previous).value):
        raise Error("missing value")
    doc.select_root("body", "text")
    doc.insert(0, "a😀")
    doc.insert_embed(3, "42")
    var units = type_list_to_array_snapshot(doc, snapshot(doc))
    if len(units) != 4 or units[0].value.text != "a" or units[3].value.number != 42:
        raise Error("text and embed")
    if units[1].kind != SNAP_CODE_UNIT or units[1].code_unit != 0xd83d or units[2].code_unit != 0xde00:
        raise Error("UTF-16 pair")

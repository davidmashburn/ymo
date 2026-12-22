"""Whole-text properties and XML nodes, compared with Yjs 13.6.33."""
from std.collections import Dict
from ymo.any import _to_hex, any_int, any_bool, any_bytes, any_bytes_data, any_string, any_is_undefined
from ymo.doc import Doc, Target, Event, Transaction, KEY_UPDATE, KEY_ADD
from ymo.doc import transact, snapshot, type_map_get_snapshot, manager, undo, redo, can_undo, to_delta, last_transaction


def edit(mut doc: Doc) raises:
    doc.set_attribute("score", any_int(2))
    doc.insert(0, "ab")
    doc.set_attribute("photo", any_bytes([UInt8(7), UInt8(8)]))
    doc.set_attribute("tmp", any_bool(True))
    doc.remove_attribute("tmp")


def observe_edit(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if not event.child_list_changed or event.payload != '[{"insert":"ab"}]':
        raise Error("text changes " + event.payload)
    if event.keys_changed != [String("score"), String("photo"), String("tmp")]:
        raise Error("key order")
    if len(event.keys) != 2 or event.keys["score"].action != KEY_UPDATE or event.keys["photo"].action != KEY_ADD:
        raise Error("key actions")
    if event.keys["score"].old_value.value().value.number != 1:
        raise Error("old attribute")
    meta["accept"] = "yes"


def capture(txn: Transaction) -> Bool:
    return txn.manager_origin or (txn.meta.get("accept", "") == "yes" and len(txn.changed_parents) == 1)


def verify(doc: Doc) raises:
    var values = doc.get_attributes()
    if len(values) != 2 or values["score"].value.number != 2:
        raise Error("read attributes")
    if _to_hex(any_bytes_data(values["photo"].value)) != "0708" or not any_is_undefined(doc.get_attribute("tmp").value):
        raise Error("binary or deleted attribute")
    if doc.to_string() != "ab" or to_delta(doc) != '[{"insert":"ab"}]' or len(doc.text_attributes(0)):
        raise Error("attribute leaked into inline formatting")


def check_text() raises:
    var doc = Doc(79, "body", gc=False)
    doc.set_attribute("score", any_int(1))
    var before = snapshot(doc)
    manager(doc, 0, capture_transaction=capture)
    var token = doc.observe(observe_edit)
    _ = transact(doc, edit)
    doc.unobserve(token)
    verify(doc)
    if type_map_get_snapshot(doc, "score", before).value.number != 1 or not can_undo(doc):
        raise Error("snapshot or observer metadata")
    if _to_hex(doc.encode_update()) != "01054f00280104626f64790573636f7265017d01a84f00017d02040104626f6479026162230104626f64790570686f746f020708280104626f647903746d700178014f0200010501":
        raise Error("text v1 " + _to_hex(doc.encode_update()))
    if _to_hex(doc.encode_update_v2()) != "000003cf0100010000092800a8000400230028281f626f647973636f7265626f64796162626f647970686f746f626f6479746d7004050402040504030101000241010105007d017d0202070878014f0200000400":
        raise Error("text v2 " + _to_hex(doc.encode_update_v2()))
    var peer = Doc(81, "body")
    peer.apply_update_v2(doc.encode_update_v2())
    verify(peer)
    undo(doc)
    if doc.to_string() != "" or len(doc.get_attributes()) != 1 or doc.get_attribute("score").value.number != 1:
        raise Error("undo properties")
    redo(doc)
    verify(doc)
    doc.remove_attribute("score")
    if not any_is_undefined(doc.get_attribute("score").value):
        raise Error("remove")


def check_xml() raises:
    var doc = Doc(80, "a", "array", gc=False)
    var elem = Target("a", 80, doc.insert_type(0, "xml-element", "ASIDE"))
    var text = Target("a", 80, doc.insert_type(1, "xml-text"))
    var hook = Target("a", 80, doc.insert_type(2, "xml-hook", "plugin"))
    var frag = Target("a", 80, doc.insert_type(3, "xml-fragment"))
    doc.set_attribute("flag", any_bool(True), elem)
    doc.set_attribute("key", any_string("val"), text)
    doc.nested_insert(80, text.clock, 0, "z")
    if _to_hex(doc.encode_update()) != "010750000701016103054153494445875000068750010506706c7567696e875002042800500004666c6167017828005001036b657901770376616c04005001017a00":
        raise Error("xml v1 " + _to_hex(doc.encode_update()))
    if _to_hex(doc.encode_update_v2()) != "0002000203d00105060003004402000007070087022801041b14614153494445706c7567696e666c61676b65797a01050604030103010000040306050402410001070078770376616c00":
        raise Error("xml v2 " + _to_hex(doc.encode_update_v2()))
    var peer = Doc(81, "a", "array")
    peer.apply_update(doc.encode_update())
    if peer.get_attribute("flag", elem).value.tag != any_bool(True).tag or peer.get_attributes(text)["key"].value.text != "val":
        raise Error("nested attribute read")
    for scope in [Target("a"), hook, frag]:
        try:
            doc.set_attribute("bad", any_int(1), scope)
        except:
            continue
        raise Error("wrong target")
    doc.remove_attribute("key", text)
    if len(doc.get_attributes(text)):
        raise Error("nested delete")


def main() raises:
    check_text()
    check_xml()
    check_xml_event()


def xml_edit(mut doc: Doc) raises:
    var p = Target("x", 83, 0)
    doc.set_attribute("old", any_int(2), p)
    doc.set_attribute("temp", any_bool(True), p)
    doc.remove_attribute("temp", p)
    _ = doc.insert_xml_text(83, 0, 0, "z")
    doc.set_attribute("title", any_string("q"), p)


def xml_event(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if event.path != "[0]" or not event.child_list_changed or "xml" in meta:
        raise Error("XML observer path or grouping")
    if event.keys_changed != [String("old"), String("temp"), String("title")]:
        raise Error("XML attribute order")
    if event.payload != '{"childListChanged":true,"attributesChanged":["old","temp","title"],"delta":[{"insert":["z"]}],"keys":{"old":{"action":"update","oldValue":1},"title":{"action":"add"}}}':
        raise Error("XML event " + event.payload)
    if len(event.added) != 1 or len(event.deleted) or len(event.sequence_delta) != 1:
        raise Error("XML sequence item sets")
    if event.sequence_delta[0].values[0].target.value().clock != event.added[0].clock:
        raise Error("XML child identity")
    meta["xml"] = "seen"


def check_xml_event() raises:
    var doc = Doc(83, "x", "xml")
    var p = Target("x", 83, doc.insert_xml_element(0, "P"))
    doc.set_attribute("old", any_int(1), p)
    _ = doc.observe(xml_event, True)
    _ = transact(doc, xml_edit)
    if last_transaction(doc).meta.get("xml", "") != "seen":
        raise Error("missing XML callback")

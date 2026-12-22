from std.collections import Dict, List
from ymo.any import any_bytes, any_bytes_data, any_string, _to_hex
from ymo.doc import Doc, DocEvent, Target, Transaction, SUBDOCS, SNAP_SUBDOC
from ymo.doc import insert_doc, map_set_doc, open_subdoc, last_transaction


def notice(event: DocEvent) raises:
    if event.kind != SUBDOCS:
        raise Error("unexpected document event")
    if len(event.removed) == 1:
        if len(event.added) != 1 or len(event.loaded) != 0:
            raise Error("unload must replace exactly one handle")
        if event.added[0].should_load or event.added[0].guid != event.removed[0].guid:
            raise Error("unload identity")
    elif len(event.loaded) != 1 or not event.loaded[0].should_load:
        raise Error("load event")


def reject_wire(data: List[UInt8], txn: Transaction, mut meta: Dict[String, String]) raises:
    raise Error("local child lifecycle generated a wire update")


def main() raises:
    var doc = Doc(67, "r", "array", collection_id="books")
    var m = Target("r", 67, doc.insert_type(0, "map"))
    var a = Target("r", 67, doc.nested_map_set_type(67, m.clock, "a", "array"))
    doc.select_root("elsewhere", "text")
    var child = Doc(68, gc=False, guid=String("child"), auto_load=True, meta=any_string("flag"))
    var other = Doc(69, guid=String("other"), should_load=False)
    insert_doc(doc, 0, child, a)
    map_set_doc(doc, "c", other, m)
    doc.map_put("buf", any_bytes([0, 255]), m)
    # Captured from Yjs 13.6.33 for Array<Map> with a nested array, two
    # child documents and a Uint8Array. Loading is local to the replica.
    var wire = "0105430007010172012700430001610009004301056368696c64760302676379086175746f4c6f616478046d6574617704666c6167290043000163056f74686572760023004300036275660200ff00"
    if _to_hex(doc.encode_update()) != wire or doc.store.root != "elsewhere":
        raise Error("subdoc bytes " + _to_hex(doc.encode_update()))
    if doc.array_get(0, a).kind != SNAP_SUBDOC or doc.map_value("c", m).subdoc.value().should_load:
        raise Error("child read")
    if _to_hex(any_bytes_data(doc.map_value("buf", m).value)) != "00ff":
        raise Error("nested binary")
    var peer = Doc(70, "r", "array", collection_id="other-library")
    peer.apply_update_v2(doc.encode_update_v2())
    var remote = peer.array_get(0, a).subdoc.value()
    if not remote.should_load or remote.collection_id != "other-library" or remote.meta.text != "flag":
        raise Error("remote options")
    if peer.map_value("c", m).subdoc.value().should_load:
        raise Error("remote lazy")
    _ = doc.observe_update(reject_wire)
    _ = doc.observe_doc(notice)
    doc.destroy_subdoc(67, 2)
    doc.load_subdoc(67, 3)
    doc.load_subdoc(67, 3)
    doc.destroy_subdoc(67, 3)
    if doc.array_get(0, a).subdoc.value().should_load or doc.map_value("c", m).subdoc.value().should_load:
        raise Error("not unloaded")
    if _to_hex(doc.encode_update()) != wire or len(last_transaction(doc).changed) != 0:
        raise Error("child lifecycle mutated parent")
    var fresh = open_subdoc(doc.array_get(0, a).subdoc.value(), 71)
    if fresh.should_load or fresh.guid != "child" or not fresh.auto_load or fresh.store.gc:
        raise Error("reopened child")
    peer.delete(0, 1)
    if len(peer.get_subdocs()) != 0:
        raise Error("recursive removal")

from std.collections import Dict, List
from ymo.doc import Doc, Event, Transaction, Target, transact, last_transaction, text_event
from ymo.doc import any_int, relative_from_index, absolute_position, snapshot, doc_from_snapshot


def edit(mut doc: Doc) raises:
    doc.insert(0, "abc")
    doc.select_root("meta", "map")
    doc.map_set("n", any_int(7))
    doc.select_root("other", "text")
    doc.insert(0, "xyz")
    doc.select_root("tree", "xml")
    _ = doc.insert_xml_element(0, "FOO")
    doc.select_root("list", "array")
    var nested = doc.insert_type(0, "text")
    doc.nested_insert(1, nested, 0, "child")


def observe(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if event.target.root != "body" or event.current_target.root != "body" or "body" in meta:
        raise Error("observer delivered for another root")
    meta["body"] = event.payload


def main() raises:
    var source = Doc(1, "body", gc=False)
    _ = source.observe(observe)
    var data = transact(source, edit)
    var saved = snapshot(source)
    var tx = last_transaction(source)
    if len(tx.changed) != 5 or tx.meta["body"] != "[{\"insert\":\"abc\"}]":
        raise Error("target deduplication")
    if source.to_json() != "[\"child\"]":
        raise Error("array root")
    source.select_root("body", "text")
    var pos = relative_from_index(source, 3)
    var inside = relative_from_index(source, 1)
    source.select_root("other", "text")
    if source.to_string() != "xyz" or text_event(source) != "[{\"insert\":\"xyz\"}]":
        raise Error("per-root payload")
    source.insert(0, "x")
    if absolute_position(source, pos).index != 3 or absolute_position(source, inside).target.root != "body":
        raise Error("position resolved on wrong root")
    var peer = Doc(2, "meta", "map")
    peer.apply_update(data)
    if len(peer.root_names()) != 5 or peer.map_get("n").number != 7:
        raise Error("unbound root registration")
    peer.select_root("tree", "xml")
    if peer.to_string() != "<foo></foo>":
        raise Error("xml root")
    peer.select_root("body", "text")
    peer.insert(1, "!")
    var from_peer = peer.encode_update_v2()
    peer.apply_update_v2(source.encode_update_v2())
    source.apply_update_v2(from_peer)
    if source.to_string() != "xxyz" or peer.to_string() != "a!bc":
        raise Error("selected root changed")
    source.select_root("body", "text")
    if source.to_string() != "a!bc":
        raise Error("cross-root convergence")
    var restored = doc_from_snapshot(source, saved)
    restored.select_root("other", "text")
    if restored.to_string() != "xyz":
        raise Error("snapshot")
    try:
        peer.select_root("meta", "array")
    except:
        if peer.to_string() != "a!bc":
            raise Error("failed switch mutated selection")
    else:
        raise Error("allowed conflicting root kind")
    peer.select_root("", "text")
    peer.insert(0, "unnamed")
    source.apply_update(peer.encode_update())
    source.select_root("", "text")
    if source.to_string() != "unnamed":
        raise Error("unnamed root")

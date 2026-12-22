from ymo.delete_set import DeleteSet
from ymo.store import collect_all
from ymo.doc import Doc, snapshot, doc_from_snapshot, decode_snapshot, any_int
from ymo.store import Block
from ymo.any import _to_hex, _from_hex


def preserve_first(block: Block) -> Bool:
    return block.clock > 0


def main() raises:
    var doc = Doc(1)
    doc.insert(0, "hi")
    try:
        _ = doc_from_snapshot(doc, snapshot(doc))
    except e:
        if String(e) != "snapshot restoration requires gc=False on the source document":
            raise e
    else:
        raise Error("accepted gc-enabled source")
    var saved = Doc(1, gc=False)
    saved.insert(0, "abc")
    var start = snapshot(saved)
    saved.delete(1, 1)
    if doc_from_snapshot(saved, start).to_string() != "abc":
        raise Error("past state")
    if doc_from_snapshot(saved, snapshot(saved)).to_string() != "ac":
        raise Error("later state")
    try:
        _ = doc_from_snapshot(saved, decode_snapshot(_from_hex("00010104")))
    except e:
        if String(e) != "snapshot exceeds integrated state":
            raise e
    else:
        raise Error("accepted missing history")
    var filtered = Doc(2, gc_filter=preserve_first)
    filtered.insert(0, "ab")
    filtered.delete(0, 1)
    filtered.delete(0, 1)
    filtered.try_gc()
    if filtered.store.blocks[0][0].kind != 4 or filtered.store.blocks[0][1].kind != 1:
        raise Error("filter")
    var peer = Doc(3)
    peer.apply_update(saved.encode_update())
    var restored = doc_from_snapshot(saved, snapshot(saved))
    if _to_hex(peer.encode_update()) != _to_hex(restored.encode_update()):
        raise Error("remote gc")
    var map = Doc(7, "map", "map", gc=False)
    map.map_set("k", any_int(4))
    var before = snapshot(map)
    map.map_set("k", any_int(5))
    map.map_delete("k")
    if doc_from_snapshot(map, before).map_get("k").number != 4:
        raise Error("map history")
    var selective = Doc(8, gc=False)
    selective.insert(0, "sensitive")
    selective.delete(0, 9)
    var requested = DeleteSet()
    requested.add(8, 2, 4)
    requested.add(1000, 0, 1)
    selective.try_gc(requested, collect_all)
    var blocks = selective.store.blocks[0].copy()
    if len(blocks) != 3 or blocks[0].text != "se" or blocks[2].text != "ive":
        raise Error("collected outside requested range")
    if blocks[1].kind != 1 or blocks[1].text != "" or blocks[1].length != 4:
        raise Error("collected item retains text")
    var private_map = Doc(9, "map", "map")
    private_map.map_set("secret", any_int(123))
    private_map.map_delete("secret")
    if private_map.store.blocks[0][0].payload != "":
        raise Error("collected item retains encoded data")

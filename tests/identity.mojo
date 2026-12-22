from ymo.doc import Doc, snapshot, doc_from_snapshot
from ymo.any import any_bigint


def main() raises:
    var peer = Doc()
    var first = peer.store.client_id
    if first < 0 or first > 0xffffffff:
        raise Error("client ID range")
    var source = Doc(first, gc=False)
    source.insert(0, "a")
    var saved = snapshot(source)
    peer.apply_update(source.encode_update())
    if peer.store.client_id == first:
        raise Error("automatic client did not rotate on collision")
    var second = peer.store.client_id
    peer.insert(1, "x")
    peer.apply_update(peer.encode_update())
    if peer.store.client_id != second:
        raise Error("rotated on echo")
    var fork = doc_from_snapshot(source, saved)
    if fork.store.client_id == first:
        raise Error("snapshot reused the writer's client ID")
    fork.insert(1, "y")
    source.insert(1, "z")
    fork.apply_update(source.encode_update())
    source.apply_update(fork.encode_update())
    if source.to_string() != fork.to_string() or source.visible_length() != 3:
        raise Error("concurrent edit after snapshot")
    var pinned = Doc(first)
    pinned.apply_update(source.encode_update())
    if pinned.store.client_id != first:
        raise Error("explicit client changed")
    var outer = Doc(1, "a", "array")
    var inner = outer.insert_type(0, "array")
    outer.nested_insert_any(1, inner, 0, [any_bigint(7)])
    var receiver = Doc(2, "a", "array")
    receiver.apply_update_v2(outer.encode_update_v2())
    if receiver.any_length() != 1:
        raise Error("nested BigInt update rejected")

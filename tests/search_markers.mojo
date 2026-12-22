"""Bounded list-position markers: wire parity, invalidation, and measured work.

Searches intentionally include tombstones, absorbed marker IDs, different roots,
nested parents, remote updates, undo/redo, GC, and failed range validation.
"""
from std.collections import List
from ymo.any import _to_hex, any_int
from ymo.doc import Doc, clear_undo, manager, redo, undo
from ymo.store import MAX_SEARCH_MARKERS, Spot, Store


def check(ok: Bool, message: String) raises:
    if not ok:
        raise Error(message)


def position(mut store: Store, index: Int) raises -> Spot:
    return store._find_spot(store.start_client, store.start_clock, index, True)


def nested_position(mut store: Store, client: Int, clock: Int, index: Int) raises -> Spot:
    var head = store._type_head(client, clock)
    if head.client_index < 0:
        return store._find_spot(-1, 0, index, True)
    var block = store._get(head)
    return store._find_spot(block.client, block.clock, index, True)


def equal_spot(a: Spot, b: Spot) raises:
    check(a.origin_client == b.origin_client and a.origin_clock == b.origin_clock
        and a.right_origin_client == b.right_origin_client
        and a.right_origin_clock == b.right_origin_clock, "cached insertion origins")


def same(a: Doc, b: Doc, label: String) raises:
    check(_to_hex(a.encode_update()) == _to_hex(b.encode_update()), label + " v1")
    check(_to_hex(a.encode_update_v2()) == _to_hex(b.encode_update_v2()), label + " v2")


def fill(mut doc: Doc, count: Int) raises:
    # ContentBinary blocks cannot merge, as in an array of binary records.
    for i in range(count):
        doc.insert_bytes(i, [UInt8(i % 256)])


def markers(store: Store, root: String, client: Int = -1, clock: Int = 0) -> Int:
    var count = 0
    for marker in store._search_markers:
        if marker.belongs_to(root, client, clock):
            count += 1
    return count


def nearby_edits() raises:
    var cached = Doc(310, "records", "array", gc=False)
    fill(cached, 512)
    var plain = Doc(310, "records", "array", gc=False)
    plain.apply_update(cached.encode_update())
    plain.store._search_markers_enabled = False
    cached.store._search_markers.clear()
    equal_spot(position(cached.store, 384), position(plain.store, 384))
    check(cached.store._search_marker_steps == 384, "cold search work")
    var cached_steps = 0
    var plain_steps = 0
    for i in range(64):
        var index = 384 + i // 4
        cached.insert_bytes(index, [UInt8(i)])
        cached_steps += cached.store._search_marker_steps
        plain.insert_bytes(index, [UInt8(i)])
        plain_steps += plain.store._search_marker_steps
    same(cached, plain, "nearby edits")
    check(cached_steps * 100 < plain_steps, "markers do not reduce actual edit searches")
    print("marker-work nearby edits", cached_steps, plain_steps)


def split_merge_and_tombstones() raises:
    var cached = Doc(1, "array", "array")
    cached.insert_any(0, [any_int(1), any_int(2), any_int(3)])
    var plain = Doc(1, "array", "array")
    plain.apply_update(cached.encode_update())
    plain.store._search_markers_enabled = False
    # Two splits place a marker on a right-hand block, then merging absorbs it.
    equal_spot(position(cached.store, 1), position(plain.store, 1))
    equal_spot(position(cached.store, 3), position(plain.store, 3))
    check(markers(cached.store, "array") >= 2, "split marker not created")
    cached.store._merge_pass()
    plain.store._merge_pass()
    equal_spot(position(cached.store, 2), position(plain.store, 2))
    cached.store._merge_pass()
    plain.store._merge_pass()
    same(cached, plain, "absorbed marker")
    cached.delete(1, 1)
    plain.delete(1, 1)
    check(markers(cached.store, "array") == 0, "delete left stale marker")
    # Warm a marker immediately before the deleted item. Insertion must stop
    # before that tombstone, matching the independently pinned Yjs fixture.
    equal_spot(position(cached.store, 1), position(plain.store, 1))
    cached.insert_any(1, [any_int(4)])
    plain.insert_any(1, [any_int(4)])
    same(cached, plain, "tombstone boundary")
    check(_to_hex(cached.encode_update()) == "010401000801056172726179017d0181010001880101017d03c801000101017d040101010101", "Yjs 13.6.33 replacement fixture")
    var before = _to_hex(cached.encode_update())
    for index in [-1, 4]:
        try:
            cached.insert_bytes(index, [UInt8(7)])
        except e:
            check(String(e) == "insert index out of range", "range failure changed")
        else:
            raise Error("invalid cached index accepted")
        check(_to_hex(cached.encode_update()) == before, "range rejection mutated store")


def remote_undo_and_gc() raises:
    var cached = Doc(320, "records", "array", gc=False)
    fill(cached, 96)
    var plain = Doc(320, "records", "array", gc=False)
    plain.apply_update(cached.encode_update())
    plain.store._search_markers_enabled = False
    manager(cached)
    manager(plain)
    _ = position(cached.store, 70)
    cached.delete(5, 3)
    plain.delete(5, 3)
    check(markers(cached.store, "records") == 0, "undo tracked delete invalidation")
    _ = position(cached.store, 70)
    undo(cached)
    undo(plain)
    check(markers(cached.store, "records") == 0, "undo insertion invalidation")
    same(cached, plain, "undo")
    _ = position(cached.store, 70)
    redo(cached)
    redo(plain)
    check(markers(cached.store, "records") == 0, "redo deletion invalidation")
    same(cached, plain, "redo")
    clear_undo(cached)
    clear_undo(plain)
    var remote = Doc(321, "records", "array", gc=False)
    remote.apply_update(cached.encode_update())
    remote.insert_bytes(2, [UInt8(99)])
    _ = position(cached.store, 70)
    cached.apply_update_v2(remote.encode_update_v2())
    plain.apply_update_v2(remote.encode_update_v2())
    check(markers(cached.store, "records") == 0, "remote prefix insertion invalidation")
    same(cached, plain, "remote insert")
    equal_spot(position(cached.store, 70), position(plain.store, 70))
    # Idempotent update application must preserve valid markers.
    cached.apply_update_v2(remote.encode_update_v2())
    check(markers(cached.store, "records") > 0, "idempotent update loses marker")
    remote.delete(80, 2)
    cached.apply_update(remote.encode_update())
    plain.apply_update(remote.encode_update())
    check(markers(cached.store, "records") == 0, "remote deletion invalidation")
    cached.store.gc = True
    plain.store.gc = True
    cached.store.try_gc()
    plain.store.try_gc()
    equal_spot(position(cached.store, 70), position(plain.store, 70))
    same(cached, plain, "GC")


def per_type_and_nested_gc() raises:
    var cached = Doc(330, "a", "array")
    fill(cached, 48)
    cached.select_root("b", "array")
    fill(cached, 48)
    cached.select_root("a", "array")
    var child = cached.insert_type(0, "array")
    for i in range(24):
        cached.nested_insert_bytes(330, child, i, [UInt8(i)])
    var plain = Doc(330, "a", "array")
    plain.apply_update(cached.encode_update())
    plain.store._search_markers_enabled = False
    _ = position(cached.store, 40)
    _ = nested_position(cached.store, 330, child, 20)
    cached.select_root("b", "array")
    plain.select_root("b", "array")
    _ = position(cached.store, 40)
    cached.select_root("a", "array")
    plain.select_root("a", "array")
    cached.insert_bytes(0, [UInt8(200)])
    plain.insert_bytes(0, [UInt8(200)])
    check(markers(cached.store, "a") == 0, "head change invalidation")
    check(markers(cached.store, "b") > 0, "unrelated root invalidation")
    check(markers(cached.store, "", 330, child) > 0, "unrelated child invalidation")
    equal_spot(nested_position(cached.store, 330, child, 21), nested_position(plain.store, 330, child, 21))
    # A deleted parent recursively collects its child sequence and cache.
    cached.delete(1, 1)
    plain.delete(1, 1)
    check(markers(cached.store, "", 330, child) == 0, "collected child marker")
    check(markers(cached.store, "b") > 0, "nested GC invalidated another root")
    same(cached, plain, "per-type and nested GC")
    cached.select_root("b", "array")
    plain.select_root("b", "array")
    equal_spot(position(cached.store, 40), position(plain.store, 40))
    check(cached.store._search_marker_steps <= 2, "unrelated type lost acceleration")


def bounded_and_differential() raises:
    var cached = Doc(340, "records", "array", gc=False)
    fill(cached, 192)
    var plain = Doc(340, "records", "array", gc=False)
    plain.apply_update(cached.encode_update())
    plain.store._search_markers_enabled = False
    cached.store._search_markers.clear()
    for i in range(1, 185):
        equal_spot(position(cached.store, i), position(plain.store, i))
    check(len(cached.store._search_markers) == MAX_SEARCH_MARKERS, "marker budget")
    var seed = 17
    for i in range(80):
        seed = (seed * 25173 + 13849) % 65536
        var length = cached.any_length()
        var query = seed % (length + 1)
        equal_spot(position(cached.store, query), position(plain.store, query))
        var index = (seed // 11) % (length + 1)
        if i % 7 == 0:
            var remote = Doc(400 + i, "records", "array", gc=False)
            remote.apply_update(cached.encode_update())
            remote.insert_bytes(index, [UInt8(i)])
            cached.apply_update_v2(remote.encode_update_v2())
            plain.apply_update_v2(remote.encode_update_v2())
        elif i % 5 == 0 and index < length:
            cached.delete(index, min(3, length - index))
            plain.delete(index, min(3, length - index))
        elif i % 3 == 0:
            cached.insert_any(index, [any_int(i), any_int(-i)])
            plain.insert_any(index, [any_int(i), any_int(-i)])
        else:
            cached.insert_bytes(index, [UInt8(i)])
            plain.insert_bytes(index, [UInt8(i)])
        same(cached, plain, "differential edit " + String(i))
        check(len(cached.store._search_markers) <= MAX_SEARCH_MARKERS, "marker leak")


def xml_and_empty_ranges() raises:
    var cached = Doc(350, "tree", "xml", gc=False)
    var plain = Doc(350, "tree", "xml", gc=False)
    plain.store._search_markers_enabled = False
    for i in range(4):
        _ = cached.insert_xml_element(i, "n" + String(i))
        _ = plain.insert_xml_element(i, "n" + String(i))
    equal_spot(position(cached.store, 3), position(plain.store, 3))
    cached.delete(1, 1)
    plain.delete(1, 1)
    equal_spot(position(cached.store, 1), position(plain.store, 1))
    _ = cached.insert_xml_element(1, "replacement")
    _ = plain.insert_xml_element(1, "replacement")
    same(cached, plain, "XML replacement")
    # Yjs 13.6.33, client 350, gc:false; insert n0..n3, delete(1,1),
    # insert(1,[new Y.XmlElement('replacement')]).
    check(_to_hex(cached.encode_update_v2()) == "000300030203de0504040003004401020507008702c71c17747265656e306e316e326e337265706c6163656d656e740442020b01010243030001050001de02010100", "Yjs XML marker fixture")
    var empty = Store(351, "empty")
    for index in [-1, 1]:
        try:
            _ = empty.local_insert_xml_element(index, "invalid")
        except e:
            check(String(e) == "insert index out of range", "empty range failure")
        else:
            raise Error("empty invalid insertion accepted")
        check(empty.state(351) == 0, "empty invalid insertion consumed a clock")


def main() raises:
    nearby_edits()
    split_merge_and_tombstones()
    remote_undo_and_gc()
    per_type_and_nested_gc()
    bounded_and_differential()
    xml_and_empty_ranges()

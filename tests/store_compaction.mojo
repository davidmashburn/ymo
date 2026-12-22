from std.testing import assert_equal, assert_true
from ymo.doc import Doc, equal_snapshots, snapshot
from ymo.store import Store


def growth() raises:
    var store = Store(7, "data")
    store.defer_merge = True
    for i in range(256):
        store.local_insert(i, "x")
    assert_equal(len(store.blocks[0]), 256)
    store.defer_merge = False
    store._merge_pass()
    assert_equal(len(store.blocks[0]), 1)
    assert_equal(store.to_string(), "x" * 256)
    assert_equal(store.state(7), 256)

    # Split a single item repeatedly, forcing growth with a second client
    # linked past the end. The far neighbor must follow the new tail ID.
    var a = Doc(11, gc=False)
    a.insert(0, "y" * 128)
    var b = Doc(12, gc=False)
    b.apply_update(a.encode_update())
    b.insert(128, "!")
    a.apply_update(b.encode_update())
    var before = a.encode_update()
    var start = a.store._loc_start(11, 0)
    for i in range(127):
        start = a.store._split(start, 1)
        var neighbor = a.store._get(a.store._loc_start(12, 0))
        assert_equal(neighbor.left_client, 11)
        assert_equal(neighbor.left_clock, i + 1)
        assert_equal(neighbor.origin_clock, 127)
    a.store._merge_pass()
    var far = a.store._get(a.store._loc_start(12, 0))
    assert_equal(far.left_clock, 0)
    assert_equal(far.origin_clock, 127)
    assert_equal(a.encode_update(), before)
    assert_equal(a.to_string(), "y" * 128 + "!")


def diff(doc: Doc, vector: List[UInt8], v2: Bool) raises -> List[UInt8]:
    if v2:
        return doc.encode_diff_v2(vector)
    return doc.encode_diff(vector)


def deliver(mut doc: Doc, data: List[UInt8], v2: Bool) raises:
    for _ in range(2):
        if v2:
            doc.apply_update_v2(data)
        else:
            doc.apply_update(data)


def converged(doc: Doc, reference: Doc) raises:
    assert_equal(doc.to_string(), reference.to_string())
    assert_true(equal_snapshots(snapshot(doc), snapshot(reference)))
    assert_equal(len(doc.store.pending), 0)
    assert_equal(len(doc.store.pending_deletes.clients), 0)


def replay(v2: Bool) raises:
    var a = Doc(1, gc=False)
    var b = Doc(2, gc=False)
    var empty = b.encode_state_vector()
    a.insert(0, "A🍎B")
    var seed = diff(a, empty, v2)
    var initial = a.encode_state_vector()
    deliver(b, seed, v2)
    # Both writers split the surrogate pair at the same UTF-16 boundary.
    a.insert(2, "X")
    var first = diff(a, initial, v2)
    var middle = a.encode_state_vector()
    a.insert(3, "Y")
    var second = diff(a, middle, v2)
    b.insert(2, "Z")
    var other = diff(b, initial, v2)
    var prior = b.encode_state_vector()
    b.delete(4, 1)
    var deletion = diff(b, prior, v2)
    deliver(a, other, v2)
    deliver(a, deletion, v2)
    deliver(b, second, v2)
    assert_true(len(b.store.pending) > 0)
    deliver(b, first, v2)
    assert_equal(a.to_string(), String("A�XYZ�"))
    converged(a, b)
    converged(b, a)

    var packets = [seed^, first^, second^, other^, deletion^]
    for order in [[4, 2, 3, 1, 0], [2, 0, 4, 3, 1], [3, 1, 4, 0, 2], [0, 1, 2, 3, 4]]:
        var peer = Doc(10, gc=False)
        for index in order:
            deliver(peer, packets[index], v2)
        converged(peer, a)
        deliver(peer, diff(a, peer.encode_state_vector(), v2), v2)
        converged(peer, a)


def main() raises:
    growth()
    replay(False)
    replay(True)

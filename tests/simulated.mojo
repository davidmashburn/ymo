from std.collections import Dict, List
from std.testing import assert_equal, assert_true, assert_false, assert_raises
from tests.fixtures.simulated import SEED_UPDATE, REPLACE_UPDATE, REPLACE_EVENT, REPLACED
from tests.fixtures.simulated import CONCURRENT_UPDATE, CONCURRENT, DELETE_DIFF, DELETED
from tests.fixtures.simulated import REMOTE_DELETE, REMOTE_RESOLVED, REMOTE_EIGHT, REMOTE_SEVEN
from tests.fixtures.simulated import HIDDEN_UPDATE, HIDDEN_EVENT, CHAIN_V1, CHAIN_V2
from ymo.any import AnyValue, any_int, bytes_payload, payload_bytes
from ymo.binary import bytes_equal
from ymo.doc import Doc, Edit, Event, Transaction, array_event, delete_edit, insert_any_edit, transact
from ymo.doc import equal_snapshots, last_transaction, snapshot
from ymo.observed import apply_observed_array_update
from ymo.simulated import SimulatedLink, reconcile


def _seed(mut doc: Doc) raises -> List[UInt8]:
    var values = List[AnyValue]()
    for value in range(1, 6):
        values.append(any_int(value))
    doc.insert_any(0, values)
    var update = doc.encode_update()
    assert_equal(bytes_payload(update), String(SEED_UPDATE))
    return update^


def _replace(mut doc: Doc, value: Int) raises -> List[UInt8]:
    var edits = List[Edit]()
    edits.append(delete_edit(2, 1))
    edits.append(insert_any_edit(2, any_int(value)))
    return transact(doc, edits)


def _expect_pair(mut left: Doc, mut right: Doc, expected: String) raises:
    assert_equal(left.to_json(), expected)
    assert_equal(right.to_json(), expected)
    # Remote deletions can retain content until GC. Compare visible state,
    # clocks and delete sets independently of the storage representation.
    assert_true(equal_snapshots(snapshot(left), snapshot(right)))


def test_loss_and_duplicate() raises:
    var left = Doc(1, "array", "array")
    var right = Doc(2, "array", "array")
    right.apply_update(_seed(left))
    var change = _replace(left, 7)
    assert_equal(bytes_payload(change), String(REPLACE_UPDATE))
    assert_equal(array_event(left), String(REPLACE_EVENT))
    var link = SimulatedLink(17)
    link.partitioned = True
    link.send(change, to_right=True)
    assert_false(link.deliver(left, right))
    link.drop()
    link.partitioned = False
    assert_equal(right.to_json(), String("[1,2,3,4,5]"))
    reconcile(left, right)
    _expect_pair(left, right, REPLACED)
    var before = right.encode_update()
    link.send(change, to_right=True)
    assert_true(link.deliver(left, right))
    assert_false(link.deliver(left, right))
    assert_true(bytes_equal(before, right.encode_update()))
    _expect_pair(left, right, REPLACED)


def test_delayed_seed() raises:
    var left = Doc(1, "array", "array")
    var right = Doc(2, "array", "array")
    var link = SimulatedLink(1)
    link.send(_seed(left), to_right=True)
    link.send(_replace(left, 7), to_right=True)
    # Seed 1 selects the second packet first. Neither its insertion nor
    # its deletion may become visible until the missing prefix arrives.
    assert_true(link.deliver(left, right))
    assert_equal(right.to_json(), String("[]"))
    assert_equal(right.state(1), 0)
    assert_true(link.deliver(left, right))
    _expect_pair(left, right, REPLACED)


def test_offline_replacements() raises:
    var left = Doc(1, "array", "array")
    var right = Doc(2, "array", "array")
    right.apply_update(_seed(left))
    var link = SimulatedLink(42)
    link.partitioned = True
    link.send(_replace(left, 7), to_right=True)
    var other = _replace(right, 8)
    assert_equal(bytes_payload(other), String(CONCURRENT_UPDATE))
    link.send(other, to_right=False)
    assert_false(link.deliver(left, right))
    link.partitioned = False
    assert_true(link.deliver(left, right))
    assert_true(link.deliver(left, right))
    assert_equal(len(link), 0)
    _expect_pair(left, right, CONCURRENT)


def test_delete_after_restart() raises:
    var left = Doc(1, "array", "array")
    var right = Doc(2, "array", "array")
    var seed = _seed(left)
    right.apply_update(seed)
    var edits = List[Edit]()
    edits.append(delete_edit(2, 1))
    var deletion = transact(right, edits)
    # Simulate reopening each peer from its own history, without accessing
    # the other peer. Durable journal behavior is tested separately.
    var reopened_right = Doc(2, "array", "array")
    reopened_right.apply_update(seed)
    reopened_right.apply_update(deletion)
    var reopened_left = Doc(1, "array", "array")
    reopened_left.apply_update(seed)
    var vector = reopened_left.encode_state_vector()
    assert_true(bytes_equal(vector, reopened_right.encode_state_vector()))
    assert_equal(bytes_payload(reopened_right.encode_diff(vector)), String(DELETE_DIFF))
    reconcile(reopened_left, reopened_right)
    _expect_pair(reopened_left, reopened_right, DELETED)
    var insert = List[Edit]()
    insert.append(insert_any_edit(2, any_int(7)))
    _ = transact(reopened_left, insert)
    reconcile(reopened_left, reopened_right)
    _expect_pair(reopened_left, reopened_right, REPLACED)
    assert_equal(reopened_right.state(1), 6)


def _edit_after_delivery(
    mut doc: Doc, event: Event, txn: Transaction, mut meta: Dict[String, String]
) raises:
    if not txn.local:
        doc.delete(0, 1)


def test_editing_observer() raises:
    var doc = Doc(3, "array", "array")
    var token = doc.observe_edit(_edit_after_delivery)
    var seed = payload_bytes(SEED_UPDATE)
    with assert_raises():
        _ = apply_observed_array_update(doc, seed)
    assert_equal(doc.to_json(), String("[]"))
    assert_equal(doc.state(1), 0)
    doc.unobserve(token)
    assert_equal(apply_observed_array_update(doc, seed), String('[{"insert":[1,2,3,4,5]}]'))


def test_remote_observer() raises:
    var seed = payload_bytes(SEED_UPDATE)
    var change = payload_bytes(REPLACE_UPDATE)
    var doc = Doc(3, "array", "array")
    doc.apply_update(seed)
    assert_equal(array_event(doc), String('[{"insert":[1,2,3,4,5]}]'))
    assert_false(last_transaction(doc).local)
    # Rejected input must not leave a nested event or suppress the next one.
    with assert_raises():
        _ = apply_observed_array_update(doc, List[UInt8]())
    assert_equal(apply_observed_array_update(doc, change), String(REPLACE_EVENT))
    assert_false(last_transaction(doc).local)
    assert_equal(doc.to_json(), String(REPLACED))
    assert_equal(apply_observed_array_update(doc, change), String())
    assert_equal(array_event(doc), String(REPLACE_EVENT))

    var deleted = Doc(4, "array", "array")
    deleted.apply_update(seed)
    var vector = deleted.encode_state_vector()
    var deletion = payload_bytes(DELETE_DIFF)
    assert_equal(apply_observed_array_update(deleted, deletion), String(REMOTE_DELETE))
    assert_true(bytes_equal(deleted.encode_state_vector(), vector))
    assert_equal(deleted.to_json(), String(DELETED))
    assert_equal(apply_observed_array_update(deleted, deletion), String())

    var delayed = Doc(5, "array", "array")
    assert_equal(apply_observed_array_update(delayed, change), String())
    assert_equal(delayed.to_json(), String("[]"))
    assert_equal(apply_observed_array_update(delayed, seed), String(REMOTE_RESOLVED))
    assert_equal(delayed.to_json(), String(REPLACED))
    assert_equal(apply_observed_array_update(delayed, change), String())

    var hidden = Doc(7, "array", "array")
    var tombstone = payload_bytes(HIDDEN_UPDATE)
    assert_equal(apply_observed_array_update(hidden, tombstone), String(HIDDEN_EVENT))
    assert_equal(apply_observed_array_update(hidden, tombstone), String())
    assert_equal(hidden.to_json(), String("[]"))
    var text = Doc(8)
    with assert_raises():
        _ = apply_observed_array_update(text, seed)


def test_concurrent_observers() raises:
    var left = Doc(1, "array", "array")
    var right = Doc(2, "array", "array")
    right.apply_update(_seed(left))
    var seven = _replace(left, 7)
    var eight = _replace(right, 8)
    assert_equal(apply_observed_array_update(left, eight), String(REMOTE_EIGHT))
    assert_equal(apply_observed_array_update(right, seven), String(REMOTE_SEVEN))
    _expect_pair(left, right, CONCURRENT)


def test_reverse_dependencies() raises:
    var first = Doc(13)
    var second = Doc(14)
    first.apply_update(payload_bytes(CHAIN_V1))
    second.apply_update_v2(payload_bytes(CHAIN_V2))
    # Encoding can flush pending blocks. Check immediately after delivery.
    assert_equal(len(first.store.pending), 0)
    assert_equal(len(second.store.pending), 0)
    assert_equal(first.to_string(), "abcdefghijkl")
    assert_equal(second.to_string(), first.to_string())
    assert_true(equal_snapshots(snapshot(first), snapshot(second)))


def main() raises:
    test_reverse_dependencies()
    test_editing_observer()
    test_remote_observer()
    test_concurrent_observers()
    test_loss_and_duplicate()
    test_delayed_seed()
    test_offline_replacements()
    test_delete_after_restart()
    print("simulated sync ok")

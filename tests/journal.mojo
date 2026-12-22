from std.testing import assert_equal, assert_raises, assert_true
from std.sys import argv
from ymo.journal import Journal, Request
from ymo.doc import insert_edit, insert_any_edit, delete_edit, Edit
from tests.fixtures.simulated import RETAINED_REPLACEMENT, TEXT_GAP, TEXT_MISSING
from ymo.any import any_int, bytes_payload, payload_bytes
from ymo.doc import Doc, array_event, last_transaction, snapshot, equal_snapshots, transact
from ymo.simulated import reconcile


def check_replay(mut restored: Doc) raises:
    # The deleted 5 is absent from JSON but part of the full update.
    assert_equal(restored.to_json(), "[9]")
    assert_equal(bytes_payload(restored.encode_update()), String(RETAINED_REPLACEMENT))
    assert_equal(array_event(restored), "")
    var txn = last_transaction(restored)
    assert_equal(len(txn.before_clients), 0)
    assert_equal(len(txn.after_clients), 0)
    assert_equal(len(txn.deletes), 0)
    assert_equal(len(txn.changed), 0)


def interrupted_dependency(db: Journal) raises:
    var source = Doc(7, "data", "array")
    var seed = transact(source, [insert_any_edit(0, any_int(5))])
    var delta = transact(source, [delete_edit(0, 1), insert_any_edit(0, any_int(9))])
    var req = Request(1, 7, 2, "later")
    assert_equal(db.receive(req, 0, "data", "array", delta), 1)
    assert_true(db.is_remote(1, 1))
    with assert_raises():
        _ = db.edit(req, 0, "data", "array", [insert_any_edit(0, any_int(9))])
    with assert_raises():
        _ = db.edit(Request(1, 7, 3, "reuse missing clock"), 1, "data", "array",
                    [insert_any_edit(0, any_int(99))])
    assert_equal(db.head(), 1)
    with assert_raises():
        _ = db.checkpoint(1, 1, "data", "array")
    with assert_raises():
        _ = db.receive(req, 0, "data", "array", seed)
    assert_equal(db.receive(req, 0, "data", "array", delta), 1)
    assert_equal(db.receive(Request(1, 7, 1, "first"), 1, "data", "array", seed), 2)
    var restored = db.restore(1, 1, "data", "array", 2)
    check_replay(restored)
    assert_equal(db.checkpoint(1, 1, "data", "array"), 2)
    # A public restore may silently fall back to the log. Check the cache itself.
    var prefix = Doc(1, "data", "array", gc=False)
    assert_equal(db._load(1, 2, prefix), 2)
    assert_equal(bytes_payload(prefix.encode_update()), String(RETAINED_REPLACEMENT))
    var cached = db.restore(1, 1, "data", "array", 2)
    check_replay(cached)


def merged_gap(db: Journal) raises:
    # Yjs merged the first and third updates from the same writer.
    var gap = payload_bytes(String(TEXT_GAP))
    var req = Request(1, 7, 1, "first and third")
    with assert_raises():
        _ = db.receive(req, 0, "data", "array", gap)
    assert_equal(db.head(), 0)
    assert_equal(db.receive(req, 0, "data", "text", gap), 1)
    assert_equal(db.receive(req, 0, "data", "text", gap), 1)
    var partial = db.restore(1, 8, "data", "text", 1)
    assert_equal(partial.to_string(), "a")
    assert_equal(len(partial.store.pending), 1)
    with assert_raises():
        _ = db.checkpoint(1, 8, "data", "text")
    var missing = payload_bytes(String(TEXT_MISSING))
    assert_equal(db.receive(Request(1, 7, 2, "second"), 1, "data", "text", missing), 2)
    assert_equal(db.checkpoint(1, 8, "data", "text"), 2)
    var cached = db.restore(1, 8, "data", "text", 2)
    var full = db.restore(1, 8, "data", "text", 2, use_checkpoint=False)
    assert_equal(cached.to_string(), "abc")
    assert_equal(full.to_string(), "abc")
    assert_equal(len(cached.store.pending), 0)
    print("PASS merged Yjs update with a missing clock, retry and checkpoint")


def delayed_delete(db: Journal) raises:
    var remote = Doc(8, "data", "array")
    var initial = transact(remote, [insert_any_edit(0, any_int(1))])
    var missing = transact(remote, [insert_any_edit(1, any_int(2))])
    var erase = transact(remote, [delete_edit(1, 1)])
    _ = db.receive(Request(1, 8, 1, "seed"), 0, "data", "array", initial)
    assert_equal(db.checkpoint(1, 1, "data", "array"), 1)
    _ = db.receive(Request(1, 8, 3, "erase"), 1, "data", "array", erase)
    var pending = db.restore(1, 1, "data", "array", 2)
    assert_equal(len(pending.store.pending), 0)
    assert_equal(pending.store.pending_deletes.client_count(), 1)
    with assert_raises():
        _ = db.checkpoint(1, 1, "data", "array")
    with assert_raises():
        _ = db.edit(Request(1, 1, 1, "premature"), 2, "data", "array",
                    [insert_any_edit(0, any_int(3))])
    assert_equal(db.head(), 2)
    _ = db.receive(Request(1, 8, 2, "missing"), 2, "data", "array", missing)
    assert_equal(db.checkpoint(1, 1, "data", "array"), 3)
    var restored = db.restore(1, 1, "data", "array", 3)
    assert_true(equal_snapshots(snapshot(restored), snapshot(remote)))
    assert_equal(restored.to_json(), "[1]")
    assert_equal(restored.store.pending_deletes.client_count(), 0)
    print("PASS pending deletion survives recovery until its insertion arrives")


def peer_admission(db: Journal) raises:
    var text = Doc(3, "data", "text")
    text.insert(0, "hello")
    var first = text.encode_update()
    var clocks = text.encode_state_vector()
    text.insert(5, "!")
    var later = text.encode_diff(clocks)
    var req = Request(1, 3, 1, "bad content")
    # Check a visible text run and a suffix that would only enter pending.
    with assert_raises():
        _ = db.receive(req, 0, "data", "array", first)
    with assert_raises():
        _ = db.receive(req, 0, "data", "array", later)
    with assert_raises():
        _ = db.receive(req, 0, "other", "text", first)
    assert_equal(db.head(), 0)
    assert_equal(db.lookup(req), 0)

    var source = Doc(7, "data", "array")
    var seed = transact(source, [insert_any_edit(0, any_int(5))])
    var peer = Doc(8, "data", "array")
    peer.apply_update(seed)
    var after = transact(peer, [insert_any_edit(1, any_int(9))])
    var before = transact(peer, [insert_any_edit(0, any_int(1))])
    assert_equal(db.receive(Request(1, 8, 1, "after"), 0, "data", "array", after), 1)
    # Actor 8 references 7:0, so a stale actor 7 must not reuse that ID.
    var next = Request(1, 7, 2, "prepend")
    var insert: List[Edit] = [insert_any_edit(0, any_int(99))]
    with assert_raises():
        _ = db.edit(next, 1, "data", "array", insert)
    assert_equal(db.lookup(next), 0)
    assert_equal(db.receive(Request(1, 8, 2, "before"), 1, "data", "array", before), 2)
    assert_equal(db.receive(Request(1, 7, 1, "seed"), 2, "data", "array", seed), 3)
    var restored = db.restore(1, 7, "data", "array", 3)
    assert_equal(restored.to_json(), "[1,5,9]")
    assert_equal(db.edit(next, 3, "data", "array", insert), 4)
    var final = db.restore(1, 7, "data", "array", 4)
    reconcile(final, peer)
    assert_equal(final.to_json(), "[99,1,5,9]")
    assert_equal(peer.to_json(), final.to_json())
    db.audit()


def tail(db: Journal) raises:
    # This peer disconnected before the checkpoint and deleted the first
    # element without changing its own clock. Reconcile after recovery.
    var offline = db.restore(1, 7, "data", "array", 1)
    _ = transact(offline, [delete_edit(0, 1)])
    var cached = db.restore(1, 1, "data", "array", 3)
    var full = db.restore(1, 1, "data", "array", 3, use_checkpoint=False)
    assert_true(equal_snapshots(snapshot(cached), snapshot(full)))
    assert_equal(cached.to_json(), "[1,2,7,4,5,6]")
    assert_equal(cached.to_json(), full.to_json())
    reconcile(cached, offline)
    assert_equal(cached.to_json(), "[2,7,4,5,6]")
    assert_equal(cached.to_json(), offline.to_json())
    reconcile(full, offline)
    assert_true(equal_snapshots(snapshot(cached), snapshot(full)))
    _ = transact(cached, [insert_any_edit(0, any_int(11))])
    reconcile(cached, offline)
    assert_equal(offline.to_json(), "[11,2,7,4,5,6]")
    assert_equal(db.lookup(Request(1, 2, 1, "replace 3 with 7")), 2)



def mixed_history(db: Journal) raises:
    # Global commit order, per-stream roots, independent request identities.
    var number = Request(1, 7, 1, "start")
    var label = Request(2, 7, 1, "start")
    var first: List[Edit] = [insert_any_edit(0, any_int(5))]
    var title: List[Edit] = [insert_edit(0, "ab")]
    assert_equal(db.edit_receipt(number, "values", "array", first), 0)
    assert_equal(db.head(), 0)
    assert_equal(db.edit(number, 0, "values", "array", first), 1)
    var base = db.prefix(1)
    assert_equal(db.checkpoint(2, 7, "label", "text"), 1)
    assert_equal(db.edit(label, 1, "label", "text", title), 2)
    assert_equal(db.edit_receipt(number, "values", "array", first), 1)
    assert_equal(db.edit_receipt(label, "label", "text", title), 2)
    with assert_raises():
        _ = db.edit_receipt(label, "label", "text", [insert_edit(0, "cd")])
    with assert_raises():
        _ = db.edit_receipt(label, "values", "array", first)
    assert_equal(db.checkpoint(1, 7, "values", "array"), 2)
    assert_equal(db.edit(Request(1, 8, 1, "start"), 2, "values", "array",
                         [insert_any_edit(1, any_int(9))]), 3)
    assert_equal(db.edit(Request(2, 8, 1, "start"), 3, "label", "text",
                         [delete_edit(0, 1), insert_edit(0, "x")]), 4)
    assert_equal(db.checkpoint(2, 7, "label", "text"), 4)
    assert_equal(db.edit(Request(2, 7, 2, "suffix"), 4, "label", "text",
                         [insert_edit(2, "!")]), 5)
    assert_equal(db.prefix(1), base)
    assert_equal(db.head(), 5)
    for rev in range(6):
        var expected_values = ["[]", "[5]", "[5]", "[5,9]", "[5,9]", "[5,9]"]
        var expected_labels = ["", "", "ab", "ab", "xb", "xb!"]
        for cached in [False, True]:
            var values = db.restore(1, 7, "values", "array", rev, use_checkpoint=cached)
            var text = db.restore(2, 7, "label", "text", rev, use_checkpoint=cached)
            assert_equal(values.to_json(), expected_values[rev])
            assert_equal(text.to_string(), expected_labels[rev])
    assert_equal(db.edit(label, 1, "label", "text", title), 2)
    assert_equal(db.head(), 5)
    print("PASS two interleaved streams, six revisions, full and cached recovery")


def rolling(db: Journal) raises:
    # Advance an old checkpoint repeatedly, keeping an offline peer on the
    # seed. Compare each generation with an independent full-history reader.
    var seed: List[Edit] = [insert_any_edit(0, any_int(1)), insert_any_edit(1, any_int(2))]
    _ = db.edit(Request(1, 1, 1, "seed"), 0, "data", "array", seed)
    var offline = db.restore(1, 9, "data", "array", 1)
    var delayed = transact(offline, [delete_edit(0, 1)])
    for i in range(1, 65):
        var change: List[Edit] = [delete_edit(1, 1), insert_any_edit(1, any_int(i))]
        var req = Request(1, 2 + (i % 2), i, "change")
        assert_equal(db.edit(req, i, "data", "array", change), i + 1)
        if i % 4:
            continue
        assert_equal(db.checkpoint(1, 1, "data", "array"), i + 1)
        var cached = db.restore(1, 1, "data", "array", i + 1)
        var full = db.restore(1, 1, "data", "array", i + 1, use_checkpoint=False)
        assert_true(equal_snapshots(snapshot(cached), snapshot(full)))
        assert_equal(cached.to_json(), String("[1,", i, "]"))
        assert_equal(cached.to_json(), full.to_json())
        cached.apply_update(delayed)
        full.apply_update(delayed)
        assert_equal(cached.to_json(), String("[", i, "]"))
        assert_equal(cached.to_json(), full.to_json())
        var next: List[Edit] = [insert_any_edit(0, any_int(0))]
        assert_equal(transact(cached, next), transact(full, next))
        assert_equal(db.edit(req, i, "data", "array", change), i + 1)
    assert_equal(db.head(), 65)
    assert_equal(db.restore(1, 1, "data", "array", 5).to_json(), "[1,4]")
    print("PASS 16 checkpoint generations, delayed delete, next update and retry")


def competing_writer(db: Journal, actor: Int) raises:
    # Give all four processes the same first base, even on a serial runner.
    # Prepending is intentional here. Only retry intents that are still
    # valid on the new document, never an arbitrary positional edit.
    var base = 1
    var retries = 0
    for command in range(1, 9):
        var req = Request(1, actor, command, "prepend")
        var edits: List[Edit] = [insert_any_edit(0, any_int(actor * 100 + command))]
        while True:
            var revision: Int
            try:
                revision = db.edit(req, base, "data", "array", edits)
            except:
                var latest = db.head()
                if latest <= base or latest > 33 or db.lookup(req):
                    raise Error("unexpected failure while contending for the journal")
                base = latest
                retries += 1
                continue
            assert_equal(revision, base + 1)
            assert_equal(db.edit(req, 1, "data", "array", edits), revision)
            base = revision
            break
        if command % 3 == 0:
            assert_true(db.checkpoint(1, actor, "data", "array") >= base)
    print("writer", actor, "stale retries", retries)


def check_competition(db: Journal) raises:
    db.audit()
    assert_equal(db.head(), 33)
    var cached = db.restore(1, 9, "data", "array", 33)
    var full = db.restore(1, 9, "data", "array", 33, use_checkpoint=False)
    assert_true(equal_snapshots(snapshot(cached), snapshot(full)))
    assert_equal(cached.to_json(), full.to_json())
    assert_equal(full.any_length(), 37)
    # Each receipt must point to precisely one visible insertion, in
    # reverse global commit order. Every actor must retain its own order.
    for actor in range(2, 6):
        var previous = 1
        for command in range(1, 9):
            var req = Request(1, actor, command, "prepend")
            var revision = db.lookup(req)
            assert_true(previous < revision and revision <= 33)
            assert_equal(full.get_any(33 - revision).number, actor * 100 + command)
            previous = revision
    for i in range(5):
        assert_equal(full.get_any(32 + i).number, i + 1)
    print("PASS four writers, 32 distinct receipts, stale retries and racing checkpoints")


def main() raises:
    var args = argv()
    if args[2] == "foreign":
        with assert_raises():
            _ = Journal(args[1])
        return
    if args[2] == "memory":
        with assert_raises():
            _ = Journal(":memory:")
        with assert_raises():
            _ = Journal(args[1], expected=5)
        return
    var db = Journal(args[1])
    assert_true(db.identity() > 0)
    assert_equal(Journal(args[1], expected=db.identity()).identity(), db.identity())
    if args[2] == "writer":
        competing_writer(db, Int(args[3]))
        return
    if args[2] == "competition":
        check_competition(db)
        return
    if args[2] == "rolling":
        rolling(db)
        return
    if args[2] == "mixed":
        mixed_history(db)
        return
    if args[2] == "checkpoint":
        assert_equal(db.checkpoint(1, 1, "data", "array"), db.head())
        return
    if args[2] == "append":
        assert_equal(db.edit(Request(1, 1, 3, "append"), 2, "data", "array", [
            insert_any_edit(5, any_int(6))
        ]), 3)
        return
    if args[2] == "tail":
        tail(db)
        return
    if args[2] == "admission":
        peer_admission(db)
        return
    if args[2] == "late-delete":
        delayed_delete(db)
        return
    if args[2] == "merged-gap":
        merged_gap(db)
        return
    if args[2] == "pending":
        interrupted_dependency(db)
        return
    if args[2] == "invalid":
        with assert_raises():
            _ = db.head()
        var known = Request(1, 2, 1, "replace 3 with 7")
        with assert_raises():
            _ = db.lookup(known)
        with assert_raises():
            _ = db.edit(known, 1, "data", "array", [delete_edit(2, 1)])
        return
    if args[2] == "corrupt-prefix":
        with assert_raises():
            db.audit()
        with assert_raises():
            _ = db.restore(1, 1, "data", "array", 3, use_checkpoint=False)
        return
    if args[2] != "damaged":
        db.audit()
    var seed = Request(1, 1, 1, "seed")
    var change = Request(1, 2, 1, "replace 3 with 7")
    var edits = List[Edit]()
    for i in range(5):
        edits.append(insert_any_edit(i, any_int(i+1)))
    if args[2] == "seed":
        assert_equal(db.edit(seed, 0, "data", "array", edits), 1)
        with assert_raises():
            _ = db.edit(change, 1, "data", "array", [
                delete_edit(2,1), insert_any_edit(99,any_int(7))
            ])
        assert_equal(db.head(), 1)
        return
    if args[2] == "damaged":
        with assert_raises():
            _ = db.restore(1, 1, "data", "array", 2)
        return
    if args[2] == "blocked":
        with assert_raises():
            _ = db.edit(change, 1, "data", "array", [delete_edit(2,1)])
        assert_equal(db.head(), 1)
        assert_equal(db.lookup(change), 0)
        return
    if args[2] == "before":
        assert_equal(db.head(), 1)
        assert_equal(db.lookup(change), 0)
    if args[2] == "after":
        assert_equal(db.head(), 2)
        assert_equal(db.lookup(change), 2)
    var original = db.restore(1, 2, "data", "array", 1)
    assert_equal(original.get_any(2).number, 3)
    var replace: List[Edit] = [delete_edit(2,1), insert_any_edit(2,any_int(7))]
    assert_equal(db.edit(change, 1, "data", "array", replace), 2)
    assert_equal(db.edit(change, 1, "data", "array", replace), 2)
    with assert_raises():
        _ = db.lookup(Request(1, 2, 1, "different"))
    with assert_raises():
        _ = db.edit(Request(1, 3, 1, "stale"), 1, "data", "array", replace)
    assert_true(not db.is_remote(2, 1))
    with assert_raises():
        _ = db.edit(change, 1, "data", "array", [delete_edit(2,1)])
    with assert_raises():
        _ = db.receive(change, 1, "data", "array", db.read(2, 1))
    with assert_raises():
        _ = db.restore(1, 1, "other", "array", 2)
    with assert_raises():
        _ = db.restore(1, 1, "data", "text", 2)
    var current = db.restore(1, 1, "data", "array", db.head())
    assert_equal(current.get_any(2).number, 7)
    assert_equal(current.any_length(), 5)
    assert_equal(db.head(), 2)
    print("recovered", current.to_json())

"""Two trusted, journaled test peers with a fixed exchange order."""

from std.ffi import external_call
from std.sys import argv
from std.testing import assert_equal, assert_true
from tests.fixtures.simulated import DELETE_DIFF, DELETED, REPLACED, SEED_UPDATE
from ymo.any import any_int, bytes_payload
from ymo.binary import bytes_equal
from ymo.doc import Doc, Edit, delete_edit, insert_any_edit
from ymo.journal import Journal, Request
from ymo.doc import decode_snapshot, encode_snapshot, equal_snapshots, snapshot

comptime SERVER = "server"
comptime CLIENT = "client"
comptime CUT = "cut"
comptime RESUME = "resume"
comptime RETRY = "retry"
comptime STREAM = 1
comptime SERVER_ID = 1
comptime CLIENT_ID = 2
comptime ROOT = "array"
comptime KIND = "array"
comptime MAX_FRAME = 4096
comptime TRUNCATED = -2
comptime INVALID_SIZE = -3


struct Channel:
    var fd: Int32
    var server: Bool

    def __init__(out self, listener: Int32) raises:
        var fd = external_call["local_open", Int32](listener)
        if fd < 0:
            raise Error("cannot open private socket")
        self.fd = fd
        self.server = listener >= 0

    def __deinit__(deinit self):
        _ = external_call["close", Int32](self.fd)

    def send(self, data: List[UInt8]) raises:
        if len(data) == 0 or len(data) > MAX_FRAME:
            raise Error("frame outside trial bounds")
        if not external_call["local_send", Int32](self.fd, data.unsafe_ptr(), len(data)):
            raise Error("frame write failed")

    def read(self, mut data: List[UInt8]) -> Int:
        data.resize(MAX_FRAME, 0)
        return external_call["local_receive", Int](self.fd, data.unsafe_ptr(), len(data))

    def exchange(self, outgoing: List[UInt8]) raises -> List[UInt8]:
        # Use complementary ordering to avoid blocking two simultaneous writers.
        if self.server:
            self.send(outgoing)
        var data = List[UInt8]()
        var count = self.read(data)
        if count < 1:
            raise Error("incomplete or invalid frame")
        data.resize(count, 0)
        if not self.server:
            self.send(outgoing)
        return data^

    def interrupt(self, update: List[UInt8]) raises:
        assert_true(len(update) > 1)
        assert_true(Bool(external_call["local_interrupt", Int32](
            self.fd, UInt32(len(update)), update.unsafe_ptr()
        )))


# Fixed identities belong to this one scripted document, across all launches.
def seed() -> Request:
    return Request(STREAM, SERVER_ID, 1, "seed [1,2,3,4,5]")


def deletion() -> Request:
    return Request(STREAM, CLIENT_ID, 1, "delete index 2")


def insertion() -> Request:
    return Request(STREAM, SERVER_ID, 2, "insert 7 at index 2")


def restore(db: Journal, channel: Channel, seq: Int) raises -> Doc:
    var actor = SERVER_ID if channel.server else CLIENT_ID
    return db.restore(STREAM, actor, ROOT, KIND, seq)


def compare(channel: Channel, doc: Doc) raises:
    var peer = channel.exchange(encode_snapshot(snapshot(doc)))
    assert_true(equal_snapshots(snapshot(doc), decode_snapshot(peer)))


def reconcile(channel: Channel, db: Journal, req: Request, seq: Int) raises -> Doc:
    # Exactly one original edit per round. The fixed script supplies its
    # identity independently of the untrusted contents of the payload.
    var origin = channel.server == (req.actor == SERVER_ID)
    assert_equal(db.head(), seq if origin else seq - 1)
    var doc = restore(db, channel, db.head())
    var local = doc.encode_state_vector()
    var remote = channel.exchange(local)
    if req.actor == CLIENT_ID:
        assert_true(bytes_equal(local, remote))
    var outgoing = doc.encode_diff(remote)
    var incoming = channel.exchange(outgoing)
    if origin:
        # The reverse diff may repeat a delete set. It must add no state.
        var before = snapshot(doc)
        doc.apply_update(incoming)
        assert_true(equal_snapshots(before, snapshot(doc)))
    else:
        assert_equal(db.receive(req, seq - 1, ROOT, KIND, incoming), seq)
        assert_true(bytes_equal(db.read(seq, STREAM), incoming))
    assert_equal(db.head(), seq)
    var committed = restore(db, channel, seq)
    compare(channel, committed)
    return committed^


def cut(channel: Channel, db: Journal) raises:
    assert_equal(db.head(), 0)
    if channel.server:
        var edits = List[Edit]()
        for i in range(5):
            edits.append(insert_any_edit(i, any_int(i + 1)))
        assert_equal(db.edit(seed(), 0, ROOT, KIND, edits), 1)
    var doc = reconcile(channel, db, seed(), 1)
    assert_equal(bytes_payload(doc.encode_update()), String(SEED_UPDATE))
    if channel.server:
        var partial = List[UInt8]()
        assert_equal(channel.read(partial), TRUNCATED)
        assert_equal(db.lookup(deletion()), 0)
        assert_equal(db.head(), 1)
    else:
        assert_equal(db.edit(deletion(), 1, ROOT, KIND, [delete_edit(2, 1)]), 2)
        channel.interrupt(db.read(2, STREAM))


def resume(channel: Channel, db: Journal) raises:
    var recovered = restore(db, channel, db.head())
    if channel.server:
        assert_equal(recovered.to_json(), "[1,2,3,4,5]")
        assert_equal(db.lookup(deletion()), 0)
    else:
        assert_equal(recovered.to_json(), String(DELETED))
        assert_equal(db.lookup(deletion()), 2)
    var removed = reconcile(channel, db, deletion(), 2)
    assert_equal(bytes_payload(db.read(2, STREAM)), String(DELETE_DIFF))
    assert_equal(removed.to_json(), String(DELETED))
    if channel.server:
        assert_equal(db.edit(insertion(), 2, ROOT, KIND, [insert_any_edit(2, any_int(7))]), 3)
    var result = reconcile(channel, db, insertion(), 3)
    assert_equal(result.to_json(), String(REPLACED))
    if channel.server:
        # The receiver must reject this header without waiting for a body.
        assert_true(Bool(external_call["local_header", Int32](
            channel.fd, UInt32(MAX_FRAME + 1)
        )))
    else:
        var partial = List[UInt8]()
        assert_equal(channel.read(partial), INVALID_SIZE)


def retry(channel: Channel, db: Journal) raises:
    assert_equal(db.head(), 3)
    assert_equal(db.lookup(seed()), 1)
    assert_equal(db.lookup(deletion()), 2)
    assert_equal(db.lookup(insertion()), 3)
    assert_equal(db.is_remote(1, STREAM), not channel.server)
    assert_equal(db.is_remote(2, STREAM), channel.server)
    assert_equal(db.is_remote(3, STREAM), not channel.server)
    var doc = restore(db, channel, 3)
    assert_equal(doc.to_json(), String(REPLACED))
    assert_equal(doc.state(SERVER_ID), 6)
    # Reissue each last local edit with its original identity and stale base.
    # Regenerate its original wire diff, which may also include prior deletes.
    if channel.server:
        assert_equal(db.edit(insertion(), 2, ROOT, KIND, [insert_any_edit(2, any_int(7))]), 3)
        var base = restore(db, channel, 2)
        var incoming = channel.exchange(doc.encode_diff(base.encode_state_vector()))
        assert_true(bytes_equal(incoming, db.read(2, STREAM)))
        assert_equal(db.receive(deletion(), 1, ROOT, KIND, incoming), 2)
    else:
        assert_equal(db.edit(deletion(), 1, ROOT, KIND, [delete_edit(2, 1)]), 2)
        var incoming = channel.exchange(db.read(2, STREAM))
        assert_true(bytes_equal(incoming, db.read(3, STREAM)))
        assert_equal(db.receive(insertion(), 2, ROOT, KIND, incoming), 3)
    assert_equal(db.head(), 3)
    var restored = restore(db, channel, 3)
    assert_equal(restored.to_json(), String(REPLACED))
    compare(channel, restored)


def main() raises:
    var args = argv()
    if len(args) != 3 or (args[1] != SERVER and args[1] != CLIENT):
        raise Error("expected role and phase")
    var server = args[1] == SERVER
    var listener = external_call["local_start", Int32](Int32(server))
    if server and listener < 0:
        raise Error("cannot bind private socket")
    var db = Journal(args[1] + ".db")
    db.audit()
    var channel = Channel(listener)
    if args[2] == CUT:
        cut(channel, db)
    elif args[2] == RESUME:
        resume(channel, db)
    elif args[2] == RETRY:
        retry(channel, db)
    else:
        raise Error("unknown trial phase")
    if server:
        _ = external_call["close", Int32](listener)
    db.audit()
    var doc = restore(db, channel, db.head())
    print(args[1], args[2], "head", db.head(), doc.to_json(), "clock", doc.state(SERVER_ID))

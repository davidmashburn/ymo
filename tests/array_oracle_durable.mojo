"""Opt in with node tests/fixtures/array_oracle.cjs [seed] [cases] --durable."""

from std.sys import argv
from std.testing import assert_equal, assert_true
from array_oracle import LEFT, RIGHT, SEED, SYNC, parse_edits, record, sync_updates
from ymo.any import payload_bytes
from ymo.doc import Doc, array_event, equal_snapshots, snapshot
from ymo.journal import Journal, Request
from ymo.observed import apply_observed_array_update


comptime ROOT = "array"
comptime STREAM = 1
# Identity of the transcript importer, separate from both local editors.
comptime YJS_FEED = 3


struct Replica:
    var path: String
    var client: Int
    var doc: Doc

    def __init__(out self, prefix: String, client: Int) raises:
        self.path = String(prefix, "-", client, ".db")
        self.client = client
        self.doc = Doc(client, ROOT, ROOT)

    @no_inline
    def commit(self, command: String, packet: String = "") raises -> List[UInt8]:
        var db = Journal(self.path)
        var base = db.head()
        var seq: Int
        if packet:
            # Seed and sync packets are original Yjs wire bytes. Checkpoint
            # these boundaries so the following local edits exercise the tail.
            var req = Request(STREAM, YJS_FEED, base + 1, command)
            seq = db.receive(req, base, ROOT, ROOT, payload_bytes(packet))
            assert_equal(db.checkpoint(STREAM, self.client, ROOT, ROOT), seq)
        else:
            var req = Request(STREAM, self.client, base + 1, command)
            seq = db.edit(req, base, ROOT, ROOT, parse_edits(command))
        assert_equal(seq, base + 1)
        return db.read(seq, STREAM)

    @no_inline
    def reopen(mut self) raises:
        # The writer has closed. The next operation uses the recovered copy.
        var db = Journal(self.path)
        var restored = db.restore(STREAM, self.client, ROOT, ROOT, db.head())
        assert_equal(array_event(restored), "")
        assert_equal(restored.to_json(), self.doc.to_json())
        assert_true(equal_snapshots(snapshot(restored), snapshot(self.doc)))
        self.doc = restored^

    def change(mut self, command: String, packet: String = "") raises -> String:
        var update = self.commit(command, packet)
        assert_true(Bool(apply_observed_array_update(self.doc, update)))
        var observed = record(self.doc, update)
        self.reopen()
        return observed


def main() raises:
    var args = argv()
    var transcript: String
    with open(args[1], "r") as source:
        transcript = source.read()
    var left = Replica("", 1)
    var right = Replica("", 2)
    var rows = transcript.split("\n")
    var replay = String()
    for i in range(len(rows)):
        var row = String(rows[i])
        var fields = row.split("|")
        var command = String(fields[0])
        var expected = String(fields[1])
        var op = String(command.split(" ")[0])
        if op == SEED:
            replay = String()
        replay += String(command, "\n")
        try:
            var got: String
            if op == SEED:
                var prefix = String(args[2], "/", i)
                left = Replica(prefix, 1)
                right = Replica(prefix, 2)
                var packet = String(expected.split(" ")[0])
                got = left.change(command, packet)
                assert_equal(right.change(command, packet), expected)
            elif op == SYNC:
                var a = left.commit(command, String(fields[2]))
                var b = right.commit(command, String(fields[3]))
                got = sync_updates(left.doc, right.doc, a, b)
                left.reopen()
                right.reopen()
            elif op == LEFT:
                got = left.change(command)
            elif op == RIGHT:
                got = right.change(command)
            else:
                raise Error("unknown array oracle operation")
            assert_equal(got, expected)
        except e:
            raise Error(String("durable row ", i + 1, "\n", replay, e))

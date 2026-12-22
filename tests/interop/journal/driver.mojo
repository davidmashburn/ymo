from std.sys import argv
from std.testing import assert_equal, assert_raises
from ymo.doc import Doc, insert_edit, delete_edit
from ymo.journal import Journal, Request
from tests.interop.driver import from_hex, to_hex

comptime LOCAL = "local"
comptime REMOTE = "remote"
comptime RECOVER = "recover"

def main() raises:
    var args = argv()
    var db = Journal(args[1])
    var mode = args[2]
    if mode == LOCAL:
        assert_equal(db.edit(Request(1, 41, 1, "seed"), 0, "text", "text", [insert_edit(0, "abcd")]), 1)
        assert_equal(db.edit(Request(1, 41, 2, "delete"), 1, "text", "text", [delete_edit(1, 2)]), 2)
        assert_equal(db.checkpoint(1, 99, "text", "text"), 2)
    elif mode == REMOTE:
        assert_equal(db.receive(Request(1, 88, 2, "suffix first"), 0, "text", "text", from_hex(args[4])), 1)
        assert_equal(db.receive(Request(1, 88, 3, "delete second"), 1, "text", "text", from_hex(args[5])), 2)
        var partial = db.restore(1, 99, "text", "text", 2)
        assert_equal(partial.to_string(), "")
        with assert_raises():
            _ = db.checkpoint(1, 99, "text", "text")
        assert_equal(db.receive(Request(1, 88, 1, "dependency last"), 2, "text", "text", from_hex(args[3])), 3)
        assert_equal(db.checkpoint(1, 99, "text", "text"), 3)
    elif mode == RECOVER:
        db.audit()
        var head = db.head()
        var cached = db.restore(1, 99, "text", "text", head)
        var full = db.restore(1, 99, "text", "text", head, use_checkpoint=False)
        var prefix = Doc(99, "text", "text", gc=False)
        assert_equal(db._load(1, head, prefix), head)
        assert_equal(prefix.encode_update(), full.encode_update())
        assert_equal(cached.encode_update(), full.encode_update())
        assert_equal(cached.to_string(), args[3])
        for seq in range(1, head + 1):
            print(to_hex(db.read(seq, 1)))
        print(to_hex(cached.encode_update()))
        print(to_hex(cached.encode_state_vector()))
        assert_equal(db.edit(Request(1, 99, 1, "next edit"), head, "text", "text", [insert_edit(2, "!")]), head + 1)
        var after = db.restore(1, 99, "text", "text", head + 1)
        var after_full = db.restore(1, 99, "text", "text", head + 1, use_checkpoint=False)
        assert_equal(after.encode_update(), after_full.encode_update())
        assert_equal(after.to_string(), args[3] + "!")
        print(to_hex(db.read(head + 1, 1)))
        print(to_hex(after.encode_update()))
        print(to_hex(after.encode_state_vector()))
    else:
        raise Error("unknown mode")

"""Time a short deterministic edit history and a deliberately lagging reader."""

from std.sys import argv
from std.testing import assert_equal
from std.time import perf_counter_ns
from ymo.journal import Journal, Request
from ymo.doc import insert_any_edit, delete_edit, Edit, Doc
from ymo.any import any_int


def now() -> Int:
    return Int(perf_counter_ns())


def report(name: String, var samples: List[Int]):
    for i in range(1, len(samples)):
        var value = samples[i]
        var j = i
        while j > 0 and samples[j - 1] > value:
            samples[j] = samples[j - 1]
            j -= 1
        samples[j] = value
    print(name, "n", len(samples), "us p50", samples[len(samples)//2]//1000,
          "p95", samples[len(samples)*95//100]//1000, "max", samples[len(samples) - 1]//1000)


def restart(path: String, cached: Bool, revision: Int) raises -> Int:
    var start = now()
    var db = Journal(path)
    db.audit()
    var current = db.restore(1, 1, "data", "array", revision, use_checkpoint=cached)
    var elapsed = now() - start
    assert_equal(current.to_json(), "[1,2,3,4,5]")
    return elapsed


def reopens(path: String, revision: Int, cached: Bool) raises:
    var samples = List[Int]()
    for _ in range(21):
        samples.append(restart(path, cached, revision))
    report("reopen cached" if cached else "reopen full", samples^)


def main() raises:
    var args = argv()
    var path = args[1]
    var db = Journal(path)
    var seed = List[Edit]()
    for value in range(1, 6):
        seed.append(insert_any_edit(value - 1, any_int(value)))
    assert_equal(db.edit(Request(1, 1, 1, "seed"), 0, "data", "array", seed), 1)
    var observer = Doc(9, "data", "array")
    observer.apply_update(db.read(1, 1))
    var cursor = 1
    var writes = List[Int]()
    var reads = List[Int]()
    var checkpoints = List[Int]()
    var growth = args[2] == "growth"
    var cached = growth or args[2] == "cached"
    var end = 1024 if growth else 128
    for i in range(1, end + 1):
        var value = 7 if i % 2 else 3
        var edits: List[Edit] = [delete_edit(2, 1), insert_any_edit(2, any_int(value))]
        var req = Request(1, 2, i, String("set:2:", value))
        var start = now()
        var seq = db.edit(req, i, "data", "array", edits)
        writes.append(now() - start)
        assert_equal(seq, i + 1)
        if i % 8 == 0:
            assert_equal(seq - cursor, 8)
            start = now()
            while cursor < seq:
                observer.apply_update(db.read(cursor + 1, 1))
                cursor += 1
            reads.append(now() - start)
            assert_equal(observer.to_json(), "[1,2,3,4,5]")
        if cached and i % 32 == 24:
            start = now()
            assert_equal(db.checkpoint(1, 2, "data", "array"), seq)
            checkpoints.append(now() - start)
        if i == end or (growth and (i == 128 or i == 256 or i == 512)):
            print("through", seq, "records")
            report("edit incl staging", writes^)
            report("reader lag 8 to 0", reads^)
            if checkpoints:
                report("checkpoint", checkpoints^)
            writes = List[Int]()
            reads = List[Int]()
            checkpoints = List[Int]()
            if growth:
                # Same file, same prefix. Leave eight rows after the cache.
                reopens(path, seq, False)
            reopens(path, seq, cached)

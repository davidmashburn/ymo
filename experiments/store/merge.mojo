"""Measure compaction separately from building a batch of single-unit edits."""

from std.time import perf_counter_ns
from std.testing import assert_equal
from ymo.store import Store


def main() raises:
    for size in range(3):
        var count = 64 << size
        for trial in range(5):
            var store = Store(7, "data")
            store.defer_merge = True
            var start = Int(perf_counter_ns())
            for i in range(count):
                store.local_insert(i, "x")
            var ready = Int(perf_counter_ns())
            assert_equal(len(store.blocks[0]), count)
            var capacity = store.blocks[0].capacity()
            store.defer_merge = False
            var before = Int(perf_counter_ns())
            store._merge_pass()
            var after = Int(perf_counter_ns())
            assert_equal(len(store.blocks[0]), 1)
            assert_equal(store.state(7), count)
            assert_equal(store.to_string(), "x" * count)
            print(count, trial, "insert_ns", ready - start, "merge_ns", after - before,
                  "capacity", capacity, store.blocks[0].capacity())

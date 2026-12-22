# Store compaction

Run `pixi run mojo run -O1 -I . experiments/store/merge.mojo` from the
repository root. Each trial builds a fresh single-client text store with
merging deferred. The timer separates single-character insertions from the
merge pass. The program checks the number of blocks, client clock and text.

## Local comparison

On macOS arm64 with Mojo 1.2.0 (2016d0cd), the baseline at `10d4df1`
aborted in string allocation during the 128-item workload. The in-place
implementation at `c94ed40` completed all five trials at each of 64, 128
and 256 items. The median merge time at 256 items was 135 µs. The failure
does not establish the allocator's underlying cause.

For a smaller matched comparison, change `64 << size` to `8 << size` in
a temporary copy of the driver. Compile the same driver with `-O1` against
each source directory separately. These are medians of five trials with
32 items. Timer resolution and machine load limit the precision.

| Version | Insert | Compact | List capacity before / after |
| --- | ---: | ---: | ---: |
| `10d4df1` | 29 µs | 24 µs | 32 / 1 |
| `c94ed40` | 31 µs | 2 µs | 32 / 32 |

For 32 mergeable items, both loops make 31 successful comparisons and
look up the far neighbor by ID 30 times. The old loop fetched 92 blocks
by value and built 31 replacement lists with 496 survivor appends. The
new loop borrows the pair for comparison, moves the right block out and
borrows the survivor after removal. It has no replacement lists or
survivor appends. These counts follow from the loop bounds. They do not
measure allocator calls or optimized machine-level copies. Removing an
interior item can still shift a suffix, and retaining capacity trades
memory for reuse.

[The regression suite](../../tests/store_compaction.mojo) forces list
growth and removal, checks a cross-client neighbor's causal origin and
compares v1 and v2 replay under missing prefixes, duplicate packets,
early deletion and concurrent UTF-16 surrogate splits. It checks visible
text, snapshot clocks and delete ranges, and both pending queues.

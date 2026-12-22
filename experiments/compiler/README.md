# Mojo compiler checks

Run `pixi run sh experiments/compiler/run.sh` for the locked compiler.
For another installation, activate its environment and run the same
script by path. It builds each example separately with `mojo build -O0`.
The output gives the build ID, host, exit codes, first diagnostic and
program output. Invalid references and the omitted case are compile-only.
The script checks the expected borrow diagnostics and successful runtime
results. Unavailable experimental syntax is advisory.

## Observations on macOS arm64, December 22, 2026

| Probe | 1.1.0 (8189361e) | 1.2.0 (2016d0cd) | 1.4.0.dev2026122109 (a3f19d97) |
| --- | --- | --- | --- |
| Enum and scalar union | Both fail at declaration | Both fail at declaration | Both run, all four tags round-trip |
| Omit the missing-value case | Declaration rejected | Declaration rejected | Build succeeds with a non-exhaustive match warning |
| End a borrow before growth and removal | Prints 2 3 | Prints 2 3 | Prints 2 3 |
| Read a borrowed element after append or pop | Both rejected | Both rejected | Both rejected |
| Disjoint / overlapping mutable arguments | Prints 2 3 / rejected | Prints 2 3 / rejected | Prints 2 3 / rejected |
| Move a callback owner with state and a thin function pointer | 42 then released once | Same | Same |
| Unused async declaration / async main | Accepted / rejected | Experimental warning / rejected | Both rejected at declaration |

Successful builds and runs exited 0. Rejected builds exited 1. The stable
compilers diagnosed a file-scope expression for the union and rejected the
async entry point's signature. No probe demonstrated cancellable suspension.
The callback check covers explicit state ownership. It does not establish
support for arbitrary escaping closures.

## Scalar codec trial

In a shell with the tested nightly and Python 3, run
`python3 experiments/compiler/scalar_trial.py`. The script copies the
package to a temporary directory and checks its replacement sites before
changing the scalar paths of the real Any reader and writer. The union
maps null, undefined and both booleans to explicit lib0 tags. It converts
back to the same public `AnyValue` and leaves other payloads untouched.
The targeted build uses `-O1` and the repository's native test runner.
The [golden fixtures](../../tests/any_contract.mojo) also run on stable
and are independently checked by `pixi run interop` with Yjs 13.6.33.

Keep the shipped representation until supported compilers can run this
trial. Widening it would also require measuring numeric bit preservation,
recursive value ownership and memory use. The declaration probes alone
cannot establish those properties.

On the tested nightly the isolated union passed `any_contract`, `any_numeric`,
`binary`, `delete_set` and `text`. The unmodified package passed the six
focused suites `store_compaction`, `formula_collaboration`, `any_contract`,
`binary`, `delete_set` and `undo_scope` on both 1.1.0 and nightly.
An external consumer compiled against a 1.2.0 precompiled package and
exchanged v2 and v1 updates without the source directory on its import path.

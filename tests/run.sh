#!/bin/sh
set -eu

# Compiling the CRDT once per suite is expensive. Keep each test executable
# standalone, and import a temporary copy with a non-entry-point function for
# the combined native build. Mojo disallows a package member named main.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/suites"
runner="$work/runner.mojo"
body="$work/body"
printf '\ndef main() raises:\n    var failures = 0\n' > "$body"
if [ "$#" -eq 0 ]; then
    # Transcript drivers and SQLite programs have their own harnesses.
    for path in tests/*.mojo; do
        case "$path" in
            tests/array_oracle.mojo|tests/array_oracle_durable.mojo|tests/journal.mojo|tests/journal_perf.mojo) continue ;;
        esac
        set -- "$@" "$path"
    done
fi
for path do
    name=$(basename "$path" .mojo)
    sed 's/^def main()/def run_suite()/' "$path" > "$work/suites/$name.mojo"
    printf 'from suites.%s import run_suite as test_%s\n' "$name" "$name" >> "$runner"
    cat >> "$body" <<END
    try:
        test_$name()
        print("PASS $name")
    except e:
        print("FAIL $name", String(e))
        failures += 1
END
done
cat "$body" >> "$runner"
printf '    if failures:\n        raise Error("one or more suites failed")\n' >> "$runner"
mojo build -O1 -I . -I "$work" "$runner" -o "$work/test"
# Keep the binary fixture streams out of the ordinary test report. Capture
# the program exit status independently of the output filter.
rc=0
"$work/test" > "$work/results" || rc=$?
awk '$1 != "typed-wire" && $1 != "xml-wire"' "$work/results"
if [ "$rc" -ne 0 ]; then
    exit "$rc"
fi
if [ "${YMO_CHECK_EXPORTS:-0}" = 1 ]; then
    node tests/interop/exports.cjs "$work/results"
fi

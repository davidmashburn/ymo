#!/bin/sh
set -eu
node tests/interop/inventory.cjs
node tests/interop/any_contract.cjs
node tests/interop/text_changes.cjs
node tests/interop/snapshot_delta.cjs
node tests/interop/observer_edits.cjs
driver_dir=$(mktemp -d)
trap 'rm -f "$driver_dir/ymo-interop"; rmdir "$driver_dir"' EXIT
mojo build -I . tests/interop/driver.mojo -o "$driver_dir/ymo-interop"
node tests/interop/differential.cjs "$driver_dir/ymo-interop"

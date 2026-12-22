// Replay the native fixture inputs with Yjs. Use a fresh receiver per view
// because Yjs splits stored strings at UTF-16 snapshot boundaries.
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const encoding = require('lib0/encoding');
const Y = require('yjs');

assert.equal(require('yjs/package.json').version, '13.6.33');
const source = readFileSync(path.join(__dirname, '../snapshot_delta.mojo'), 'utf8');
const callbacks = {
  custom_change: (type, id) => ({
    type, user: id.client, clock: id.clock, payload: Uint8Array.of(0, 255),
    extra: { u: undefined, n: NaN, b: 42n },
  }),
  null_change: () => null,
  undefined_change: () => undefined,
};
let compared = 0;
let errors = 0;
for (const test of source.split(/^def check_\w+\(\) raises:/m).slice(1)) {
  const [, wire] = test.match(/apply_update_v2\(_from_hex\("(\w+)"/);
  const [, root, client, clock] = test.match(/Target\("(\w+)"(?:, (\d+), (\d+))?\)/);
  const snapshots = new Map([...test.matchAll(/var ((?:snap|previous)_\d+) = decode_snapshot\(_from_hex\("(\w+)"/g)]
    .map(([, name, data]) => [name, Y.decodeSnapshot(Buffer.from(data, 'hex'))]));
  const expected = new Map([...test.matchAll(/delta_hex\((result_\d+)\) == "(\w+)"/g)]
    .map(([, name, data]) => [name, data]));
  for (const [, name, args] of test.matchAll(/(result_\d+|_) = text_delta\w*\(doc, (.+)\)/g)) {
    const d = new Y.Doc({ gc: false });
    Y.applyUpdateV2(d, Buffer.from(wire, 'hex'));
    const text = client
      ? d.store.clients.get(Number(client)).find(item => item.id.clock === Number(clock)).content.type
      : d.getText(root);
    const snap = snapshots.get(args.match(/snap_\d+/)?.[0]);
    const prev = snapshots.get(args.match(/previous_\d+/)?.[0]);
    const callback = callbacks[args.match(/compute_ychange=(\w+)/)?.[1]];
    if (name === '_') {
      assert.equal(callback, callbacks.null_change);
      assert.throws(() => text.toDelta(snap, prev, callback), TypeError);
      errors++;
    } else {
      const encoder = encoding.createEncoder();
      encoding.writeAny(encoder, text.toDelta(snap, prev, callback));
      assert.equal(Buffer.from(encoding.toUint8Array(encoder)).toString('hex'), expected.get(name));
      compared++;
    }
  }
}
assert.deepEqual([compared, errors], [22, 1]);
console.log('Yjs matched 22 typed snapshot deltas and one callback error');

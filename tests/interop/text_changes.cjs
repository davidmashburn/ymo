// Recreate the five v2 packets in tests/text_changes.mojo. Observe a separate
// receiver because decoding a fresh object can affect Yjs mark equality.
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const Y = require('yjs');

assert.equal(require('yjs/package.json').version, '13.6.33');
const source = readFileSync(path.join(__dirname, '../text_changes.mojo'), 'utf8');
const fixtures = [...source.matchAll(/apply_update_v2\(_from_hex\("([0-9a-f]+)"\), String\("(\w+)"\)\)/g)];
const author = new Y.Doc();
author.clientID = 72;
const peer = new Y.Doc();
const body = author.getText('body');
const received = peer.getText('body');
const misc = { n: NaN, m: undefined };
const p = Uint8Array.of(0, 255);
const attrs = { k: 12n, p, misc };
const payload = { count: 42n, p: Uint8Array.of(5) };
const steps = [
  ['insert', () => body.insert(0, 'A🙂B', attrs), [{ insert: 'A🙂B', attributes: attrs }]],
  ['format', () => body.format(1, 2, { k: -7n, p: null }),
    [{ retain: 1 }, { retain: 2, attributes: { k: -7n, p: null } }]],
  ['embed', () => body.insertEmbed(3, payload, { s: Infinity }),
    [{ retain: 3 }, { insert: payload, attributes: { s: Infinity } }, { retain: 1, attributes: { misc } }]],
  ['delete', () => body.delete(1, 3),
    [{ retain: 1 }, { delete: 3 }, { retain: 1, attributes: { ...attrs, s: null } }]],
  ['shared', () => body.insertEmbed(1, new Y.Map(), { flag: true }),
    [{ retain: 1 }, { insert: [72, 25], attributes: { flag: true } }, { retain: 1, attributes: { misc } }]],
];
assert.equal(fixtures.length, steps.length);
body.observe(event => { void event.delta; });
const events = [];
received.observe(event => {
  if (!event.transaction.origin) return;
  events.push(event.delta.map(op => {
    if (!(op.insert instanceof Y.Map)) return op;
    const { client, clock } = op.insert._item.id;
    return { ...op, insert: [client, clock] };
  }));
});
for (const [i, [name, edit, expected]] of steps.entries()) {
  const before = Y.encodeStateVector(author);
  author.transact(edit);
  const packet = Y.encodeStateAsUpdateV2(author, before);
  assert.equal(fixtures[i][2], name);
  assert.equal(Buffer.from(packet).toString('hex'), fixtures[i][1], name);
  Y.applyUpdateV2(peer, packet, name);
  assert.equal(events.length, i + 1, name);
  assert.deepEqual(events[i], expected, name);
}
console.log('Yjs matched five typed text event fixtures');

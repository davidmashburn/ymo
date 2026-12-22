"""Forward raw Any attributes without an intermediate JSON conversion."""
from std.collections import Dict, List
from ymo.any import _from_hex, _to_hex
from ymo.doc import Doc, Transaction, diff_update_v2, merge_updates_v2, last_transaction, snapshot, doc_from_snapshot


def remember(data: List[UInt8], txn: Transaction, mut meta: Dict[String, String]) raises:
    meta["v2"] = _to_hex(data)


def main() raises:
    # Positive infinity encoded as Float64. JSON would turn this into null.
    var fixture = "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007b7ff00000000000007e00"
    var packet = _from_hex(fixture)
    var doc = Doc(777, gc=False)
    _ = doc.observe_update(remember, True)
    doc.apply_update_v2(packet)
    if last_transaction(doc).meta["v2"] != fixture:
        raise Error("lossy observer")
    if _to_hex(diff_update_v2(packet, _from_hex("00"))) != fixture:
        raise Error("lossy v2 diff")
    if _to_hex(merge_updates_v2([packet.copy(), packet.copy()])) != fixture:
        raise Error("lossy v2 merge")
    var restored = doc_from_snapshot(doc, snapshot(doc))
    if _to_hex(restored.encode_update_v2()) != fixture:
        raise Error("lossy snapshot restoration")
    var pending = Doc(778)
    pending.insert(0, "z")
    var vector = pending.encode_state_vector()
    pending.insert(1, "a")
    doc.apply_update_v2(pending.encode_diff_v2(vector))
    if len(doc.store.pending) == 0:
        raise Error("missing pending range")
    var relay = Doc(779)
    relay.apply_update_v2(doc.encode_update_v2())
    if _to_hex(relay.encode_diff_v2(pending.encode_state_vector())) != fixture:
        raise Error("lossy pending relay")

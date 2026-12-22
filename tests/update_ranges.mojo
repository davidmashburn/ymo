# Yjs 13.6.33 wire oracles. No document integration is required for diff.
from std.collections import List
from ymo.any import _from_hex, _to_hex
from ymo.doc import Doc, convert_update_v1_to_v2, convert_update_v2_to_v1, diff_update, diff_update_v2
from ymo.doc import encode_state_vector_from_update, encode_state_vector_from_update_v2
from ymo.doc import snapshot, encode_snapshot, merge_updates, merge_updates_v2, parse_update_meta_v2


def expect(data: List[UInt8], expected: String) raises:
    if _to_hex(data) != expected:
        raise Error(_to_hex(data) + " != " + expected)


def check(v1: String, v2: String, vector: String, tail: String) raises:
    var a = _from_hex(v1)
    var b = _from_hex(v2)
    var sv = _from_hex("010101")
    expect(convert_update_v1_to_v2(a), v2)
    expect(convert_update_v2_to_v1(b), v1)
    expect(encode_state_vector_from_update(a), vector)
    expect(encode_state_vector_from_update_v2(b), vector)
    expect(diff_update(a, sv), tail)
    expect(convert_update_v2_to_v1(diff_update_v2(b, sv)), tail)
    expect(merge_updates([a.copy()]), v1)
    expect(merge_updates_v2([b.copy()]), v2)


def main() raises:
    check("01010100000300", "000001010000010001000000010301010000", "010103", "01010101000200")
    check("010101000a0500", "000001010000010a01000000000101000500", "010105", "0000")
    check("000101010001", "0000000000000100000000000101010000", "00", "000101010001")
    check("01010100040104746578740361626300", "00000101000001040a077465787461626304030101000001010000", "010103", "0101010184010002626300")
    var gap = String("010301000401047465787401410a01840101014300")
    var gap2 = String("00000241000102000504000a00840a06746578744143044100010100000103000100")
    var suffix = String("01010102840101014300")
    check(gap, gap2, "010101", suffix)
    var meta = parse_update_meta_v2(_from_hex(gap2))
    if meta.from_pairs[0].clock != 0 or meta.to_pairs[0].clock != 3:
        raise Error("gap metadata")
    var prefix = _from_hex("0101010004010474657874014100")
    expect(merge_updates([_from_hex(suffix), prefix.copy(), _from_hex(suffix)]), gap)
    var doc = Doc(2)
    for _ in range(12):
        doc.apply_update(_from_hex(suffix))
    if len(doc.store.pending) != 1:
        raise Error("duplicate pending")
    doc.apply_update(prefix)
    expect(doc.encode_update(), gap)
    expect(doc.encode_update_v2(), gap2)
    expect(encode_snapshot(snapshot(doc)), "00010101")
    doc.apply_update(_from_hex("01010101840100014200"))
    if doc.to_string() != "ABC" or len(doc.store.pending) != 0:
        raise Error("gap did not close")
    var gc = Doc(2)
    gc.apply_update(_from_hex("01010100000300"))
    expect(gc.encode_update(), "0101010000030101010003")
    expect(encode_snapshot(snapshot(gc)), "0101010003010103")

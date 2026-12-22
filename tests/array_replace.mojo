"""Yjs 13.6.33 origins for replacements at each boundary of one split item."""
from ymo.any import _from_hex, _to_hex, any_int
from ymo.doc import Doc


def check(index: Int, expected: String, binary: Bool) raises:
    var doc = Doc(1, "array", "array")
    doc.insert_any(0, [any_int(1), any_int(2), any_int(3)])
    doc.delete(index, 1)
    if binary:
        doc.insert_bytes(index, _from_hex("0405"))
    else:
        doc.insert_any(index, [any_int(4)])
    if _to_hex(doc.encode_update()) != expected:
        raise Error("replacement origins " + _to_hex(doc.encode_update()))


def main() raises:
    check(0, "01030100010105617272617901880100027d027d03480100017d040101010001", False)
    check(1, "010401000801056172726179017d0181010001880101017d03c801000101017d040101010101", False)
    check(2, "010301000801056172726179027d017d0281010101c801010102017d040101010201", False)
    check(0, "01030100010105617272617901880100027d027d034301000204050101010001", True)
    check(1, "010401000801056172726179017d0181010001880101017d03c3010001010204050101010101", True)
    check(2, "010301000801056172726179027d017d0281010101c3010101020204050101010201", True)

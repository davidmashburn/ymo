# Golden bytes generated with Yjs 13.6.33 and its lib0 writeAny oracle.
from std.collections import List
from ymo.any import AnyValue, any_array, any_at, any_bigint, any_child, any_object
from ymo.any import encode_any_payload
from ymo.binary import bytes_equal
from ymo.doc import Doc, convert_update_v1_to_v2, convert_update_v2_to_v1


def from_hex(text: String) raises -> List[UInt8]:
    var raw = text.as_bytes()
    var result = List[UInt8]()
    for index in range(0, len(raw), 2):
        var value = 0
        for offset in range(2):
            var byte = Int(raw[index + offset])
            var digit = byte - 48 if byte <= 57 else byte - 87
            value = value * 16 + digit
        result.append(UInt8(value))
    return result^


def expect_bytes(actual: List[UInt8], expected: String, label: String) raises:
    if not bytes_equal(actual, from_hex(expected)):
        raise Error(label)


def expect_scalar(value: Int, expected: String) raises:
    if encode_any_payload([any_bigint(value)]) != expected:
        raise Error("bigint encoded bytes")
    var decoded = any_at(expected, 0)
    if decoded.tag != 122 or decoded.number != value:
        raise Error("bigint decoded value")


def edge_values() -> List[AnyValue]:
    return [
        any_bigint(0),
        any_bigint(1),
        any_bigint(-1),
        any_bigint(-9223372036854775808),
        any_bigint(9223372036854775807),
        any_bigint(72623859790382856),
        any_bigint(-72623859790382856),
    ]


def nested_value() raises -> AnyValue:
    return any_object(
        ["big", "values"],
        [
            any_bigint(-1),
            any_array([any_bigint(-9223372036854775808), any_bigint(9223372036854775807)]),
        ],
    )


def expect_nested(value: AnyValue) raises:
    var negative = any_child(value, 0)
    if negative.tag != 122 or negative.number != -1:
        raise Error("nested bigint object")
    var edges = any_child(value, 1)
    var low = any_child(edges, 0)
    var high = any_child(edges, 1)
    if low.tag != 122 or low.number != -9223372036854775808:
        raise Error("nested bigint minimum")
    if high.tag != 122 or high.number != 9223372036854775807:
        raise Error("nested bigint maximum")


def main() raises:
    expect_scalar(0, "7a0000000000000000")
    expect_scalar(1, "7a0000000000000001")
    expect_scalar(-1, "7affffffffffffffff")
    expect_scalar(-9223372036854775808, "7a8000000000000000")
    expect_scalar(9223372036854775807, "7a7fffffffffffffff")
    expect_scalar(72623859790382856, "7a0102030405060708")
    expect_scalar(-72623859790382856, "7afefdfcfbfaf9f8f8")
    try:
        _ = any_at("7a000000", 0)
    except:
        pass
    else:
        raise Error("truncated bigint accepted")

    var array_v1 = String("010111000801056974656d730275077a00000000000000007a00000000000000017affffffffffffffff7a80000000000000007a7fffffffffffffff7a01020304050607087afefdfcfbfaf9f8f87602036269677affffffffffffffff0676616c75657375027a80000000000000007a7fffffffffffffff00")
    var array_v2 = String("000001110000010807056974656d7305010100010201010075077a00000000000000007a00000000000000017affffffffffffffff7a80000000000000007a7fffffffffffffff7a01020304050607087afefdfcfbfaf9f8f87602036269677affffffffffffffff0676616c75657375027a80000000000000007a7fffffffffffffff00")
    var map_v1 = String("010111002801056974656d730178017602036269677affffffffffffffff0676616c75657375027a80000000000000007a7fffffffffffffff00")
    var map_v2 = String("000001110000012809066974656d7378050101010001010101007602036269677affffffffffffffff0676616c75657375027a80000000000000007a7fffffffffffffff00")

    # Yjs accepts nested bigint values inside plain arrays and objects.
    var array_doc = Doc(17, "items", "array")
    array_doc.insert_any(0, [any_array(edge_values()), nested_value()])
    expect_bytes(array_doc.encode_update(), array_v1, "array bigint v1 oracle bytes")
    expect_bytes(array_doc.encode_update_v2(), array_v2, "array bigint v2 oracle bytes")
    var stored = array_doc.get_any(0)
    var expected = edge_values()
    for index in range(len(expected)):
        var actual = any_child(stored, index)
        if actual.tag != 122 or actual.number != expected[index].number:
            raise Error("bigint array retrieval")
    expect_nested(array_doc.get_any(1))

    var map_doc = Doc(17, "items", "map")
    map_doc.map_set("x", nested_value())
    expect_bytes(map_doc.encode_update(), map_v1, "map bigint v1 oracle bytes")
    expect_bytes(map_doc.encode_update_v2(), map_v2, "map bigint v2 oracle bytes")
    expect_nested(map_doc.map_get("x"))

    for version in range(2):
        var array_remote = Doc(18, "items", "array")
        var map_remote = Doc(18, "items", "map")
        if version == 0:
            array_remote.apply_update(from_hex(array_v1))
            map_remote.apply_update(from_hex(map_v1))
        else:
            array_remote.apply_update_v2(from_hex(array_v2))
            map_remote.apply_update_v2(from_hex(map_v2))
        expect_nested(array_remote.get_any(1))
        expect_nested(map_remote.map_get("x"))
        expect_bytes(array_remote.encode_update(), array_v1, "array imported bigint v1")
        expect_bytes(array_remote.encode_update_v2(), array_v2, "array imported bigint v2")
        expect_bytes(map_remote.encode_update(), map_v1, "map imported bigint v1")
        expect_bytes(map_remote.encode_update_v2(), map_v2, "map imported bigint v2")

    expect_bytes(convert_update_v1_to_v2(from_hex(array_v1)), array_v2, "convert bigint v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(map_v2)), map_v1, "convert bigint v2 to v1")

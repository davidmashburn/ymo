"""Golden lib0 payload and full updates from node tests/interop/any_contract.cjs --print."""

from std.testing import assert_equal, assert_raises
from ymo.any import (
    AnyValue, any_child, any_array, any_at, any_bigint, any_bool, any_bytes, any_f32,
    any_f64, any_int, any_null, any_number, any_object, any_string,
    any_undefined, bytes_payload, encode_any_payload, payload_bytes,
)
from ymo.doc import Doc

comptime RAW = "7e7f78797d007d407dbfffffff0f7dffffffff0f7c4f0000007ccf0000007c3fc000007b400921fb54442d187affdfffffffffffff770561f09f8d8e740200ff7601066e65737465647504787e7f7702c3a9"
comptime V1 = "01010700080104646174610175107e7f78797d007d407dbfffffff0f7dffffffff0f7c4f0000007ccf0000007c3fc000007b400921fb54442d187affdfffffffffffff770561f09f8d8e740200ff7601066e65737465647504787e7f7702c3a900"
comptime V2 = "000001070000010806046461746104010100010101010075107e7f78797d007d407dbfffffff0f7dffffffff0f7c4f0000007ccf0000007c3fc000007b400921fb54442d187affdfffffffffffff770561f09f8d8e740200ff7601066e65737465647504787e7f7702c3a900"


def check_value(actual: AnyValue, expected: AnyValue) raises:
    assert_equal(actual.tag, expected.tag)
    assert_equal(actual.number, expected.number)
    assert_equal(actual.text, expected.text)


def main() raises:
    var nested = any_array([any_bool(True), any_null(), any_undefined(), any_string("é")])
    var values: List[AnyValue] = [
        any_null(), any_undefined(), any_bool(True), any_bool(False),
        any_int(0), any_number(-0.0), any_int(2147483647), any_int(-2147483647),
        any_int(2147483648), any_int(-2147483648), any_f32("3fc00000"),
        any_f64("400921fb54442d18"), any_bigint(-9007199254740993),
        any_string("a🍎"), any_bytes([0, 255]), any_object(["nested"], [nested]),
    ]
    assert_equal(encode_any_payload(values), String(RAW))
    var author = Doc(7, "data", "array", gc=False)
    author.insert_any(0, [any_array(values)])
    assert_equal(bytes_payload(author.encode_update()), String(V1))
    assert_equal(bytes_payload(author.encode_update_v2()), String(V2))
    var first = Doc(8, "data", "array", gc=False)
    var second = Doc(9, "data", "array", gc=False)
    first.apply_update(payload_bytes(V1))
    second.apply_update_v2(payload_bytes(V2))
    for i in range(len(values)):
        check_value(any_at(RAW, i), values[i])
        check_value(any_child(first.get_any(0), i), values[i])
        check_value(any_child(second.get_any(0), i), values[i])

    # Noncanonical inputs are separate from the JS writer's output.
    check_value(any_at("7d8100", 0), any_int(1))
    assert_equal(encode_any_payload([any_at("7d8100", 0)]), String("7d01"))
    for raw in ["7c7fc00001", "7bfff8000000000001", "7c80000000", "7b8000000000000000"]:
        assert_equal(encode_any_payload([any_at(raw, 0)]), String(raw))
    for bad in ["", "00", "ff", "7d80", "7c0000", "7b00", "740201", "75017b", "76010161"]:
        with assert_raises():
            _ = any_at(bad, 0)

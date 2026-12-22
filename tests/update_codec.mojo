# Fixtures generated with public Yjs 13.6.33 UpdateEncoder/Decoder classes.
from std.collections import List
from ymo.any import AnyValue, any_array, any_bigint, any_bool, any_bytes
from ymo.any import any_f32, any_f64, any_int, any_null, any_object, any_string
from ymo.any import any_undefined, encode_any_payload
from ymo.binary import MAX_SAFE_INTEGER, bytes_equal
from ymo.id import ID
from ymo.update_codec import UpdateEncoderV1, UpdateEncoderV2
from ymo.update_codec import UpdateDecoderV1, UpdateDecoderV2


def from_hex(text: String) raises -> List[UInt8]:
    var raw = text.as_bytes()
    var result = List[UInt8]()
    for index in range(0, len(raw), 2):
        var value = 0
        for offset in range(2):
            var byte = Int(raw[index + offset])
            value = value * 16 + (byte - 48 if byte <= 57 else byte - 87)
        result.append(UInt8(value))
    return result^


def expect_bytes(actual: List[UInt8], expected: List[UInt8], label: String) raises:
    if not bytes_equal(actual, expected):
        raise Error(label)


def expect_int(actual: Int, expected: Int) raises:
    if actual != expected:
        raise Error("wire integer mismatch")


def expect_id(actual: ID, client: Int, clock: Int) raises:
    if actual.client != client or actual.clock != clock:
        raise Error("wire ID mismatch")


def expect_string(actual: String, expected: String) raises:
    if actual != expected:
        raise Error("wire string mismatch")


def expect_any(actual: AnyValue, expected: AnyValue) raises:
    if encode_any_payload([actual]) != encode_any_payload([expected]):
        raise Error("wire Any mismatch")


def value_any() raises -> AnyValue:
    return any_object(
        ["x", "blob", "big"],
        [
            any_array([any_int(1), any_int(-2), any_bool(True), any_null(), any_undefined()]),
            any_bytes([0, 255]), any_bigint(-9223372036854775808),
        ],
    )


def value_json() raises -> AnyValue:
    return any_object(["text", "values"], [any_string("é"), any_array([any_int(1), any_bool(True), any_null()])])


def encode_v1() raises -> List[UInt8]:
    var e = UpdateEncoderV1()
    e.write_left_id(ID(7, 12))
    e.write_right_id(ID(8, 4))
    e.write_client(300)
    e.write_info(0)
    e.write_info(255)
    e.write_info(255)
    e.write_string("A😀")
    e.write_parent_info(True)
    e.write_parent_info(False)
    e.write_parent_info(False)
    e.write_type_ref(6)
    e.write_type_ref(6)
    e.write_type_ref(0)
    e.write_len(0)
    e.write_len(128)
    e.write_len(128)
    e.write_any(value_any())
    e.write_any(any_f32("3fc00000"))
    e.write_any(any_f64("400921fb54442d18"))
    e.write_buf([0, 128, 255])
    e.write_json(value_json())
    e.write_key("bold")
    e.write_key("bold")
    e.write_key("i")
    e.write_varuint(321)
    e.write_byte(171)
    e.write_bytes([1, 255])
    e.reset_ds_cur_val()
    e.write_ds_clock(5)
    e.write_ds_len(3)
    e.write_ds_clock(10)
    e.write_ds_len(2)
    e.reset_ds_cur_val()
    e.write_ds_clock(1)
    e.write_ds_len(1)
    var result = e.finish()
    expect_bytes(e.to_uint8_array(), result, "encoder finalization is not stable")
    var failed = False
    try:
        e.write_client(1)
    except:
        failed = True
    if not failed:
        raise Error("write after finalization")
    var independent = e.finish()
    independent[0] ^= 255
    expect_bytes(e.finish(), result, "encoder result aliases cache")
    return result^


def decode_v1(data: List[UInt8]) raises:
    var d = UpdateDecoderV1(data)
    var failed = False
    try:
        d.finish()
    except:
        failed = True
    if not failed:
        raise Error("accepted unfinished decoder")
    expect_id(d.read_left_id(), 7, 12)
    expect_id(d.read_right_id(), 8, 4)
    expect_int(d.read_client(), 300)
    expect_int(d.read_info(), 0)
    expect_int(d.read_info(), 255)
    expect_int(d.read_info(), 255)
    expect_string(d.read_string(), "A😀")
    expect_int(Int(d.read_parent_info()), 1)
    expect_int(Int(d.read_parent_info()), 0)
    expect_int(Int(d.read_parent_info()), 0)
    expect_int(d.read_type_ref(), 6)
    expect_int(d.read_type_ref(), 6)
    expect_int(d.read_type_ref(), 0)
    expect_int(d.read_len(), 0)
    expect_int(d.read_len(), 128)
    expect_int(d.read_len(), 128)
    expect_any(d.read_any(), value_any())
    expect_any(d.read_any(), any_f32("3fc00000"))
    expect_any(d.read_any(), any_f64("400921fb54442d18"))
    expect_bytes(d.read_buf(), [0, 128, 255], "wire buffer mismatch")
    expect_any(d.read_json(), value_json())
    expect_string(d.read_key(), "bold")
    expect_string(d.read_key(), "bold")
    expect_string(d.read_key(), "i")
    expect_int(d.read_varuint(), 321)
    expect_int(d.read_byte(), 171)
    expect_bytes(d.read_bytes(2), [1, 255], "raw wire bytes mismatch")
    d.reset_ds_cur_val()
    expect_int(d.read_ds_clock(), 5)
    expect_int(d.read_ds_len(), 3)
    expect_int(d.read_ds_clock(), 10)
    expect_int(d.read_ds_len(), 2)
    d.reset_ds_cur_val()
    expect_int(d.read_ds_clock(), 1)
    expect_int(d.read_ds_len(), 1)
    if not d.done() or d.remaining() != 0:
        raise Error("decoder did not consume streams")
    d.finish()
    d.finish()
    failed = False
    try:
        _ = d.read_byte()
    except:
        failed = True
    if not failed:
        raise Error("read after finalization")


def boundary_v1() raises:
    var e = UpdateEncoderV1()
    for clock in [0, MAX_SAFE_INTEGER, 0]:
        e.write_left_id(ID(MAX_SAFE_INTEGER, clock))
    for clock in [MAX_SAFE_INTEGER, 0, MAX_SAFE_INTEGER]:
        e.write_right_id(ID(0, clock))
    var expected = from_hex("ffffffffffffff0f00ffffffffffffff0fffffffffffffff0fffffffffffffff0f0000ffffffffffffff0f000000ffffffffffffff0f")
    expect_bytes(e.finish(), expected, "safe clock boundary oracle bytes")
    var d = UpdateDecoderV1(expected)
    for clock in [0, MAX_SAFE_INTEGER, 0]:
        expect_id(d.read_left_id(), MAX_SAFE_INTEGER, clock)
    for clock in [MAX_SAFE_INTEGER, 0, MAX_SAFE_INTEGER]:
        expect_id(d.read_right_id(), 0, clock)
    d.finish()


def encode_v2() raises -> List[UInt8]:
    var e = UpdateEncoderV2()
    e.write_left_id(ID(7, 12))
    e.write_right_id(ID(8, 4))
    e.write_client(300)
    e.write_info(0)
    e.write_info(255)
    e.write_info(255)
    e.write_string("A😀")
    e.write_parent_info(True)
    e.write_parent_info(False)
    e.write_parent_info(False)
    e.write_type_ref(6)
    e.write_type_ref(6)
    e.write_type_ref(0)
    e.write_len(0)
    e.write_len(128)
    e.write_len(128)
    e.write_any(value_any())
    e.write_any(any_f32("3fc00000"))
    e.write_any(any_f64("400921fb54442d18"))
    e.write_buf([0, 128, 255])
    e.write_json(value_json())
    e.write_key("bold")
    e.write_key("bold")
    e.write_key("i")
    e.write_varuint(321)
    e.write_byte(171)
    e.write_bytes([1, 255])
    e.reset_ds_cur_val()
    e.write_ds_clock(5)
    e.write_ds_len(3)
    e.write_ds_clock(10)
    e.write_ds_len(2)
    e.reset_ds_cur_val()
    e.write_ds_clock(1)
    e.write_ds_len(1)
    var result = e.finish()
    expect_bytes(e.to_uint8_array(), result, "encoder finalization is not stable")
    var failed = False
    try:
        e.write_client(1)
    except:
        failed = True
    if not failed:
        raise Error("write after finalization")
    var independent = e.finish()
    independent[0] ^= 255
    expect_bytes(e.finish(), result, "encoder result aliases cache")
    return result^


def decode_v2(data: List[UInt8]) raises:
    var d = UpdateDecoderV2(data)
    var failed = False
    try:
        d.finish()
    except:
        failed = True
    if not failed:
        raise Error("accepted unfinished decoder")
    expect_id(d.read_left_id(), 7, 12)
    expect_id(d.read_right_id(), 8, 4)
    expect_int(d.read_client(), 300)
    expect_int(d.read_info(), 0)
    expect_int(d.read_info(), 255)
    expect_int(d.read_info(), 255)
    expect_string(d.read_string(), "A😀")
    expect_int(Int(d.read_parent_info()), 1)
    expect_int(Int(d.read_parent_info()), 0)
    expect_int(Int(d.read_parent_info()), 0)
    expect_int(d.read_type_ref(), 6)
    expect_int(d.read_type_ref(), 6)
    expect_int(d.read_type_ref(), 0)
    expect_int(d.read_len(), 0)
    expect_int(d.read_len(), 128)
    expect_int(d.read_len(), 128)
    expect_any(d.read_any(), value_any())
    expect_any(d.read_any(), any_f32("3fc00000"))
    expect_any(d.read_any(), any_f64("400921fb54442d18"))
    expect_bytes(d.read_buf(), [0, 128, 255], "wire buffer mismatch")
    expect_any(d.read_json(), value_json())
    expect_string(d.read_key(), "bold")
    expect_string(d.read_key(), "bold")
    expect_string(d.read_key(), "i")
    expect_int(d.read_varuint(), 321)
    expect_int(d.read_byte(), 171)
    expect_bytes(d.read_bytes(2), [1, 255], "raw wire bytes mismatch")
    d.reset_ds_cur_val()
    expect_int(d.read_ds_clock(), 5)
    expect_int(d.read_ds_len(), 3)
    expect_int(d.read_ds_clock(), 10)
    expect_int(d.read_ds_len(), 2)
    d.reset_ds_cur_val()
    expect_int(d.read_ds_clock(), 1)
    expect_int(d.read_ds_len(), 1)
    if not d.done() or d.remaining() != 0:
        raise Error("decoder did not consume streams")
    d.finish()
    d.finish()
    failed = False
    try:
        _ = d.read_byte()
    except:
        failed = True
    if not failed:
        raise Error("read after finalization")


def boundary_v2() raises:
    var e = UpdateEncoderV2()
    for clock in [0, MAX_SAFE_INTEGER, 0]:
        e.write_left_id(ID(MAX_SAFE_INTEGER, clock))
    for clock in [MAX_SAFE_INTEGER, 0, MAX_SAFE_INTEGER]:
        e.write_right_id(ID(0, clock))
    var expected = from_hex("00000bffffffffffffff1f0140011100beffffffffffff3ffeffffffffffff3f18beffffffffffff3ffeffffffffffff3fbeffffffffffff3f000100000000")
    expect_bytes(e.finish(), expected, "safe clock boundary oracle bytes")
    var d = UpdateDecoderV2(expected)
    for clock in [0, MAX_SAFE_INTEGER, 0]:
        expect_id(d.read_left_id(), MAX_SAFE_INTEGER, clock)
    for clock in [MAX_SAFE_INTEGER, 0, MAX_SAFE_INTEGER]:
        expect_id(d.read_right_id(), 0, clock)
    d.finish()


def malformed() raises:
    var failed = False
    var d1 = UpdateDecoderV1([3, 1])
    try:
        _ = d1.read_buf()
    except:
        failed = True
    if not failed:
        raise Error("accepted truncated buffer")
    failed = False
    d1 = UpdateDecoderV1([3, 1])
    try:
        _ = d1.read_string()
    except:
        failed = True
    if not failed:
        raise Error("accepted truncated string")
    failed = False
    d1 = UpdateDecoderV1([2])
    try:
        _ = d1.read_parent_info()
    except:
        failed = True
    if not failed:
        raise Error("accepted invalid parent info")
    failed = False
    d1 = UpdateDecoderV1([128, 128, 128, 128, 128, 128, 128, 16])
    try:
        _ = d1.read_varuint()
    except:
        failed = True
    if not failed:
        raise Error("accepted unsafe integer")

    var e2 = UpdateEncoderV2()
    e2.write_client(1)
    var d2 = UpdateDecoderV2(e2.finish())
    failed = False
    try:
        d2.finish()
    except:
        failed = True
    if not failed:
        raise Error("accepted unread channel")
    expect_int(d2.read_client(), 1)
    d2.finish()

    # A finite final byte-RLE run must be read in full before sealing.
    d2 = UpdateDecoderV2(from_hex("00000000000207010100000000"))
    expect_int(d2.read_info(), 7)
    failed = False
    try:
        d2.finish()
    except:
        failed = True
    if not failed:
        raise Error("accepted unfinished byte RLE run")
    expect_int(d2.read_info(), 7)
    d2.finish()

    e2 = UpdateEncoderV2()
    e2.write_parent_info(False)
    var invalid_parent = e2.finish()
    # Parent-info channel begins after five preceding empty/string channels.
    # A freshly encoded frame's only RLE value 0 is at byte 9.
    invalid_parent[9] = 2
    failed = False
    try:
        d2 = UpdateDecoderV2(invalid_parent)
        _ = d2.read_parent_info()
    except:
        failed = True
    if not failed:
        raise Error("accepted invalid v2 parent info")

    e2 = UpdateEncoderV2()
    e2.write_key("x")
    var negative_key = e2.finish()
    negative_key[2] = 66
    failed = False
    try:
        d2 = UpdateDecoderV2(negative_key)
        _ = d2.read_key()
    except:
        failed = True
    if not failed:
        raise Error("accepted negative key index")

    e2 = UpdateEncoderV2()
    e2.write_ds_clock(5)
    failed = False
    try:
        e2.write_ds_clock(4)
    except:
        failed = True
    if not failed:
        raise Error("accepted backwards delete clock")
    failed = False
    try:
        e2.write_ds_len(0)
    except:
        failed = True
    if not failed:
        raise Error("accepted zero delete length")
    e2.reset_ds_cur_val()
    e2.write_ds_clock(MAX_SAFE_INTEGER)
    failed = False
    try:
        e2.write_ds_len(1)
    except:
        failed = True
    if not failed:
        raise Error("accepted overflowing delete clock")

    d2 = UpdateDecoderV2(from_hex("000002410009beffffffffffff3f0200000100000000"))
    expect_id(d2.read_left_id(), 1, MAX_SAFE_INTEGER)
    failed = False
    try:
        _ = d2.read_left_id()
    except:
        failed = True
    if not failed:
        raise Error("accepted unsafe differential clock")

    # The raw helper can construct malformed DS deltas that public DS writes reject.
    e2 = UpdateEncoderV2()
    e2.write_varuint(MAX_SAFE_INTEGER)
    e2.write_varuint(1)
    d2 = UpdateDecoderV2(e2.finish())
    expect_int(d2.read_ds_clock(), MAX_SAFE_INTEGER)
    failed = False
    try:
        _ = d2.read_ds_clock()
    except:
        failed = True
    if not failed:
        raise Error("accepted unsafe delete clock")

    e2 = UpdateEncoderV2()
    e2.write_varuint(MAX_SAFE_INTEGER)
    d2 = UpdateDecoderV2(e2.finish())
    failed = False
    try:
        _ = d2.read_ds_len()
    except:
        failed = True
    if not failed:
        raise Error("accepted unsafe delete length")

    e2 = UpdateEncoderV2()
    failed = False
    try:
        e2.write_info(256)
    except:
        failed = True
    if not failed:
        raise Error("accepted wide info byte")
    failed = False
    try:
        e2.write_left_id(ID(1, -1))
    except:
        failed = True
    if not failed:
        raise Error("accepted negative clock")


def main() raises:
    var fixture1 = from_hex("070c0804ac0200ffff0541f09f988001000006060000800180017603017875057d017d42787e7f04626c6f62740200ff036269677a80000000000000007c3fc000007b400921fb54442d18030080ff247b2274657874223a22c3a9222c2276616c756573223a5b312c747275652c6e756c6c5d7d04626f6c6404626f6c640169c102ab01ff05030a020101")
    expect_bytes(encode_v1(), fixture1, "v1 reference bytes")
    decode_v1(fixture1)
    boundary_v1()
    var empty1 = UpdateEncoderV1()
    expect_bytes(empty1.finish(), from_hex(""), "empty v1 frame")
    var empty_decoder1 = UpdateDecoderV1(empty1.finish())
    empty_decoder1.finish()
    for length in range(len(fixture1)):
        var prefix = List[UInt8]()
        for index in range(length):
            prefix.append(fixture1[index])
        var failed = False
        try:
            decode_v1(prefix)
        except:
            failed = True
        if not failed:
            raise Error("accepted truncated v1 fixture")
    var fixture2 = from_hex("0003000300040708ac0401180108030000ff130e41f09f9880626f6c64626f6c64690344000103010000034600000400c002007603017875057d017d42787e7f04626c6f62740200ff036269677a80000000000000007c3fc000007b400921fb54442d18030080ff760204746578747702c3a90676616c75657375037d01787ec102ab01ff050202010100")
    expect_bytes(encode_v2(), fixture2, "v2 reference bytes")
    decode_v2(fixture2)
    boundary_v2()
    var empty2 = UpdateEncoderV2()
    expect_bytes(empty2.finish(), from_hex("0000000000000100000000"), "empty v2 frame")
    var empty_decoder2 = UpdateDecoderV2(empty2.finish())
    empty_decoder2.finish()
    for length in range(len(fixture2)):
        var prefix = List[UInt8]()
        for index in range(length):
            prefix.append(fixture2[index])
        var failed = False
        try:
            decode_v2(prefix)
        except:
            failed = True
        if not failed:
            raise Error("accepted truncated v2 fixture")
    malformed()
    print("standalone update codec tests passed")

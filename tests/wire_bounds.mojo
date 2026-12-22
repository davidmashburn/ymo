from std.collections import List
from ymo.any import _read_any, any_array, any_null, any_object
from ymo.binary import MAX_SAFE_INTEGER, Buf, Reader
from ymo.doc import Doc, decode_update, decode_update_v2
from ymo.doc import convert_update_v1_to_v2, convert_update_v2_to_v1
from ymo.rle import IntDiffOptRleDecoder, IntDiffOptRleEncoder, StringDecoder
from ymo.rle import UintOptRleDecoder, UintOptRleEncoder, V2Encoder
from ymo.rle import _write_string


def expect_decode_error(data: List[UInt8], label: String) raises:
    try:
        _ = decode_update_v2(data)
    except:
        pass
    else:
        raise Error(label)


def format_update(key_clock_byte: Int) raises -> List[UInt8]:
    var enc = V2Encoder()
    var rest = Buf()
    rest.write_varuint(1)
    rest.write_varuint(1)
    enc.write_client(1)
    rest.write_varuint(0)
    enc.write_info(6)
    enc.write_parent_info(True)
    enc.write_string("text")
    enc.write_key("x")
    rest.write_byte(126)
    rest.write_varuint(0)
    var data = enc.finish(rest.as_list())
    data[2] = UInt8(key_clock_byte)
    return data^


def struct_ranges(version: Int, clock: Int, length: Int, kind: Int, flags: Int = 0, count: Int = 1) raises -> List[UInt8]:
    var rest = Buf()
    var enc = V2Encoder()
    rest.write_varuint(1)
    rest.write_varuint(count)
    if version == 1:
        rest.write_varuint(7)
    else:
        enc.write_client(7)
    rest.write_varuint(clock)
    for _ in range(count):
        if version == 1:
            rest.write_byte(kind | flags)
            if kind == 1:
                rest.write_varuint(1)
                _write_string(rest, "array")
            rest.write_varuint(length)
        else:
            enc.write_info(kind | flags)
            if kind == 1:
                enc.write_parent_info(True)
                enc.write_string("array")
            if kind == 10:
                rest.write_varuint(length)
            else:
                enc.write_len(length)
    rest.write_varuint(0)
    return rest.as_list() if version == 1 else enc.finish(rest.as_list())


def check_struct_ranges() raises:
    for version in [1, 2]:
        for kind in [0, 1, 10]:
            var safe = struct_ranges(version, MAX_SAFE_INTEGER - 2, 1, kind, 0, 2)
            if version == 1:
                _ = decode_update(safe)
            else:
                _ = decode_update_v2(safe)
            for clock in [1, MAX_SAFE_INTEGER - 2, MAX_SAFE_INTEGER]:
                var length = MAX_SAFE_INTEGER if clock == 1 else 2
                var count = 2 if clock == MAX_SAFE_INTEGER - 2 else 1
                var data = struct_ranges(version, clock, length, kind, 0, count)
                var failed = False
                try:
                    if version == 1:
                        _ = decode_update(data)
                    else:
                        _ = decode_update_v2(data)
                except:
                    failed = True
                if not failed:
                    raise Error("decoded unsafe aggregate struct range")
                failed = False
                try:
                    if version == 1:
                        _ = convert_update_v1_to_v2(data)
                    else:
                        _ = convert_update_v2_to_v1(data)
                except:
                    failed = True
                if not failed:
                    raise Error("converted unsafe aggregate struct range")
        # Only the exact Skip info byte is valid; GC ignores the high bits.
        var gc = struct_ranges(version, 0, 1, 0, 32)
        if version == 1:
            _ = decode_update(gc)
        else:
            _ = decode_update_v2(gc)
        for flags in [32, 64, 128, 224]:
            var invalid = struct_ranges(version, 0, 1, 10, flags)
            var failed = False
            try:
                if version == 1:
                    _ = decode_update(invalid)
                else:
                    _ = decode_update_v2(invalid)
            except:
                failed = True
            if not failed:
                raise Error("accepted Skip info flags")


def check_any_depth(levels: Int, valid: Bool) raises:
    var buf = Buf()
    for _ in range(levels):
        buf.write_byte(117)
        buf.write_varuint(1)
    buf.write_byte(126)
    var reader = Reader(buf.as_list())
    try:
        var value = _read_any(reader)
        if valid and value.tag == 117 and reader.remaining() == 0:
            return
    except:
        if not valid:
            return
    raise Error("Any nesting boundary")


def check_local_depth() raises:
    var value = any_null()
    for _ in range(126):
        value = any_array([value])
    value = any_object(["child"], [value])
    try:
        _ = any_array([value])
    except:
        return
    raise Error("built a value that cannot be decoded")


def main() raises:
    check_local_depth()
    check_any_depth(127, True)
    check_any_depth(128, False)
    check_any_depth(10000, False)
    check_struct_ranges()
    var max_encoded = Buf()
    max_encoded.write_varuint(MAX_SAFE_INTEGER)
    var max_reader = Reader(max_encoded.as_list())
    if max_reader.read_varuint() != MAX_SAFE_INTEGER:
        raise Error("safe integer boundary round trip")

    var too_large = Buf()
    try:
        too_large.write_varuint(MAX_SAFE_INTEGER + 1)
    except:
        pass
    else:
        raise Error("encoded unsafe integer")

    # 2**53 must not enter clocks, counts, or indexes through the wire.
    var unsafe_reader = Reader([128, 128, 128, 128, 128, 128, 128, 16])
    try:
        _ = unsafe_reader.read_varuint()
    except:
        pass
    else:
        raise Error("decoded unsafe integer")

    var truncated = Reader([128])
    try:
        _ = truncated.read_varuint()
    except:
        pass
    else:
        raise Error("decoded truncated integer")

    var signed_unsafe = UintOptRleDecoder([128, 128, 128, 128, 128, 128, 128, 32])
    try:
        _ = signed_unsafe.read()
    except:
        pass
    else:
        raise Error("decoded unsafe signed integer")

    var repeated_max = UintOptRleEncoder()
    repeated_max.write(MAX_SAFE_INTEGER)
    repeated_max.write(MAX_SAFE_INTEGER)
    var repeated_reader = UintOptRleDecoder(repeated_max.bytes())
    if repeated_reader.read() != MAX_SAFE_INTEGER or repeated_reader.read() != MAX_SAFE_INTEGER:
        raise Error("safe signed integer boundary round trip")
    if not repeated_reader.done():
        raise Error("safe signed integer run did not finish")

    # Adding the requested count to index 1 used to overflow the range check.
    var oversized = Reader([1])
    _ = oversized.read_byte()
    try:
        _ = oversized.read_bytes(9223372036854775807)
    except:
        pass
    else:
        raise Error("read oversized byte range")

    # Each channel key must name an earlier key or exactly the next new key.
    _ = decode_update_v2(format_update(0))
    expect_decode_error(format_update(66), "negative key clock")
    expect_decode_error(format_update(2), "forward key clock")

    var clock = IntDiffOptRleDecoder([66])
    try:
        _ = clock.read()
    except:
        pass
    else:
        raise Error("negative origin clock")

    var decreasing = IntDiffOptRleEncoder()
    decreasing.write(2)
    decreasing.write(1)
    decreasing.write(0)
    var decreasing_reader = IntDiffOptRleDecoder(decreasing.bytes())
    if decreasing_reader.read() != 2 or decreasing_reader.read() != 1 or decreasing_reader.read() != 0:
        raise Error("valid decreasing clock sequence")

    # The complete concatenated string channel must be accounted for.
    var unused_text = StringDecoder([2, 97, 98, 1])
    if unused_text.read() != "a":
        raise Error("string channel prefix")
    if unused_text.done():
        raise Error("unused string channel suffix")

    var source = Doc(1)
    source.insert(0, "a😀b")
    source.format_range(0, 1, "bold", "true")
    var update = source.encode_update_v2()
    var target = Doc(2)
    target.apply_update_v2(update)
    if target.to_string() != source.to_string():
        raise Error("valid v2 update failed")
    var decoded = decode_update_v2(update)
    if len(decoded.structs) == 0:
        raise Error("valid v2 update lost structs")

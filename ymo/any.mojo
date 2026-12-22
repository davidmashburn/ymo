from std.collections import List
from std.math import isfinite
from std.memory import bitcast
from ymo.binary import MAX_SAFE_INTEGER, Buf, Reader


comptime ANY_UNDEFINED = 127
comptime ANY_NULL = 126
comptime ANY_FALSE = 121
comptime ANY_TRUE = 120
comptime ANY_BIGINT = 122
comptime _NEGATIVE_ZERO_TEXT = "-0"


struct AnyValue(ImplicitlyCopyable):
    var tag: Int
    var number: Int
    var text: String

    def __init__(out self, tag: Int, number: Int, text: String):
        self.tag = tag
        self.number = number
        self.text = text


def any_null() -> AnyValue:
    return AnyValue(ANY_NULL, 0, String())


def any_undefined() -> AnyValue:
    return AnyValue(ANY_UNDEFINED, 0, String())


def any_is_undefined(value: AnyValue) -> Bool:
    return value.tag == ANY_UNDEFINED



def any_int(value: Int) raises -> AnyValue:
    if value > 2147483647 or value < -2147483647:
        return any_number(Float64(value))
    return AnyValue(125, value, String())


def any_bigint(value: Int) -> AnyValue:
    return AnyValue(ANY_BIGINT, value, String())


def any_bool(value: Bool) -> AnyValue:
    if value:
        return AnyValue(ANY_TRUE, 1, String())
    return AnyValue(ANY_FALSE, 0, String())


def any_string(value: String) -> AnyValue:
    return AnyValue(119, 0, value)


struct AnyParts(ImplicitlyCopyable):
    var left: String
    var right: String

    def __init__(out self, left: String, right: String):
        self.left = left
        self.right = right


def _hex_digit(byte: Int) raises -> Int:
    if byte >= 48 and byte <= 57:
        return byte - 48
    if byte >= 97 and byte <= 102:
        return byte - 87
    raise Error("bad hex")


def _to_hex(data: List[UInt8]) -> String:
    var digits = String("0123456789abcdef")
    var raw = digits.as_bytes()
    var out = String()
    for index in range(len(data)):
        var byte = Int(data[index])
        out += chr(Int(raw[byte // 16]))
        out += chr(Int(raw[byte % 16]))
    return out^


def _from_hex(text: String) raises -> List[UInt8]:
    var raw = text.as_bytes()
    if len(raw) % 2 != 0:
        raise Error("odd hex")
    var out = List[UInt8]()
    var index = 0
    while index < len(raw):
        var value = _hex_digit(Int(raw[index])) * 16 + _hex_digit(Int(raw[index + 1]))
        out.append(UInt8(value))
        index += 2
    return out^


def _hex_span(data: List[UInt8], start: Int, end: Int) -> String:
    var out = List[UInt8]()
    for index in range(start, end):
        out.append(data[index])
    return _to_hex(out)


def _write_string(mut buf: Buf, value: String) raises:
    var raw = value.as_bytes()
    buf.write_varuint(len(raw))
    for index in range(len(raw)):
        buf.write_byte(Int(raw[index]))


def _read_string(mut reader: Reader) raises -> String:
    var count = reader.read_varuint()
    var raw = reader.read_bytes(count)
    return String(from_utf8=raw[:])


def _write_varint(mut buf: Buf, value: Int) raises:
    if value > MAX_SAFE_INTEGER or value < -MAX_SAFE_INTEGER:
        raise Error("Any integer out of range")
    var negative = value < 0
    var magnitude = value
    if negative:
        magnitude = -value
    var rest = magnitude // 64
    var first = magnitude & 63
    if negative:
        first |= 64
    if rest > 0:
        first |= 128
    buf.write_byte(first)
    while rest > 0:
        var more = rest // 128
        var byte = rest & 127
        if more > 0:
            byte |= 128
        buf.write_byte(byte)
        rest = more


def _read_varint(mut reader: Reader) raises -> Int:
    var first = reader.read_byte()
    var negative = (first & 64) != 0
    var number = first & 63
    if (first & 128) != 0:
        var shift = 6
        while True:
            if shift > 48:
                raise Error("Any integer out of range")
            var byte = reader.read_byte()
            if (byte & 127) > (MAX_SAFE_INTEGER >> shift):
                raise Error("Any integer out of range")
            number |= (byte & 127) << shift
            if byte < 128:
                break
            shift += 7
    if number > MAX_SAFE_INTEGER:
        raise Error("Any integer out of range")
    if negative:
        number = -number
    return number


def _write_hex(mut buf: Buf, text: String) raises:
    var raw = _from_hex(text)
    for index in range(len(raw)):
        buf.write_byte(Int(raw[index]))


def _write_any(mut buf: Buf, value: AnyValue) raises:
    if (
        value.tag == ANY_UNDEFINED or value.tag == ANY_NULL
        or value.tag == ANY_FALSE or value.tag == ANY_TRUE
    ):
        buf.write_byte(value.tag)
        return
    if value.tag == 116:
        buf.write_byte(116)
        var raw = _from_hex(value.text)
        buf.write_varuint(len(raw))
        for index in range(len(raw)):
            buf.write_byte(Int(raw[index]))
        return
    if value.tag == 125:
        buf.write_byte(125)
        if value.number == 0 and value.text == _NEGATIVE_ZERO_TEXT:
            buf.write_byte(64)
        else:
            _write_varint(buf, value.number)
        return
    if value.tag == ANY_BIGINT:
        buf.write_byte(ANY_BIGINT)
        for shift in range(56, -1, -8):
            buf.write_byte((value.number >> shift) & 255)
        return
    if value.tag == 124 or value.tag == 123:
        buf.write_byte(value.tag)
        _write_hex(buf, value.text)
        return
    if value.tag == 119:
        buf.write_byte(119)
        _write_string(buf, value.text)
        return
    if value.tag == 117 or value.tag == 118:
        buf.write_byte(value.tag)
        buf.write_varuint(value.number)
        _write_hex(buf, value.text)
        return
    raise Error("content any is not implemented")


comptime _MAX_ANY_DEPTH = 128


def _read_any(mut reader: Reader) raises -> AnyValue:
    return _read_any_at_depth(reader, 0)


def _read_any_at_depth(mut reader: Reader, depth: Int) raises -> AnyValue:
    if depth >= _MAX_ANY_DEPTH:
        raise Error("Any exceeds depth limit")
    var tag = reader.read_byte()
    if tag == ANY_UNDEFINED:
        return any_undefined()
    if tag == ANY_NULL:
        return any_null()
    if tag == 116:
        var count = reader.read_varuint()
        return AnyValue(116, count, _to_hex(reader.read_bytes(count)))
    if tag == 125:
        var start = reader.index
        var number = _read_varint(reader)
        var text = String()
        if number == 0 and (Int(reader.data[start]) & 64) != 0:
            text = _NEGATIVE_ZERO_TEXT
        return AnyValue(125, number, text)
    if tag == ANY_BIGINT:
        var number = reader.read_byte()
        if number >= 128:
            number -= 256
        for _ in range(7):
            number = (number << 8) | reader.read_byte()
        return any_bigint(number)
    if tag == 124:
        return AnyValue(124, 0, _to_hex(reader.read_bytes(4)))
    if tag == 123:
        return AnyValue(123, 0, _to_hex(reader.read_bytes(8)))
    if tag == ANY_FALSE:
        return any_bool(False)
    if tag == ANY_TRUE:
        return any_bool(True)
    if tag == 119:
        return any_string(_read_string(reader))
    if tag == 117 or tag == 118:
        var count = reader.read_varuint()
        var start = reader.index
        for _ in range(count):
            if tag == 118:
                _ = _read_string(reader)
            _ = _read_any_at_depth(reader, depth + 1)
        # Nested reads only validate the wire and advance the shared cursor.
        if depth > 0:
            return any_undefined()
        return AnyValue(tag, count, _hex_span(reader.data, start, reader.index))
    raise Error("content any is not implemented")



def any_bytes(data: List[UInt8]) -> AnyValue:
    return AnyValue(116, len(data), _to_hex(data))


def any_bytes_data(value: AnyValue) raises -> List[UInt8]:
    if value.tag != 116:
        raise Error("not any bytes")
    return _from_hex(value.text)


def any_f32(text: String) raises -> AnyValue:
    var raw = _from_hex(text)
    if len(raw) != 4:
        raise Error("float32 width")
    return AnyValue(124, 0, _to_hex(raw))


def any_f64(text: String) raises -> AnyValue:
    var raw = _from_hex(text)
    if len(raw) != 8:
        raise Error("float64 width")
    return AnyValue(123, 0, _to_hex(raw))



def any_number(value: Float64) -> AnyValue:
    """Construct a JavaScript Number using lib0's canonical int/f32/f64 choice."""
    var bits = bitcast[DType.uint64](value)
    if value >= -2147483647.0 and value <= 2147483647.0:
        var integer = Int(value)
        if Float64(integer) == value:
            if value == 0.0 and (bits >> 63) != 0:
                return AnyValue(125, 0, _NEGATIVE_ZERO_TEXT)
            return AnyValue(125, integer, String())
    var raw = List[UInt8]()
    if Float64(Float32(value)) == value:
        var narrow = bitcast[DType.uint32](Float32(value))
        for shift in range(24, -1, -8):
            raw.append(UInt8((narrow >> UInt32(shift)) & 255))
        return AnyValue(124, 0, _to_hex(raw))
    for shift in range(56, -1, -8):
        raw.append(UInt8((bits >> UInt64(shift)) & 255))
    return AnyValue(123, 0, _to_hex(raw))


def any_to_number(value: AnyValue) raises -> Float64:
    if value.tag == 125:
        if value.number == 0 and value.text == _NEGATIVE_ZERO_TEXT:
            return bitcast[DType.float64](UInt64(9223372036854775808))
        return Float64(value.number)
    if value.tag != 124 and value.tag != 123:
        raise Error("not an Any number")
    var raw = _from_hex(value.text)
    var expected = 4 if value.tag == 124 else 8
    if len(raw) != expected:
        raise Error("Any float width")
    var bits = UInt64(0)
    for byte in raw:
        bits = (bits << 8) | UInt64(byte)
    if value.tag == 124:
        return Float64(bitcast[DType.float32](UInt32(bits)))
    return bitcast[DType.float64](bits)


def _json_decimal(coefficient: Int, exponent: Int, negative: Bool) -> String:
    var text = _json_digits(coefficient)
    var raw = text.as_bytes()
    var count = len(raw)
    var point = count + exponent
    while count > 1 and Int(raw[count - 1]) == 48:
        count -= 1
    var out = String("-") if negative else String()
    if point <= -6 or point > 21:
        out += chr(Int(raw[0]))
        if count > 1:
            out += "."
            for index in range(1, count):
                out += chr(Int(raw[index]))
        out += "e"
        if point - 1 >= 0:
            out += "+"
        out += _json_digits(point - 1)
    elif point <= 0:
        out += "0."
        for _ in range(-point):
            out += "0"
        for index in range(count):
            out += chr(Int(raw[index]))
    else:
        for index in range(point):
            out += chr(Int(raw[index])) if index < count else "0"
        if point < count:
            out += "."
            for index in range(point, count):
                out += chr(Int(raw[index]))
    return out^


def _json_number(value: Float64) raises -> String:
    if not isfinite(value):
        return "null"
    if value == 0.0:
        return "0"
    var bits = bitcast[DType.uint64](value)
    var negative = (bits >> 63) != 0
    var absolute = bits & UInt64(9223372036854775807)
    var binary_exponent = Int((absolute >> 52) & 2047)
    var significand = Int(absolute & UInt64(4503599627370495))
    if binary_exponent == 0:
        binary_exponent = -1074
    else:
        significand |= 4503599627370496
        binary_exponent -= 1075
    # Exact decimal expansion: m*2**e, or m*5**(-e)*10**e. Its
    # little-endian decimal digits fit at most 1075 places for binary64.
    var digits = List[Int]()
    while significand > 0:
        digits.append(significand % 10)
        significand //= 10
    var scale = 0
    var factor = 2
    var multiplications = binary_exponent
    if binary_exponent < 0:
        scale = -binary_exponent
        factor = 5
        multiplications = scale
    for _ in range(multiplications):
        var carry = 0
        for index in range(len(digits)):
            var product = digits[index] * factor + carry
            digits[index] = product % 10
            carry = product // 10
        if carry > 0:
            digits.append(carry)
    var point = len(digits) - scale
    var coefficient = 0
    # A binary64 always has a round-trip representation in 17 digits.
    # Check the nearest decimal on each side; pick the closest, ties even.
    for precision in range(1, min(17, len(digits)) + 1):
        coefficient = coefficient * 10 + digits[len(digits) - precision]
        var rest = len(digits) - precision
        var nonzero = False
        for index in range(rest):
            if digits[index] != 0:
                nonzero = True
                break
        var upper = coefficient + (1 if nonzero else 0)
        var round_up = False
        if rest > 0:
            var lead = digits[rest - 1]
            var sticky = False
            for index in range(rest - 1):
                if digits[index] != 0:
                    sticky = True
                    break
            round_up = lead > 5 or (lead == 5 and (sticky or coefficient % 2 != 0))
        var nearest = upper if round_up else coefficient
        var other = coefficient if round_up else upper
        var exponent = point - precision
        for candidate in [nearest, other]:
            var token = _json_digits(candidate) + "e" + _json_digits(exponent)
            var parsed = Float64(token)
            if bitcast[DType.uint64](parsed) == absolute:
                return _json_decimal(candidate, exponent, negative)
    raise Error("could not format binary64 JSON number")


def _write_child(mut buf: Buf, value: AnyValue) raises:
    # A locally built collection must fit the same limit on another peer.
    if value.tag == 117 or value.tag == 118:
        var reader = Reader(_from_hex(value.text))
        for _ in range(value.number):
            if value.tag == 118:
                _ = _read_string(reader)
            _ = _read_any_at_depth(reader, 2)
        if reader.remaining() != 0:
            raise Error("trailing Any container bytes")
    _write_any(buf, value)


def any_array(values: List[AnyValue]) raises -> AnyValue:
    var buf = Buf()
    for index in range(len(values)):
        _write_child(buf, values[index])
    return AnyValue(117, len(values), _to_hex(buf.as_list()))


def _json_key_index(key: String) -> Int:
    var bytes = key.as_bytes()
    if len(bytes) == 0 or len(bytes) > 10:
        return -1
    if len(bytes) > 1 and Int(bytes[0]) == 48:
        return -1
    var number = 0
    for index in range(len(bytes)):
        var byte = Int(bytes[index])
        if byte < 48 or byte > 57:
            return -1
        number = number * 10 + byte - 48
    return number if number < 4294967295 else -1


def _object_key_order(keys: List[String]) -> List[Int]:
    # Object assignment overwrites a repeated key without moving its position.
    var order = List[Int]()
    for index in range(len(keys)):
        var previous = -1
        for at in range(len(order)):
            if keys[order[at]] == keys[index]:
                previous = at
                break
        if previous < 0:
            order.append(index)
        else:
            order[previous] = index
    # JavaScript enumerates array-index names first, in ascending order.
    # Insertion sort leaves all other names in their original relative order.
    for index in range(1, len(order)):
        var current = order[index]
        var number = _json_key_index(keys[current])
        if number < 0:
            continue
        var at = index
        while at > 0:
            var previous = _json_key_index(keys[order[at - 1]])
            if previous >= 0 and previous < number:
                break
            order[at] = order[at - 1]
            at -= 1
        order[at] = current
    return order^


def any_object(keys: List[String], values: List[AnyValue]) raises -> AnyValue:
    if len(keys) != len(values):
        raise Error("object key count")
    var buf = Buf()
    var order = _object_key_order(keys)
    for at in range(len(order)):
        var index = order[at]
        _write_string(buf, keys[index])
        _write_child(buf, values[index])
    return AnyValue(118, len(order), _to_hex(buf.as_list()))


def encode_any_payload(values: List[AnyValue]) raises -> String:
    var buf = Buf()
    for index in range(len(values)):
        _write_any(buf, values[index])
    return _to_hex(buf.as_list())


def read_any_payload(mut reader: Reader, count: Int) raises -> String:
    if count < 0:
        raise Error("struct length must be > 0")
    var start = reader.index
    for _ in range(count):
        _ = _read_any(reader)
    var end = reader.index
    var raw = List[UInt8]()
    for index in range(start, end):
        raw.append(reader.data[index])
    return _to_hex(raw)


def any_at(payload: String, index: Int) raises -> AnyValue:
    if index < 0:
        raise Error("insert index out of range")
    var reader = Reader(_from_hex(payload))
    for _ in range(index):
        _ = _read_any(reader)
    return _read_any(reader)


def any_child(value: AnyValue, index: Int) raises -> AnyValue:
    if value.tag == 117:
        if index >= value.number:
            raise Error("insert index out of range")
        return any_at(value.text, index)
    if value.tag == 118:
        if index < 0 or index >= value.number:
            raise Error("insert index out of range")
        var reader = Reader(_from_hex(value.text))
        for _ in range(index):
            _ = _read_string(reader)
            _ = _read_any(reader)
        _ = _read_string(reader)
        return _read_any(reader)
    raise Error("any value has no children")


def any_key(value: AnyValue, index: Int) raises -> String:
    if value.tag != 118:
        raise Error("any value has no key")
    if index < 0 or index >= value.number:
        raise Error("insert index out of range")
    var reader = Reader(_from_hex(value.text))
    for _ in range(index):
        _ = _read_string(reader)
        _ = _read_any(reader)
    return _read_string(reader)


def split_any_payload(payload: String, offset: Int) raises -> AnyParts:
    if offset < 0:
        raise Error("any offset is negative")
    var raw = _from_hex(payload)
    var reader = Reader(raw.copy())
    for _ in range(offset):
        _ = _read_any(reader)
    var mid = reader.index
    var left = _hex_span(raw, 0, mid)
    var right = _hex_span(raw, mid, len(raw))
    return AnyParts(left, right)


def write_any_values(mut buf: Buf, payload: String, offset: Int, count: Int) raises:
    if offset < 0 or count < 0:
        raise Error("any offset is negative")
    var raw = _from_hex(payload)
    var reader = Reader(raw.copy())
    for _ in range(offset):
        _ = _read_any(reader)
    var start = reader.index
    for _ in range(count):
        _ = _read_any(reader)
    if reader.remaining() != 0:
        raise Error("any length does not match its clock length")
    for index in range(start, reader.index):
        buf.write_byte(Int(raw[index]))


def write_any_payload(mut buf: Buf, payload: String, offset: Int, count: Int) raises:
    buf.write_varuint(count)
    write_any_values(buf, payload, offset, count)


def read_any_value(mut reader: Reader) raises -> String:
    var start = reader.index
    _ = _read_any(reader)
    var end = reader.index
    var raw = List[UInt8]()
    for index in range(start, end):
        raw.append(reader.data[index])
    return _to_hex(raw)


def write_any_value(mut buf: Buf, payload: String) raises:
    var raw = _from_hex(payload)
    var reader = Reader(raw.copy())
    _ = _read_any(reader)
    if reader.remaining() != 0:
        raise Error("any length does not match its clock length")
    for index in range(len(raw)):
        buf.write_byte(Int(raw[index]))


def bytes_payload(data: List[UInt8]) -> String:
    return _to_hex(data)


def payload_bytes(payload: String) raises -> List[UInt8]:
    return _from_hex(payload)


def read_bytes_payload(mut reader: Reader) raises -> String:
    var count = reader.read_varuint()
    var raw = reader.read_bytes(count)
    return _to_hex(raw)


def write_bytes_payload(mut buf: Buf, payload: String) raises:
    var raw = _from_hex(payload)
    buf.write_varuint(len(raw))
    for index in range(len(raw)):
        buf.write_byte(Int(raw[index]))


def encode_json_payload(values: List[String]) raises -> String:
    var buf = Buf()
    for index in range(len(values)):
        _write_string(buf, _canonical_json(values[index]))
    return _to_hex(buf.as_list())


def read_json_payload(mut reader: Reader, count: Int) raises -> String:
    if count < 0:
        raise Error("struct length must be > 0")
    var values = List[String]()
    for _ in range(count):
        values.append(_read_string(reader))
    return encode_json_payload(values)


def json_string_at(payload: String, index: Int) raises -> String:
    if index < 0:
        raise Error("insert index out of range")
    var reader = Reader(_from_hex(payload))
    for _ in range(index):
        _ = _read_string(reader)
    return _read_string(reader)


def split_json_payload(payload: String, offset: Int) raises -> AnyParts:
    if offset < 0:
        raise Error("json offset is negative")
    var raw = _from_hex(payload)
    var reader = Reader(raw.copy())
    for _ in range(offset):
        _ = _read_string(reader)
    var mid = reader.index
    var left = _hex_span(raw, 0, mid)
    var right = _hex_span(raw, mid, len(raw))
    return AnyParts(left, right)


def write_json_payload(mut buf: Buf, payload: String, offset: Int, count: Int) raises:
    if offset < 0 or count < 0:
        raise Error("json offset is negative")
    var raw = _from_hex(payload)
    var reader = Reader(raw.copy())
    for _ in range(offset):
        _ = _read_string(reader)
    var start = reader.index
    for _ in range(count):
        _ = _read_string(reader)
    if reader.remaining() != 0:
        raise Error("json length does not match its clock length")
    buf.write_varuint(count)
    for index in range(start, reader.index):
        buf.write_byte(Int(raw[index]))


def _json_digits(value: Int) -> String:
    if value < 0:
        var negative = String("-")
        negative += _json_digits(-value)
        return negative^
    if value == 0:
        return "0"
    var digits = String("0123456789")
    var raw = digits.as_bytes()
    var parts = List[Int]()
    var magnitude = value
    while magnitude > 0:
        parts.append(magnitude % 10)
        magnitude = magnitude // 10
    var out = String()
    var index = len(parts) - 1
    while index >= 0:
        out += chr(Int(raw[parts[index]]))
        index -= 1
    return out^


def _json_quote(value: String) raises -> String:
    var raw = List[UInt8]()
    raw.append(UInt8(34))
    var bytes = value.as_bytes()
    var hexdigits = String("0123456789abcdef")
    var hex_raw = hexdigits.as_bytes()
    for index in range(len(bytes)):
        var byte = Int(bytes[index])
        if byte == 34 or byte == 92:
            raw.append(UInt8(92))
            raw.append(UInt8(byte))
        elif byte == 8:
            raw.append(UInt8(92))
            raw.append(UInt8(98))
        elif byte == 12:
            raw.append(UInt8(92))
            raw.append(UInt8(102))
        elif byte == 10:
            raw.append(UInt8(92))
            raw.append(UInt8(110))
        elif byte == 13:
            raw.append(UInt8(92))
            raw.append(UInt8(114))
        elif byte == 9:
            raw.append(UInt8(92))
            raw.append(UInt8(116))
        elif byte < 32:
            raw.append(UInt8(92))
            raw.append(UInt8(117))
            raw.append(UInt8(48))
            raw.append(UInt8(48))
            raw.append(UInt8(Int(hex_raw[byte // 16])))
            raw.append(UInt8(Int(hex_raw[byte % 16])))
        else:
            raw.append(UInt8(byte))
    raw.append(UInt8(34))
    return String(from_utf8=raw[:])


def any_to_json(value: AnyValue) raises -> String:
    if value.tag == ANY_NULL:
        return "null"
    if value.tag == ANY_FALSE:
        return "false"
    if value.tag == ANY_TRUE:
        return "true"
    if value.tag == 125:
        return _json_digits(value.number)
    if value.tag == 124 or value.tag == 123:
        return _json_number(any_to_number(value))
    if value.tag == 116:
        var raw = any_bytes_data(value)
        var bytes_text = String("{")
        for index in range(len(raw)):
            if index > 0:
                bytes_text += ","
            bytes_text += _json_quote(_json_digits(index)) + ":" + _json_digits(Int(raw[index]))
        bytes_text += "}"
        return bytes_text^
    if value.tag == 119:
        return _json_quote(value.text)
    if value.tag == 117:
        var array_text = String("[")
        for index in range(value.number):
            if index > 0:
                array_text += ","
            var child = any_child(value, index)
            array_text += "null" if child.tag == ANY_UNDEFINED else any_to_json(child)
        array_text += "]"
        return array_text^
    if value.tag == 118:
        var object_text = String("{")
        var keys = List[String]()
        var children = List[AnyValue]()
        for index in range(value.number):
            keys.append(any_key(value, index))
            children.append(any_child(value, index))
        var order = _object_key_order(keys)
        var written = 0
        for at in range(len(order)):
            var index = order[at]
            var child = children[index]
            if child.tag == ANY_UNDEFINED:
                continue
            if written > 0:
                object_text += ","
            object_text += _json_quote(keys[index])
            object_text += ":"
            object_text += any_to_json(child)
            written += 1
        object_text += "}"
        return object_text^
    raise Error("content any is not implemented")


def _json_hex_digit(byte: Int) raises -> Int:
    if byte >= 48 and byte <= 57:
        return byte - 48
    if byte >= 97 and byte <= 102:
        return byte - 87
    if byte >= 65 and byte <= 70:
        return byte - 55
    raise Error("content any is not implemented")


def _append_json_utf8(mut raw: List[UInt8], code: Int) raises:
    if code < 0 or code > 1114111 or (code >= 55296 and code <= 57343):
        raise Error("content any is not implemented")
    if code < 128:
        raw.append(UInt8(code))
        return
    if code < 2048:
        raw.append(UInt8(192 | (code >> 6)))
        raw.append(UInt8(128 | (code & 63)))
        return
    if code < 65536:
        raw.append(UInt8(224 | (code >> 12)))
        raw.append(UInt8(128 | ((code >> 6) & 63)))
        raw.append(UInt8(128 | (code & 63)))
        return
    raw.append(UInt8(240 | (code >> 18)))
    raw.append(UInt8(128 | ((code >> 12) & 63)))
    raw.append(UInt8(128 | ((code >> 6) & 63)))
    raw.append(UInt8(128 | (code & 63)))


struct _JsonAny:
    var data: List[UInt8]
    var at: Int

    def __init__(out self, text: String):
        self.data = List[UInt8]()
        self.at = 0
        var raw = text.as_bytes()
        for index in range(len(raw)):
            self.data.append(UInt8(Int(raw[index])))

    def _end(self) -> Bool:
        return self.at >= len(self.data)

    def _peek(self) raises -> Int:
        if self._end():
            raise Error("content any is not implemented")
        return Int(self.data[self.at])

    def _byte(mut self) raises -> Int:
        var value = self._peek()
        self.at += 1
        return value

    def _skip(mut self):
        while self.at < len(self.data):
            var value = Int(self.data[self.at])
            if value != 32 and value != 9 and value != 10 and value != 13:
                return
            self.at += 1

    def _expect(mut self, value: Int) raises:
        if self._byte() != value:
            raise Error("content any is not implemented")

    def _literal(mut self, text: String) raises:
        var raw = text.as_bytes()
        for index in range(len(raw)):
            if self._byte() != Int(raw[index]):
                raise Error("content any is not implemented")

    def _string(mut self) raises -> String:
        self._expect(34)
        var raw = List[UInt8]()
        while True:
            var value = self._byte()
            if value == 34:
                break
            if value == 92:
                var esc = self._byte()
                if esc == 34 or esc == 92 or esc == 47:
                    raw.append(UInt8(esc))
                elif esc == 98:
                    raw.append(UInt8(8))
                elif esc == 102:
                    raw.append(UInt8(12))
                elif esc == 110:
                    raw.append(UInt8(10))
                elif esc == 114:
                    raw.append(UInt8(13))
                elif esc == 116:
                    raw.append(UInt8(9))
                elif esc == 117:
                    var code = 0
                    for _ in range(4):
                        code = code * 16 + _json_hex_digit(self._byte())
                    if code >= 55296 and code <= 56319:
                        self._expect(92)
                        self._expect(117)
                        var low = 0
                        for _ in range(4):
                            low = low * 16 + _json_hex_digit(self._byte())
                        if low < 56320 or low > 57343:
                            raise Error("invalid JSON surrogate pair")
                        code = 65536 + (code - 55296) * 1024 + low - 56320
                    _append_json_utf8(raw, code)
                else:
                    raise Error("content any is not implemented")
            elif value < 32:
                raise Error("content any is not implemented")
            else:
                raw.append(UInt8(value))
        return String(from_utf8=raw[:])

    def _number(mut self) raises -> AnyValue:
        var start = self.at
        if self._peek() == 45:
            self.at += 1
        var first = self._byte()
        if first < 48 or first > 57:
            raise Error("invalid JSON number")
        if first == 48:
            if not self._end() and self._peek() >= 48 and self._peek() <= 57:
                raise Error("leading zero in JSON number")
        else:
            while not self._end() and self._peek() >= 48 and self._peek() <= 57:
                self.at += 1
        if not self._end() and self._peek() == 46:
            self.at += 1
            var fraction = self.at
            while not self._end() and self._peek() >= 48 and self._peek() <= 57:
                self.at += 1
            if self.at == fraction:
                raise Error("missing JSON fractional digits")
        if not self._end() and (self._peek() == 101 or self._peek() == 69):
            self.at += 1
            if not self._end() and (self._peek() == 43 or self._peek() == 45):
                self.at += 1
            var exponent = self.at
            while not self._end() and self._peek() >= 48 and self._peek() <= 57:
                self.at += 1
            if self.at == exponent:
                raise Error("missing JSON exponent digits")
        var token = List[UInt8]()
        for index in range(start, self.at):
            token.append(self.data[index])
        return any_number(Float64(String(from_utf8=token[:])))

    def _object(mut self) raises -> AnyValue:
        self._expect(123)
        var keys = List[String]()
        var values = List[AnyValue]()
        self._skip()
        if self._peek() == 125:
            _ = self._byte()
            return any_object(keys, values)
        while True:
            var key = self._string()
            self._skip()
            self._expect(58)
            self._skip()
            var item = self._value()
            keys.append(key)
            values.append(item)
            self._skip()
            var sep = self._byte()
            if sep == 125:
                break
            if sep != 44:
                raise Error("content any is not implemented")
            self._skip()
        return any_object(keys, values)

    def _array(mut self) raises -> AnyValue:
        self._expect(91)
        var values = List[AnyValue]()
        self._skip()
        if self._peek() == 93:
            _ = self._byte()
            return any_array(values)
        while True:
            self._skip()
            values.append(self._value())
            self._skip()
            var sep = self._byte()
            if sep == 93:
                break
            if sep != 44:
                raise Error("content any is not implemented")
            self._skip()
        return any_array(values)

    def _value(mut self) raises -> AnyValue:
        var kind = self._peek()
        if kind == 34:
            return any_string(self._string())
        if kind == 123:
            return self._object()
        if kind == 91:
            return self._array()
        if kind == 116:
            self._literal("true")
            return any_bool(True)
        if kind == 102:
            self._literal("false")
            return any_bool(False)
        if kind == 110:
            self._literal("null")
            return any_null()
        if kind == 45 or (kind >= 48 and kind <= 57):
            return self._number()
        raise Error("content any is not implemented")

    def read(mut self) raises -> AnyValue:
        self._skip()
        var value = self._value()
        self._skip()
        if not self._end():
            raise Error("content any is not implemented")
        return value^


struct _CanonicalJson:
    # ContentJSON stores JSON text, so isolated UTF-16 surrogates can remain
    # escaped without putting invalid UTF-8 into a Mojo String or an AnyValue.
    var parser: _JsonAny

    def __init__(out self, text: String):
        self.parser = _JsonAny(text)

    def _run(self, raw: List[UInt8]) raises -> String:
        var quoted = _json_quote(String(from_utf8=raw[:]))
        return String(quoted[byte=1:quoted.byte_length() - 1])

    def _surrogate(self, code: Int) -> String:
        var hex = String("0123456789abcdef")
        var digits = hex.as_bytes()
        var out = String("\\u")
        for shift in [12, 8, 4, 0]:
            out += chr(Int(digits[(code >> shift) & 15]))
        return out^

    def _string(mut self) raises -> String:
        self.parser._expect(34)
        var raw = List[UInt8]()
        var out = String("\"")
        while True:
            var value = self.parser._byte()
            if value == 34:
                out += self._run(raw)
                out += "\""
                return out^
            if value == 92:
                var escaped = self.parser._byte()
                if escaped == 34 or escaped == 92 or escaped == 47:
                    raw.append(UInt8(escaped))
                elif escaped == 98:
                    raw.append(UInt8(8))
                elif escaped == 102:
                    raw.append(UInt8(12))
                elif escaped == 110:
                    raw.append(UInt8(10))
                elif escaped == 114:
                    raw.append(UInt8(13))
                elif escaped == 116:
                    raw.append(UInt8(9))
                elif escaped == 117:
                    var code = 0
                    for _ in range(4):
                        code = code * 16 + _json_hex_digit(self.parser._byte())
                    if code >= 55296 and code <= 56319:
                        var at = self.parser.at
                        if at + 6 <= len(self.parser.data) and self.parser.data[at] == 92 and self.parser.data[at + 1] == 117:
                            var low = 0
                            for index in range(4):
                                low = low * 16 + _json_hex_digit(Int(self.parser.data[at + 2 + index]))
                            if low >= 56320 and low <= 57343:
                                self.parser.at += 6
                                code = 65536 + (code - 55296) * 1024 + low - 56320
                    if code >= 55296 and code <= 57343:
                        out += self._run(raw)
                        raw.clear()
                        out += self._surrogate(code)
                    else:
                        _append_json_utf8(raw, code)
                else:
                    raise Error("invalid JSON string escape")
            elif value < 32:
                raise Error("unescaped JSON control character")
            else:
                raw.append(UInt8(value))

    def _value(mut self, depth: Int) raises -> String:
        if depth >= 128:
            raise Error("JSON exceeds depth limit")
        self.parser._skip()
        var next = self.parser._peek()
        if next == 34:
            return self._string()
        if next == 110:
            self.parser._literal("null")
            return "null"
        if next == 116:
            self.parser._literal("true")
            return "true"
        if next == 102:
            self.parser._literal("false")
            return "false"
        if next == 91:
            self.parser.at += 1
            self.parser._skip()
            var out = String("[")
            var wrote = False
            if self.parser._peek() != 93:
                while True:
                    if wrote:
                        out += ","
                    out += self._value(depth + 1)
                    wrote = True
                    self.parser._skip()
                    var separator = self.parser._byte()
                    if separator == 93:
                        return out + "]"
                    if separator != 44:
                        raise Error("invalid JSON array")
            self.parser.at += 1
            return out + "]"
        if next == 123:
            self.parser.at += 1
            self.parser._skip()
            var keys = List[String]()
            var values = List[String]()
            if self.parser._peek() != 125:
                while True:
                    self.parser._skip()
                    var key = self._string()
                    self.parser._skip()
                    self.parser._expect(58)
                    var value = self._value(depth + 1)
                    var found = -1
                    for index in range(len(keys)):
                        if keys[index] == key:
                            found = index
                            break
                    if found >= 0:
                        values[found] = value
                    else:
                        keys.append(key)
                        values.append(value)
                    self.parser._skip()
                    var separator = self.parser._byte()
                    if separator == 125:
                        break
                    if separator != 44:
                        raise Error("invalid JSON object")
            else:
                self.parser.at += 1
            var names = List[String]()
            for index in range(len(keys)):
                var key = keys[index]
                names.append(String(key[byte=1:key.byte_length() - 1]))
            var order = _object_key_order(names)
            var out = String("{")
            for index in range(len(order)):
                if index > 0:
                    out += ","
                var at = order[index]
                out += keys[at] + ":" + values[at]
            return out + "}"
        if next == 45 or (next >= 48 and next <= 57):
            return any_to_json(self.parser._number())
        raise Error("invalid JSON value")

    def read(mut self) raises -> String:
        var value = self._value(0)
        self.parser._skip()
        if not self.parser._end():
            raise Error("trailing JSON input")
        return value^


def _parse_json_parts(text: String) raises -> AnyParts:
    var parser = _JsonAny(text)
    var value = parser.read()
    var values = List[AnyValue]()
    values.append(value)
    return AnyParts(any_to_json(value), encode_any_payload(values))


def _canonical_json(text: String) raises -> String:
    if text == "undefined":
        return text
    var parser = _CanonicalJson(text)
    return parser.read()


def write_embed_json(mut buf: Buf, text: String) raises:
    var parser = _JsonAny(text)
    var parsed = parser.read()
    _write_any(buf, parsed)


def read_embed_json(mut reader: Reader) raises -> String:
    var value = _read_any(reader)
    return any_to_json(value)

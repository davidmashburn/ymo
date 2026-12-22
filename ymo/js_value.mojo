"""JavaScript materialization of lib0 Any values without losing raw wire data.

GUID coercion bounds joins to 65,536 slots and 1 MiB of generated UTF-8, with
an additional input-relative budget of 72 bytes plus four times the stored Any
text bytes (eight times the encoded container payload). Excessive sparse joins
raise before allocating their separators. Nested joins share the same budget.
"""
from std.collections import Dict, List
from std.math import isfinite
from std.memory import bitcast
from ymo.any import AnyValue, any_array, any_bytes_data, any_number, any_object
from ymo.any import any_to_json, any_to_number, any_undefined
from ymo.any import _from_hex, _read_any, _read_string
from ymo.binary import Reader


comptime _PROTO_KEY = "__proto__"
comptime _MAX_VALUE_DEPTH = 128
comptime _MAX_GUID_JOIN_LENGTH = 65536
comptime _MAX_GUID_BYTES = 1048576
comptime _GUID_BASE_BYTES = 72
comptime _GUID_INPUT_MULTIPLIER = 4


struct _JsObject:
    var keys: List[String]
    var values: List[AnyValue]
    var indices: Dict[String, Int]
    # Undefined denotes the native Object.prototype; null denotes no prototype.
    var prototype: AnyValue

    def __init__(out self):
        self.keys = List[String]()
        self.values = List[AnyValue]()
        self.indices = Dict[String, Int]()
        self.prototype = any_undefined()

    def find(self, key: String) raises -> Int:
        return self.indices[key] if key in self.indices else -1

    def get(self, key: String) raises -> AnyValue:
        var index = self.find(key)
        return self.values[index] if index >= 0 else any_undefined()

    def set(mut self, key: String, value: AnyValue) raises:
        var index = self.find(key)
        if index < 0:
            self.indices[key] = len(self.keys)
            self.keys.append(key)
            self.values.append(value)
        else:
            self.values[index] = value


struct _ProtoInfo(ImplicitlyCopyable):
    var setter: Bool
    var readonly: Int

    def __init__(out self, setter: Bool, readonly: Int):
        self.setter = setter
        self.readonly = readonly


def _readonly_bit(key: String) -> Int:
    if key == "length":
        return 1
    if key == "byteLength":
        return 2
    if key == "byteOffset":
        return 4
    if key == "buffer":
        return 8
    if key == "BYTES_PER_ELEMENT":
        return 16
    return 0


def _prototype_info(prototype: AnyValue, depth: Int, validate_children: Bool = False) raises -> _ProtoInfo:
    if depth >= _MAX_VALUE_DEPTH:
        raise Error("converted object exceeds depth limit")
    if validate_children and prototype.tag == 117:
        var children = Reader(_from_hex(prototype.text))
        for _ in range(prototype.number):
            var item = _read_any(children)
            if item.tag == 117 or item.tag == 118:
                _ = _prototype_info(item, depth + 1, True)
    if prototype.tag == 127 or prototype.tag == 117:
        return _ProtoInfo(True, 0)
    if prototype.tag == 116:
        return _ProtoInfo(True, 31)
    if prototype.tag != 118:
        return _ProtoInfo(False, 0)
    # Walk each wire property once. Rematerializing an object and then walking
    # its prototype again repeats work exponentially for nested duplicate keys.
    var info = _ProtoInfo(True, 0)
    var own = 0
    var reader = Reader(_from_hex(prototype.text))
    for _ in range(prototype.number):
        var key = _read_string(reader)
        var child = _read_any(reader)
        var sets_prototype = key == _PROTO_KEY and info.setter and (
            child.tag == 118 or child.tag == 117 or child.tag == 116 or child.tag == 126
        )
        if sets_prototype or (validate_children and (child.tag == 117 or child.tag == 118)):
            var child_info = _prototype_info(child, depth + 1, validate_children)
            if sets_prototype:
                info = child_info
                info.readonly &= ~own
        if key != _PROTO_KEY:
            var bit = _readonly_bit(key)
            if (info.readonly & bit) != 0:
                raise Error("cannot assign inherited read-only property")
            own |= bit
            info.readonly &= ~bit
    return info


def _validate_js_assignments(value: AnyValue) raises:
    # lib0 assigns every wire property, even those later overwritten or
    # discarded by ContentDoc. Only __proto__ can introduce read-only fields.
    if (value.tag == 117 or value.tag == 118) and "5f5f70726f746f5f5f" in value.text:
        _ = _prototype_info(value, 0, True)


def _js_object(value: AnyValue, depth: Int) raises -> _JsObject:
    if depth >= _MAX_VALUE_DEPTH:
        raise Error("converted object exceeds depth limit")
    var object = _JsObject()
    var info = _ProtoInfo(True, 0)
    var reader = Reader(_from_hex(value.text))
    for _ in range(value.number):
        var key = _read_string(reader)
        var child = _read_any(reader)
        if key == _PROTO_KEY and object.find(key) < 0 and info.setter:
            if child.tag == 118 or child.tag == 117 or child.tag == 116 or child.tag == 126:
                object.prototype = child
                info = _prototype_info(child, depth + 1)
        else:
            if object.find(key) < 0 and (info.readonly & _readonly_bit(key)) != 0:
                raise Error("cannot assign inherited read-only property")
            object.set(key, child)
    return object^


def _js_normalize(value: AnyValue, depth: Int = 0) raises -> AnyValue:
    if depth >= _MAX_VALUE_DEPTH:
        raise Error("converted value exceeds depth limit")
    if depth == 0:
        _validate_js_assignments(value)
    if value.tag == 125 or value.tag == 124 or value.tag == 123:
        var number = any_to_number(value)
        var bits = bitcast[DType.uint64](number)
        if (bits & UInt64(0x7ff0000000000000)) == UInt64(0x7ff0000000000000) and (bits & UInt64(0x000fffffffffffff)) != 0:
            # Materializing a signaling NaN as a JS Number quiets it.
            number = bitcast[DType.float64](bits | UInt64(0x0008000000000000))
        return any_number(number)
    if value.tag == 117:
        var values = List[AnyValue]()
        var reader = Reader(_from_hex(value.text))
        for _ in range(value.number):
            values.append(_js_normalize(_read_any(reader), depth + 1))
        return any_array(values)
    if value.tag == 118:
        var object = _js_object(value, depth)
        var values = List[AnyValue]()
        for index in range(len(object.values)):
            values.append(_js_normalize(object.values[index], depth + 1))
        return any_object(object.keys, values)
    return value


def _js_truthy(value: AnyValue) raises -> Bool:
    if value.tag == 127 or value.tag == 126 or value.tag == 121:
        return False
    if value.tag == 125 or value.tag == 124 or value.tag == 123:
        var number = any_to_number(value)
        return number != 0.0 and number == number
    if value.tag == 122:
        return value.number != 0
    if value.tag == 119:
        return value.text.byte_length() > 0
    return True


def _guid_budget(value: AnyValue) -> Int:
    if value.text.byte_length() >= (_MAX_GUID_BYTES - _GUID_BASE_BYTES) // _GUID_INPUT_MULTIPLIER:
        return _MAX_GUID_BYTES
    return _GUID_BASE_BYTES + value.text.byte_length() * _GUID_INPUT_MULTIPLIER


def _guid_append(mut out: String, text: String, mut budget: Int) raises:
    if text.byte_length() > budget:
        raise Error("converted guid exceeds output budget")
    budget -= text.byte_length()
    out += text


def _js_nan() -> Float64:
    return bitcast[DType.float64](UInt64(0x7ff8000000000000))


def _js_number_space(point: Int) -> Bool:
    return (
        point == 32 or (9 <= point <= 13) or point == 0xA0
        or point == 0x1680 or (0x2000 <= point <= 0x200A)
        or point == 0x2028 or point == 0x2029 or point == 0x202F
        or point == 0x205F or point == 0x3000 or point == 0xFEFF
    )


def _js_string_number(value: String) raises -> Float64:
    # Number(string) accepts ECMAScript whitespace and unsigned radix literals;
    # the host float parser also accepts spellings JavaScript must reject.
    var start = -1
    var end = 0
    var offset = 0
    for point in value.codepoints():
        var code = Int(point)
        var width = 1 if code < 128 else (2 if code < 2048 else (3 if code < 65536 else 4))
        if not _js_number_space(code):
            if start < 0:
                start = offset
            end = offset + width
        offset += width
    if start < 0:
        return 0.0
    var text = String(value[byte=start:end])
    var raw = text.as_bytes()
    var length = len(raw)
    if text == "Infinity" or text == "+Infinity":
        return bitcast[DType.float64](UInt64(0x7ff0000000000000))
    if text == "-Infinity":
        return bitcast[DType.float64](UInt64(0xfff0000000000000))
    if length >= 2 and Int(raw[0]) == 48:
        var marker = Int(raw[1])
        var radix = 16 if marker == 120 or marker == 88 else (2 if marker == 98 or marker == 66 else (8 if marker == 111 or marker == 79 else 0))
        if radix > 0:
            if length == 2:
                return _js_nan()
            var number = Float64(0)
            for at in range(2, length):
                var digit = Int(raw[at])
                if 48 <= digit <= 57:
                    digit -= 48
                elif 65 <= digit <= 70:
                    digit -= 55
                elif 97 <= digit <= 102:
                    digit -= 87
                else:
                    return _js_nan()
                if digit >= radix:
                    return _js_nan()
                number = number * Float64(radix) + Float64(digit)
            return number
    var at = 1 if Int(raw[0]) == 43 or Int(raw[0]) == 45 else 0
    var digits = 0
    while at < length and 48 <= Int(raw[at]) <= 57:
        at += 1
        digits += 1
    if at < length and Int(raw[at]) == 46:
        at += 1
        while at < length and 48 <= Int(raw[at]) <= 57:
            at += 1
            digits += 1
    if digits == 0:
        return _js_nan()
    if at < length and (Int(raw[at]) == 101 or Int(raw[at]) == 69):
        at += 1
        if at < length and (Int(raw[at]) == 43 or Int(raw[at]) == 45):
            at += 1
        var exponent_start = at
        while at < length and 48 <= Int(raw[at]) <= 57:
            at += 1
        if at == exponent_start:
            return _js_nan()
    if at != length:
        return _js_nan()
    return Float64(text)


def _js_length_number(value: AnyValue, depth: Int, mut budget: Int, allow_bigint: Bool) raises -> Float64:
    if depth >= _MAX_VALUE_DEPTH:
        raise Error("converted guid exceeds depth limit")
    if value.tag == 127:
        return _js_nan()
    if value.tag == 126 or value.tag == 121:
        return 0.0
    if value.tag == 120:
        return 1.0
    if value.tag == 122:
        if not allow_bigint:
            raise Error("cannot convert BigInt length to Number")
        return Float64(value.number)
    if 123 <= value.tag <= 125:
        return any_to_number(value)
    if value.tag == 119:
        return _js_string_number(value.text)
    var text = String()
    _js_string_into(text, value, depth + 1, budget)
    return _js_string_number(text)


def _js_short_length(value: AnyValue, limit: Int) raises -> Bool:
    """JavaScript's length < limit test used by lib0's native UTF-8 writer."""
    var budget = _guid_budget(value)
    return _js_length_number(value, 0, budget, True) < Float64(limit)


def _guid_index_key(key: String) -> Bool:
    var raw = key.as_bytes()
    if len(raw) == 0 or len(raw) > 5 or (len(raw) > 1 and Int(raw[0]) == 48):
        return False
    var index = 0
    for at in range(len(raw)):
        var digit = Int(raw[at]) - 48
        if digit < 0 or digit > 9:
            return False
        index = index * 10 + digit
    return index < _MAX_GUID_JOIN_LENGTH


def _guid_object(value: AnyValue, depth: Int) raises -> _JsObject:
    """Resolve only the properties used for lib0 string coercion.

    Ordinary object enumeration stays own-only. An explicit undefined still
    shadows an inherited value, including a non-callable toString.
    """
    var result = _JsObject()
    var current = value
    for at in range(depth, _MAX_VALUE_DEPTH):
        if current.tag != 118:
            break
        var obj = _js_object(current, at)
        for index in range(len(obj.keys)):
            var key = obj.keys[index]
            if (key == "length" or key == "toString" or key == "join" or _guid_index_key(key)) and result.find(key) < 0:
                result.set(key, obj.values[index])
        current = obj.prototype
    if current.tag == 118:
        raise Error("converted guid exceeds depth limit")
    result.prototype = current
    if result.find("length") < 0:
        if current.tag == 117:
            result.set("length", any_number(Float64(current.number)))
    return result^


def _guid_length(object: _JsObject) raises -> AnyValue:
    if object.find("length") < 0 and object.prototype.tag == 116:
        raise Error("typed array length on incompatible receiver")
    return object.get("length")


def _js_native_string_check(value: AnyValue, limit: Int) raises:
    if value.tag == 117 and value.number < limit:
        raise Error("native UTF-8 encoding requires a string")
    if value.tag == 116 and value.text.byte_length() // 2 < limit:
        raise Error("native UTF-8 encoding requires a string")
    if value.tag == 118:
        var object = _guid_object(value, 0)
        if _js_short_length(_guid_length(object), limit):
            raise Error("native UTF-8 encoding requires a string")


def _bigint_text(value: Int) -> String:
    var negative = value < 0
    var bits = bitcast[DType.uint64](value)
    var magnitude = (~bits + 1) if negative else bits
    var digits = String("0123456789")
    var raw = digits.as_bytes()
    var reversed = List[Int]()
    while magnitude > 0:
        reversed.append(Int(magnitude % 10))
        magnitude //= 10
    var out = String("-") if negative else String()
    if len(reversed) == 0:
        return "0"
    for index in range(len(reversed) - 1, -1, -1):
        out += chr(Int(raw[reversed[index]]))
    return out^


def _guid_join_length(value: AnyValue, depth: Int, mut budget: Int) raises -> Int:
    var number = _js_length_number(value, depth + 1, budget, False)
    if number != number or number <= 0.0:
        return 0
    if number >= Float64(_MAX_GUID_JOIN_LENGTH + 1):
        raise Error("converted guid exceeds join length limit")
    return Int(number)


def _guid_join_check(length: Int, budget: Int) raises:
    if length > _MAX_GUID_JOIN_LENGTH:
        raise Error("converted guid exceeds join length limit")
    if length > 0 and length - 1 > budget:
        raise Error("converted guid exceeds output budget")


def _js_string_into(mut out: String, value: AnyValue, depth: Int, mut budget: Int) raises:
    if depth >= _MAX_VALUE_DEPTH:
        raise Error("converted guid exceeds depth limit")
    if value.tag == 119:
        _guid_append(out, value.text, budget)
    elif value.tag == 126:
        _guid_append(out, "null", budget)
    elif value.tag == 127:
        _guid_append(out, "undefined", budget)
    elif value.tag == 122:
        _guid_append(out, _bigint_text(value.number), budget)
    elif value.tag == 125 or value.tag == 124 or value.tag == 123:
        var number = any_to_number(value)
        if number != number:
            _guid_append(out, "NaN", budget)
        elif not isfinite(number):
            _guid_append(out, "-Infinity" if number < 0 else "Infinity", budget)
        else:
            _guid_append(out, any_to_json(value), budget)
    elif value.tag == 117:
        _guid_join_check(value.number, budget)
        var reader = Reader(_from_hex(value.text))
        for index in range(value.number):
            if index > 0:
                _guid_append(out, ",", budget)
            var child = _read_any(reader)
            if child.tag != 126 and child.tag != 127:
                _js_string_into(out, child, depth + 1, budget)
    elif value.tag == 116:
        var bytes = any_bytes_data(value)
        _guid_join_check(len(bytes), budget)
        for index in range(len(bytes)):
            if index > 0:
                _guid_append(out, ",", budget)
            _guid_append(out, _bigint_text(Int(bytes[index])), budget)
    elif value.tag == 118:
        var object = _guid_object(value, depth)
        if object.find("toString") >= 0:
            raise Error("cannot convert object guid to string")
        if object.prototype.tag == 126:
            raise Error("cannot convert object guid to string")
        if object.prototype.tag == 117 and object.find("join") < 0:
            var length = _guid_join_length(_guid_length(object), depth, budget)
            _guid_join_check(length, budget)
            var reader = Reader(_from_hex(object.prototype.text))
            for index in range(length):
                if index > 0:
                    _guid_append(out, ",", budget)
                var child = any_undefined()
                if index < object.prototype.number:
                    child = _read_any(reader)
                var own = object.find(_bigint_text(index))
                if own >= 0:
                    child = object.values[own]
                if child.tag != 126 and child.tag != 127:
                    _js_string_into(out, child, depth + 1, budget)
        elif object.prototype.tag == 116 and object.find("join") < 0:
            raise Error("typed array join on incompatible receiver")
        else:
            _guid_append(out, "[object Object]", budget)
    else:
        _guid_append(out, "true" if value.tag == 120 else "false", budget)


def _js_string(value: AnyValue, depth: Int = 0) raises -> String:
    if depth >= _MAX_VALUE_DEPTH:
        raise Error("converted guid exceeds depth limit")
    if value.tag == 119:
        return value.text
    var budget = _guid_budget(value)
    var out = String()
    _js_string_into(out, value, depth, budget)
    return out^

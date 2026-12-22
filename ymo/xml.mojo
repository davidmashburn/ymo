from std.collections import List
from std.math import isfinite
from ymo.any import AnyValue, _json_digits, _json_number, any_at, any_bytes_data
from ymo.any import any_child, any_key, any_to_number
from ymo.utf16 import split_utf16, utf16_length


def _xml_units(value: String) -> List[Int]:
    var units = List[Int]()
    for point in value.codepoints():
        var code = Int(point)
        if code > 65535:
            code -= 65536
            units.append(55296 + code // 1024)
            units.append(56320 + code % 1024)
        else:
            units.append(code)
    return units^


def xml_before(left: String, right: String) -> Bool:
    # JavaScript string comparison uses UTF-16 units, including surrogate pairs.
    var a = _xml_units(left)
    var b = _xml_units(right)
    for index in range(min(len(a), len(b))):
        if a[index] != b[index]:
            return a[index] < b[index]
    return len(a) < len(b)


def _xml_order(keys: List[String]) -> List[Int]:
    var order = List[Int]()
    for index in range(len(keys)):
        order.append(index)
    for index in range(1, len(order)):
        var current = order[index]
        var at = index
        while at > 0 and xml_before(keys[current], keys[order[at - 1]]):
            order[at] = order[at - 1]
            at -= 1
        order[at] = current
    return order^


def xml_any_string(value: AnyValue, depth: Int = 0) raises -> String:
    """JavaScript String(value) for the Any values supported on the wire."""
    if depth >= 128:
        raise Error("XML value exceeds depth limit")
    if value.tag == 119:
        return value.text
    if value.tag == 127:
        return "undefined"
    if value.tag == 126:
        return "null"
    if value.tag == 120:
        return "true"
    if value.tag == 121:
        return "false"
    if value.tag == 125 or value.tag == 122:
        return String(value.number)
    if value.tag == 124 or value.tag == 123:
        var number = any_to_number(value)
        if not isfinite(number):
            if number != number:
                return "NaN"
            return "-Infinity" if number < 0 else "Infinity"
        return _json_number(number)
    if value.tag == 118:
        for index in range(value.number):
            if any_key(value, index) == "toString":
                raise Error("XML object cannot be converted to a string")
        return "[object Object]"
    if value.tag == 117:
        var out = String()
        for index in range(value.number):
            if index > 0:
                out += ","
            var child = any_child(value, index)
            if child.tag != 126 and child.tag != 127:
                out += xml_any_string(child, depth + 1)
        return out^
    if value.tag == 116:
        var raw = any_bytes_data(value)
        var out = String()
        for index in range(len(raw)):
            if index > 0:
                out += ","
            out += _json_digits(Int(raw[index]))
        return out^
    raise Error("unsupported XML value")


def _xml_mark_attrs(value: AnyValue) raises -> String:
    var keys = List[String]()
    var values = List[String]()
    if value.tag == 118:
        for index in range(value.number):
            keys.append(any_key(value, index))
            values.append(xml_any_string(any_child(value, index)))
    elif value.tag == 117:
        for index in range(value.number):
            keys.append(_json_digits(index))
            values.append(xml_any_string(any_child(value, index)))
    elif value.tag == 116:
        var raw = any_bytes_data(value)
        for index in range(len(raw)):
            keys.append(_json_digits(index))
            values.append(_json_digits(Int(raw[index])))
    elif value.tag == 119:
        for index in range(utf16_length(value.text)):
            var prefix = split_utf16(value.text, index)
            var unit = split_utf16(prefix.right, 1)
            keys.append(_json_digits(index))
            values.append(unit.left)
    var order = _xml_order(keys)
    var out = String()
    for at in range(len(order)):
        var index = order[at]
        out += " " + keys[index] + "=\"" + values[index] + "\""
    return out^


def xml_render_text(text: String, keys: List[String], raw_values: List[String]) raises -> String:
    var order = _xml_order(keys)
    var out = String()
    for at in range(len(order)):
        var index = order[at]
        out += "<" + keys[index] + _xml_mark_attrs(any_at(raw_values[index], 0)) + ">"
    out += text
    for at in range(len(order) - 1, -1, -1):
        out += "</" + keys[order[at]] + ">"
    return out^

from std.collections import List
from ymo.doc import Doc, convert_update_v1_to_v2, convert_update_v2_to_v1, text_event, to_delta


def from_hex(text: String) raises -> List[UInt8]:
    var bytes = text.as_bytes()
    var out = List[UInt8]()
    for index in range(0, len(bytes), 2):
        var a = Int(bytes[index])
        var b = Int(bytes[index + 1])
        a = a - 48 if a <= 57 else a - 87
        b = b - 48 if b <= 57 else b - 87
        out.append(UInt8(a * 16 + b))
    return out^


def to_hex(data: List[UInt8]) -> String:
    var digits = String("0123456789abcdef")
    var bytes = digits.as_bytes()
    var out = String()
    for index in range(len(data)):
        var value = Int(data[index])
        out += chr(Int(bytes[value // 16]))
        out += chr(Int(bytes[value % 16]))
    return out^


def expect(actual: String, expected: String, label: String) raises:
    if actual != expected:
        raise Error(label + " expected " + expected + " got " + actual)


def check_fixture(
    name: String, v1: String, v2: String, converted2: String,
    delta: String, v1delta: String, projected2: String = "",
) raises:
    var doc = Doc(23)
    doc.apply_update_v2(from_hex(v2))
    expect(to_delta(doc), delta, name + " v2 delta")
    expect(text_event(doc), delta, name + " v2 event")
    expect(to_hex(doc.encode_update_v2()), v2, name + " v2 forwarding")
    expect(to_hex(doc.encode_update()), v1, name + " v1 projection")
    expect(to_hex(convert_update_v2_to_v1(from_hex(v2))), v1, name + " convert v2 to v1")
    expect(to_hex(convert_update_v1_to_v2(from_hex(v1))), converted2, name + " convert v1 to v2")
    var projected = Doc(23)
    projected.apply_update(from_hex(v1))
    expect(to_delta(projected), v1delta, name + " projected v1 delta")
    expect(to_hex(projected.encode_update_v2()), projected2 if projected2 else converted2, name + " projected v2 bytes")


def check_format(
    name: String, v2: String, value: String, middle_delta: String,
    middle_event: String, middle_v2: String, clear_delta: String, clear_v2: String,
) raises:
    var middle = Doc(23)
    middle.apply_update_v2(from_hex(v2))
    expect(middle.format_json(0, "score"), value, name + " format projection")
    middle.format_range(1, 1, "score", "0.1")
    expect(to_delta(middle), middle_delta, name + " restore surrounding format")
    if middle_event != "":
        expect(text_event(middle), middle_event, name + " format event")
    expect(to_hex(middle.encode_update_v2()), middle_v2, name + " edited v2 bytes")
    var clear = Doc(23)
    clear.apply_update_v2(from_hex(v2))
    clear.format_range(0, 3, "score", "null")
    expect(to_delta(clear), clear_delta, name + " actual null removes attribute")
    expect(to_hex(clear.encode_update_v2()), clear_v2, name + " cleared v2 bytes")


def check_float_width_noop(v2: String, json: String) raises:
    var doc = Doc(23)
    doc.apply_update_v2(from_hex(v2))
    doc.format_range(0, 3, "score", json)
    if doc.state(23) != 0:
        raise Error("equal Infinity across float widths consumed clocks")
    expect(to_hex(doc.encode_update_v2()), v2, "equal Infinity keeps raw Any")
    expect(to_delta(doc), "[{\"insert\":\"xyz\",\"attributes\":{\"score\":null}}]", "equal Infinity projection")


def check_attribute_key_order() raises:
    var doc = Doc(23)
    doc.apply_update_v2(from_hex("00000111000001040a077465787478797a04030101000001010000"))
    doc.apply_update_v2(from_hex("000300030d025116070603044e120304020106054600c60686493830323130343239343936373239346261303134323934393637323935303231303432393439363732393462613031343239343936373239354100020a4100020a4100020a4100020a0000000110037d007d027d0a7d047d017d037d017d057e7e7e7e7e7e7e7e00"))
    expect(to_delta(doc), "[{\"insert\":\"xyz\",\"attributes\":{\"0\":0,\"2\":2,\"10\":10,\"4294967294\":4,\"b\":1,\"a\":3,\"01\":1,\"4294967295\":5}}]", "numeric attribute key projection order")
    expect(text_event(doc), "[{\"retain\":3,\"attributes\":{\"0\":0,\"2\":2,\"10\":10,\"4294967294\":4,\"b\":1,\"a\":3,\"01\":1,\"4294967295\":5}}]", "numeric attribute key event order")
    expect(to_hex(doc.encode_update_v2()), "000300030d025116070603044e1203040201060704004600c60686523f7465787478797a303231303432393439363732393462613031343239343936373239353032313034323934393637323934626130313432393439363732393504034100020a4100020a4100020a4100020a010100000111007d007d027d0a7d047d017d037d017d057e7e7e7e7e7e7e7e00", "numeric attribute key v2 bytes")


def main() raises:
    check_attribute_key_order()
    check_float_width_noop("000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007b7ff00000000000007e00", "1e400")
    check_float_width_noop("000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007bfff00000000000007e00", "-1e400")
    check_fixture("finite", "01011100050104746578745a7b226672616374696f6e223a302e312c226d696e223a2d323134373438333634382c2274696e79223a35652d3332342c2268756765223a31652b32312c22707265636973696f6e223a393030373139393235343734303939327d00", "000001110000010506047465787404010100000101007605086672616374696f6e7b3fb999999999999a036d696e7ccf0000000474696e797b000000000000000104687567657b444b1ae4d6e2ef5009707265636973696f6e7c5a00000000", "000001110000010506047465787404010100000101007605086672616374696f6e7b3fb999999999999a036d696e7ccf0000000474696e797b000000000000000104687567657b444b1ae4d6e2ef5009707265636973696f6e7c5a00000000", "[{\"insert\":{\"fraction\":0.1,\"min\":-2147483648,\"tiny\":5e-324,\"huge\":1e+21,\"precision\":9007199254740992}}]", "[{\"insert\":{\"fraction\":0.1,\"min\":-2147483648,\"tiny\":5e-324,\"huge\":1e+21,\"precision\":9007199254740992}}]")
    check_fixture("special", "0101110005010474657874487b226e616e223a6e756c6c2c22696e66223a6e756c6c2c226e696e66223a6e756c6c2c227a65726f223a302c226e6573746564223a5b6e756c6c2c6e756c6c2c6e756c6c2c305d7d00", "000001110000010506047465787404010100000101007605036e616e7b7ff800000000000003696e667c7f800000046e696e667cff800000047a65726f7d40066e657374656475047b7ff80000000000007c7f8000007cff8000007d4000", "000001110000010506047465787404010100000101007605036e616e7e03696e667e046e696e667e047a65726f7d00066e657374656475047e7e7e7d0000", "[{\"insert\":{\"nan\":null,\"inf\":null,\"ninf\":null,\"zero\":0,\"nested\":[null,null,null,0]}}]", "[{\"insert\":{\"nan\":null,\"inf\":null,\"ninf\":null,\"zero\":0,\"nested\":[null,null,null,0]}}]")
    # Nonfinite marks become null in v1. A bound Y.Text cleans up the
    # redundant marker on apply, while raw conversion preserves it.
    var cleaned = String("00010002510101040100050400410086100c7465787478797a73636f726504030501010001010103007e0111010300")
    check_fixture("nan", "01031100040104746578740378797a4611000573636f7265046e756c6c8611020573636f7265046e756c6c00", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007b7ff80000000000007e00", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007e7e00", "[{\"insert\":\"xyz\",\"attributes\":{\"score\":null}}]", "[{\"insert\":\"xyz\"}]", cleaned)
    check_format("nan", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007b7ff80000000000007e00", "null", "[{\"insert\":\"x\",\"attributes\":{\"score\":null}},{\"insert\":\"y\",\"attributes\":{\"score\":0.1}},{\"insert\":\"z\",\"attributes\":{\"score\":null}}]", "[{\"retain\":1},{\"retain\":1,\"attributes\":{\"score\":0.1}},{\"retain\":1,\"attributes\":{\"score\":null}}]", "0003000301031751070500024203000303004409c60104008401460086231b73636f726573636f72657465787478797a73636f726573636f726545000441014500010100000202007b3fb999999999999a7b7ff800000000000005007b7ff80000000000007e00", "[{\"insert\":\"xyz\"}]", "0000025101010401000504004100810a077465787478797a04030101000241000103000111010301")
    check_fixture("infinity", "01031100040104746578740378797a4611000573636f7265046e756c6c8611020573636f7265046e756c6c00", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007c7f8000007e00", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007e7e00", "[{\"insert\":\"xyz\",\"attributes\":{\"score\":null}}]", "[{\"insert\":\"xyz\"}]", cleaned)
    check_format("infinity", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007c7f8000007e00", "null", "[{\"insert\":\"x\",\"attributes\":{\"score\":null}},{\"insert\":\"y\",\"attributes\":{\"score\":0.1}},{\"insert\":\"z\",\"attributes\":{\"score\":null}}]", "[{\"retain\":1},{\"retain\":1,\"attributes\":{\"score\":0.1}}]", "0003000301031751070500024203000303004409c60104008401460086231b73636f726573636f72657465787478797a73636f726573636f726545000441014500010100000202007b3fb999999999999a7c7f80000005007c7f8000007e00", "[{\"insert\":\"xyz\"}]", "0000025101010401000504004100810a077465787478797a04030101000241000103000111010301")
    check_fixture("negative_infinity", "01031100040104746578740378797a4611000573636f7265046e756c6c8611020573636f7265046e756c6c00", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007cff8000007e00", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007e7e00", "[{\"insert\":\"xyz\",\"attributes\":{\"score\":null}}]", "[{\"insert\":\"xyz\"}]", cleaned)
    check_format("negative_infinity", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007cff8000007e00", "null", "[{\"insert\":\"x\",\"attributes\":{\"score\":null}},{\"insert\":\"y\",\"attributes\":{\"score\":0.1}},{\"insert\":\"z\",\"attributes\":{\"score\":null}}]", "[{\"retain\":1},{\"retain\":1,\"attributes\":{\"score\":0.1}}]", "0003000301031751070500024203000303004409c60104008401460086231b73636f726573636f72657465787478797a73636f726573636f726545000441014500010100000202007b3fb999999999999a7cff80000005007cff8000007e00", "[{\"insert\":\"xyz\"}]", "0000025101010401000504004100810a077465787478797a04030101000241000103000111010301")
    check_fixture("negative_zero", "01031100040104746578740378797a4611000573636f726501308611020573636f7265046e756c6c00", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007d407e00", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007d007e00", "[{\"insert\":\"xyz\",\"attributes\":{\"score\":0}}]", "[{\"insert\":\"xyz\",\"attributes\":{\"score\":0}}]")
    check_format("negative_zero", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007d407e00", "0", "[{\"insert\":\"x\",\"attributes\":{\"score\":0}},{\"insert\":\"y\",\"attributes\":{\"score\":0.1}},{\"insert\":\"z\",\"attributes\":{\"score\":0}}]", "[{\"retain\":1},{\"retain\":1,\"attributes\":{\"score\":0.1}}]", "0003000301031751070500024203000303004409c60104008401460086231b73636f726573636f72657465787478797a73636f726573636f726545000441014500010100000202007b3fb999999999999a7d4005007d407e00", "[{\"insert\":\"xyz\"}]", "0000025101010401000504004100810a077465787478797a04030101000241000103000111010301")
    check_fixture("fraction", "01031100040104746578740378797a4611000573636f726503302e318611020573636f7265046e756c6c00", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007b3fb999999999999a7e00", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007b3fb999999999999a7e00", "[{\"insert\":\"xyz\",\"attributes\":{\"score\":0.1}}]", "[{\"insert\":\"xyz\",\"attributes\":{\"score\":0.1}}]")
    check_format("fraction", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007b3fb999999999999a7e00", "0.1", "[{\"insert\":\"xyz\",\"attributes\":{\"score\":0.1}}]", "", "000200020251010104010005040046008616117465787478797a73636f726573636f726504034500010100000103007b3fb999999999999a7e00", "[{\"insert\":\"xyz\"}]", "0000025101010401000504004100810a077465787478797a04030101000241000103000111010301")
    var local_embed = Doc(17)
    local_embed.insert_embed(0, "{\"fraction\":0.1,\"min\":-2147483648,\"tiny\":5e-324,\"huge\":1e+21,\"precision\":9007199254740992}")
    expect(to_hex(local_embed.encode_update()), "01011100050104746578745a7b226672616374696f6e223a302e312c226d696e223a2d323134373438333634382c2274696e79223a35652d3332342c2268756765223a31652b32312c22707265636973696f6e223a393030373139393235343734303939327d00", "local numeric embed v1")
    expect(to_hex(local_embed.encode_update_v2()), "000001110000010506047465787404010100000101007605086672616374696f6e7b3fb999999999999a036d696e7ccf0000000474696e797b000000000000000104687567657b444b1ae4d6e2ef5009707265636973696f6e7c5a00000000", "local numeric embed v2")
    print("Embedded numeric and format differential tests passed")

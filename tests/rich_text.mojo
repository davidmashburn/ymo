"""Rich-text edit fixtures generated with Yjs 13.6.33; live coverage is in interop/."""
from std.collections import List
from ymo.doc import Doc, apply_delta, to_delta


def to_hex(data: List[UInt8]) -> String:
    var digits = String("0123456789abcdef")
    var raw = digits.as_bytes()
    var result = String()
    for index in range(len(data)):
        var byte = Int(data[index])
        result += chr(Int(raw[byte // 16]))
        result += chr(Int(raw[byte % 16]))
    return result^


def expect(doc: Doc, text: String, delta: String, v1: String, v2: String, label: String) raises:
    if doc.to_string() != text:
        raise Error(label + " text")
    if to_delta(doc) != delta:
        raise Error(label + " delta: " + to_delta(doc))
    if to_hex(doc.encode_update()) != v1:
        raise Error(label + " v1")
    if to_hex(doc.encode_update_v2()) != v2:
        raise Error(label + " v2")


def check_0() raises:
    var doc = Doc(1)
    doc.insert_with_mark(0, "ab", "bold", "true")
    doc.insert(0, "x")
    doc.insert(3, "y")
    expect(
        doc, "xaby", "[{\"insert\":\"x\"},{\"insert\":\"aby\",\"attributes\":{\"bold\":true}}]",
        "010501000601047465787404626f6c64047472756584010002616286010204626f6c64046e756c6c4401000178c401020103017900",
        "0002000202410403000400020006090600840086004400c4171074657874626f6c646162626f6c64787944000204410001010000010500787e00",
        "inherited mark boundaries",
    )


def check_1() raises:
    var doc = Doc(1)
    doc.insert_with_two_marks(0, "abcd", "bold", "true", "color", "\"red\"")
    doc.insert_with_mark(2, "X", "bold", "false")
    doc.insert_with_two_marks(3, "Y", "bold", "true", "color", "\"blue\"")
    expect(
        doc, "abXYcd", "[{\"insert\":\"ab\",\"attributes\":{\"bold\":true,\"color\":\"red\"}},{\"insert\":\"X\",\"attributes\":{\"bold\":false}},{\"insert\":\"Y\",\"attributes\":{\"bold\":true,\"color\":\"blue\"}},{\"insert\":\"cd\",\"attributes\":{\"bold\":true,\"color\":\"red\"}}]",
        "010e01000601047465787404626f6c64047472756586010005636f6c6f7205227265642284010102616284010302636486010504626f6c64046e756c6c86010605636f6c6f72046e756c6cc60103010404626f6c640566616c7365c60108010405636f6c6f72046e756c6cc4010901040158c6010a010404626f6c640474727565c6010b010405636f6c6f72052272656422c6010b010c05636f6c6f720622626c756522c4010d010c0159c6010e010c05636f6c6f72046e756c6c00",
        "00030003070241140c0002050002460a030100040206080102100100110600860084018601c601c400c602c400c6483874657874626f6c64636f6c6f7261626364626f6c64636f6c6f72626f6c64636f6c6f7258626f6c64636f6c6f72636f6c6f7259636f6c6f7244000542000405040501044500010501010000010e007877037265647e7e797e7877037265647704626c75657e00",
        "replace explicit marks",
    )


def check_2() raises:
    var doc = Doc(1)
    doc.insert_with_mark(0, "ab", "bold", "true")
    doc.insert_embed(1, "42")
    expect(
        doc, "ab", "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":42},{\"insert\":\"b\",\"attributes\":{\"bold\":true}}]",
        "010701000601047465787404626f6c6404747275658401000161840101016286010204626f6c64046e756c6cc60101010204626f6c64046e756c6cc501040102023432c60105010204626f6c64047472756500",
        "000300030102410806000300420602030401000b060084018600c600c500c61d1674657874626f6c646162626f6c64626f6c64626f6c6444004100440101010000010700787e7e7d2a7800",
        "unmarked embed in marked text",
    )


def check_3() raises:
    var doc = Doc(1)
    apply_delta(doc, "[{\"insert\":\"hi\",\"attributes\":{\"bold\":true,\"color\":\"red\",\"i\":false}}]")
    apply_delta(doc, "[{\"retain\":1},{\"insert\":{\"image\":\"x\"},\"attributes\":{\"bold\":false,\"color\":\"blue\",\"i\":true}}]")
    apply_delta(doc, "[{\"retain\":3,\"attributes\":{\"bold\":null,\"color\":\"green\",\"i\":false}}]")
    expect(
        doc, "hi", "[{\"insert\":\"h\",\"attributes\":{\"color\":\"green\",\"i\":false}},{\"insert\":{\"image\":\"x\"},\"attributes\":{\"color\":\"green\",\"i\":false}},{\"insert\":\"i\",\"attributes\":{\"color\":\"green\",\"i\":false}}]",
        "010c01000101047465787403840102016884010301698101040186010505636f6c6f72046e756c6c8601060169046e756c6cc10103010403c5010a01040d7b22696d616765223a2278227dc1010b01040346010005636f6c6f720722677265656e22c6010f010001690566616c7365c60105010605636f6c6f720522726564220101040003050108030c03",
        "000300030202410f08040302460e0208540608010048000c110100840181008601c100c500c1004600c62017746578746869636f6c6f7269636f6c6f7269636f6c6f7204410005010501050101000403014300010c007e7e760105696d6167657701787705677265656e7977037265640101040002020002020102",
        "three-mark delta insertion and retain",
    )


def check_4() raises:
    var doc = Doc(1)
    doc.insert_with_two_marks(0, "ab", "bold", "true", "color", "\"red\"")
    apply_delta(doc, "[{\"retain\":1},{\"insert\":\"X\"}]")
    expect(
        doc, "aXb", "[{\"insert\":\"a\",\"attributes\":{\"bold\":true,\"color\":\"red\"}},{\"insert\":\"X\"},{\"insert\":\"b\",\"attributes\":{\"bold\":true,\"color\":\"red\"}}]",
        "010b01000601047465787404626f6c64047472756586010005636f6c6f720522726564228401010161840102016286010304626f6c64046e756c6c86010405636f6c6f72046e756c6cc60102010304626f6c64046e756c6cc60106010305636f6c6f72046e756c6cc4010701030158c60108010304626f6c640474727565c60109010305636f6c6f7205227265642200",
        "000300030502410e0700030244080301030601020d0600860084018601c601c400c6382b74657874626f6c64636f6c6f726162626f6c64636f6c6f72626f6c64636f6c6f7258626f6c64636f6c6f7244000541000405040501040501010000010b007877037265647e7e7e7e78770372656400",
        "delta clears omitted attributes",
    )


def check_5() raises:
    var doc = Doc(1)
    apply_delta(doc, "[{\"retain\":3,\"attributes\":{\"bold\":true,\"color\":\"red\",\"i\":false}}]")
    apply_delta(doc, "[{\"retain\":5}]")
    expect(
        doc, "\n\n\n\n\n", "[{\"insert\":\"\\n\\n\\n\",\"attributes\":{\"bold\":true,\"color\":\"red\",\"i\":false}},{\"insert\":\"\\n\\n\"}]",
        "010801000601047465787404626f6c64047472756586010005636f6c6f7205227265642286010101690566616c7365840102030a0a0a86010504626f6c64046e756c6c86010605636f6c6f72046e756c6c8601070169046e756c6c840108020a0a00",
        "0003000303024106060003000603010009060086018400860284271d74657874626f6c64636f6c6f72690a0a0a626f6c64636f6c6f72690a0a44000501030405010201010000010800787703726564797e7e7e00",
        "delta extends retains with newlines",
    )


def check_6() raises:
    var doc = Doc(1)
    doc.insert(0, "abcd")
    apply_delta(doc, "[{\"retain\":1,\"attributes\":{\"a\":true,\"b\":true}},{\"retain\":1,\"attributes\":{\"a\":false,\"b\":false}},{\"retain\":1,\"attributes\":{\"a\":true,\"b\":false}}]")
    apply_delta(doc, "[{\"retain\":3,\"attributes\":{\"a\":true,\"b\":true}}]")
    expect(
        doc, "abcd", "[{\"insert\":\"abc\",\"attributes\":{\"a\":true,\"b\":true}},{\"insert\":\"d\"}]",
        "010b010004010474657874016184010001628401010163840102016446010001610474727565c60104010001620474727565c10100010104c10101010204c6010201030161046e756c6cc6010e01030162046e756c6cc60102010e01620566616c73650101010608",
        "000300030202410f09000300044803001858060100030100160b040084024600c600c101c6110d74657874616263646162616262044107010100024400010b0078787e7e790101010607",
        "multi-key restoration order",
    )



def check_7() raises:
    var doc = Doc(1)
    apply_delta(doc, "[{\"retain\":0,\"attributes\":{\"color\":\"blue\"}}]")
    apply_delta(doc, "[{\"retain\":0,\"attributes\":{\"bold\":true}},{\"insert\":\"X\"}]")
    expect(
        doc, "X", "[{\"insert\":\"X\"}]",
        "010501000601047465787405636f6c6f720622626c75652286010005636f6c6f72046e756c6c46010004626f6c64047472756586010104626f6c64046e756c6c840103015800",
        "0003000301024103030002040100090600860046008600841e1774657874636f6c6f72636f6c6f72626f6c64626f6c6458044500440001010100000105007704626c75657e787e00",
        "zero-length marked retain",
    )


def check_8() raises:
    var doc = Doc(1)
    doc.insert_with_two_marks(0, "abcd", "bold", "true", "color", "\"red\"")
    apply_delta(doc, "[{\"retain\":1,\"attributes\":{\"bold\":false}},{\"insert\":\"X\"},{\"retain\":1,\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"Y\"}]")
    expect(
        doc, "aXbYcd", "[{\"insert\":\"a\",\"attributes\":{\"bold\":false,\"color\":\"red\"}},{\"insert\":\"X\"},{\"insert\":\"b\",\"attributes\":{\"bold\":true,\"color\":\"blue\"}},{\"insert\":\"Y\"},{\"insert\":\"cd\",\"attributes\":{\"bold\":true,\"color\":\"red\"}}]",
        "01150100010104746578740186010005636f6c6f720522726564228401010161840102016284010302636486010504626f6c64046e756c6c86010605636f6c6f72046e756c6c46010004626f6c640566616c7365c60102010304626f6c640474727565c60109010304626f6c64046e756c6cc6010a010305636f6c6f72046e756c6cc4010b01030158c6010c010304626f6c640474727565c6010d010305636f6c6f72052272656422c6010e010305636f6c6f720622626c756522c60103010405636f6c6f72052272656422c60110010404626f6c64046e756c6cc60111010405636f6c6f72046e756c6cc4011201040159c60113010404626f6c640474727565c60114010405636f6c6f720522726564220101010001",
        "000300030c0241200d0003010402480e0303561a030207000601040201031301008600840286014600c602c400c605c400c6624e74657874636f6c6f7261626364626f6c64636f6c6f72626f6c64626f6c64626f6c64636f6c6f7258626f6c64636f6c6f72636f6c6f72636f6c6f72626f6c64636f6c6f7259626f6c64636f6c6f7204054100020405440105010445010405010405010100010101150077037265647e7e79787e7e7877037265647704626c756577037265647e7e7877037265640101010000",
        "compound marked cursor",
    )


def check_9() raises:
    var doc = Doc(1)
    doc.insert_with_two_marks(0, "abcd", "bold", "true", "color", "\"red\"")
    apply_delta(doc, "[{\"retain\":2},{\"delete\":8},{\"insert\":\"X\"}]")
    apply_delta(doc, "[{\"delete\":8},{\"insert\":\"Y\"}]")
    expect(
        doc, "Y", "[{\"insert\":\"Y\"}]",
        "01020100010104746578740984010801590101010009",
        "00000241000110000301008408057465787459040101010001090102000101010008",
        "clamped delete and insertion",
    )


def check_10() raises:
    var doc = Doc(1)
    apply_delta(doc, "[{\"insert\":\"X\",\"attributes\":{\"2\":true,\"1\":false,\"z\":true,\"a\":true,\"z\":false}}]")
    expect(
        doc, "X", "[{\"insert\":\"X\",\"attributes\":{\"1\":false,\"2\":true,\"z\":false,\"a\":true}}]",
        "010901000601047465787401310566616c736586010001320474727565860101017a0566616c73658601020161047472756584010301588601040131046e756c6c8601050132046e756c6c860106017a046e756c6c8601070161046e756c6c00",
        "000300030502410703000305000706008602840086110d7465787431327a615831327a6104410701010000010900797879787e7e7e7e00",
        "attribute keys follow JavaScript order",
    )


def main() raises:
    check_0()
    check_1()
    check_2()
    check_3()
    check_4()
    check_5()
    check_6()
    check_7()
    check_8()
    check_9()
    check_10()
    print("rich text tests passed")

# Differential fixtures generated with local Yjs 13.6.33, gc:false.
from std.collections import Dict, List
from ymo.any import _from_hex as from_hex, _to_hex as to_hex, _json_quote
from ymo.binary import bytes_equal
from ymo.doc import AnyValue, Doc, Event, Transaction, any_bool, any_int, any_string
from ymo.doc import last_transaction, manager, redo, undo
from ymo.xml import xml_any_string


def check(ok: Bool, label: String) raises:
    if not ok:
        raise Error(label)


def record(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if "path" in meta:
        raise Error("unexpected duplicate XML event")
    meta["path"] = event.path
    meta["payload"] = event.payload


def check_event(doc: Doc, path: String, payload: String, label: String) raises:
    var txn = last_transaction(doc)
    check(txn.meta.get("path", "missing") == path, label + " path: " + txn.meta.get("path", "missing"))
    check(txn.meta.get("payload", "missing") == payload, label + " event: " + txn.meta.get("payload", "missing"))


def wire_record(mut doc: Doc, expected: String, label: String, v2: Bool) raises:
    var bytes = doc.encode_update_v2() if v2 else doc.encode_update()
    print("xml-wire\t" + label + "\t" + String(2 if v2 else 1) + "\t" + to_hex(bytes) + "\t" + _json_quote(expected))


def check_wire(
    wire: String, expected: String, path: String, payload: String, label: String,
    v2: Bool, allow_v1: Bool, expected_v1: String,
) raises:
    var doc = Doc(900, "root", "xml", gc=False)
    _ = doc.observe(record, True)
    if v2:
        doc.apply_update_v2(from_hex(wire))
    else:
        doc.apply_update(from_hex(wire))
    check(doc.to_string() == expected, label + " serialization: " + doc.to_string())
    check(doc.to_json() == expected, label + " JSON projection")
    check_event(doc, path, payload, label)
    if allow_v1:
        wire_record(doc, expected_v1, label, False)
    wire_record(doc, expected, label, True)
    var peer = Doc(901, "root", "xml", gc=False)
    peer.apply_update_v2(doc.encode_update_v2())
    check(peer.to_string() == expected, label + " Mojo remote")
    if v2:
        doc.apply_update_v2(from_hex(wire))
    else:
        doc.apply_update(from_hex(wire))
    check(doc.to_string() == expected, label + " idempotent import")


def check_rich_wire() raises:
    check_wire("0102e20400070104726f6f74060400e204000961f09f9880263c623e00", "a😀&<b>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"a😀&<b>\"]}],\"keys\":{}}", "plain-v1", False, True, "a😀&<b>")
    check_wire("000003e2090001000003070004100d726f6f7461f09f9880263c623e04070301000001060001020000", "a😀&<b>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"a😀&<b>\"]}],\"keys\":{}}", "plain-v2", True, True, "a😀&<b>")
    check_wire("0108e30400070104726f6f74060600e30400017a047472756586e3040101610566616c736586e3040205656d707479013084e3040304626f6c6486e30407017a046e756c6c86e304080161046e756c6c86e3040905656d707479046e756c6c00", "<a><empty><z>bold</z></empty></a>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<a><empty><z>bold</z></empty></a>\"]}],\"keys\":{}}", "boolean-marks-v1", False, True, "<a><empty><z>bold</z></empty></a>")
    check_wire("000300030303e309060600030108030000090700060086018400861f16726f6f747a61656d707479626f6c647a61656d70747904410005044100050301000001060001080078797d007e7e7e00", "<a><empty><z>bold</z></empty></a>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<a><empty><z>bold</z></empty></a>\"]}],\"keys\":{}}", "boolean-marks-v2", True, True, "<a><empty><z>bold</z></empty></a>")
    check_wire("0106e40400070104726f6f74060600e40400017a1f7b227a7a223a322c2261223a2241265c22222c22676f6e65223a6e756c6c7d86e4040101611d7b227469746c65223a2278222c2264697361626c6564223a747275657d84e40402046c696e6b86e40406017a046e756c6c86e404070161046e756c6c00", "<a disabled=\"true\" title=\"x\"><z a=\"A&\"\" gone=\"null\" zz=\"2\">link</z></a>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<a disabled=\\\"true\\\" title=\\\"x\\\"><z a=\\\"A&\\\"\\\" gone=\\\"null\\\" zz=\\\"2\\\">link</z></a>\"]}],\"keys\":{}}", "object-mark-attributes-v1", False, True, "<a disabled=\"true\" title=\"x\"><z a=\"A&\"\" gone=\"null\" zz=\"2\">link</z></a>")
    check_wire("000300030103e409040500030008020009070006008600840086130c726f6f747a616c696e6b7a61044100044100030100000106000106007603027a7a7d020161770341262204676f6e657e7602057469746c657701780864697361626c6564787e7e00", "<a disabled=\"true\" title=\"x\"><z a=\"A&\"\" gone=\"null\" zz=\"2\">link</z></a>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<a disabled=\\\"true\\\" title=\\\"x\\\"><z a=\\\"A&\\\"\\\" gone=\\\"null\\\" zz=\\\"2\\\">link</z></a>\"]}],\"keys\":{}}", "object-mark-attributes-v2", True, True, "<a disabled=\"true\" title=\"x\"><z a=\"A&\"\" gone=\"null\" zz=\"2\">link</z></a>")
    check_wire("0106e50400070104726f6f74060600e5040003ee8080127b22ee8080223a312c22f09f9880223a327d86e5040104f09f9880047472756584e5040204736f727486e5040603ee8080046e756c6c86e5040704f09f9880046e756c6c00", "<😀>< 😀=\"2\" =\"1\">sort</></😀>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<😀>< 😀=\\\"2\\\" =\\\"1\\\">sort</></😀>\"]}],\"keys\":{}}", "utf16-mark-sort-v1", False, True, "<😀>< 😀=\"2\" =\"1\">sort</></😀>")
    check_wire("000300030103e5090405000300080200090700060086008400861d16726f6f74ee8080f09f9880736f7274ee8080f09f988004010204010203010000010600010600760203ee80807d0104f09f98807d02787e7e00", "<😀>< 😀=\"2\" =\"1\">sort</></😀>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<😀>< 😀=\\\"2\\\" =\\\"1\\\">sort</></😀>\"]}],\"keys\":{}}", "utf16-mark-sort-v2", True, True, "<😀>< 😀=\"2\" =\"1\">sort</></😀>")
    check_wire("0104e60400070104726f6f74060600e6040004666f6e7405224162392284e6040104776f726486e6040504666f6e74046e756c6c00", "<font 0=\"A\" 1=\"b\" 2=\"9\">word</font>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<font 0=\\\"A\\\" 1=\\\"b\\\" 2=\\\"9\\\">word</font>\"]}],\"keys\":{}}", "string-mark-attributes-v1", False, True, "<font 0=\"A\" 1=\"b\" 2=\"9\">word</font>")
    check_wire("0002000203e60902030002080007070006008400861310726f6f74666f6e74776f7264666f6e7444020301000001060001040077034162397e00", "<font 0=\"A\" 1=\"b\" 2=\"9\">word</font>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<font 0=\\\"A\\\" 1=\\\"b\\\" 2=\\\"9\\\">word</font>\"]}],\"keys\":{}}", "string-mark-attributes-v2", True, True, "<font 0=\"A\" 1=\"b\" 2=\"9\">word</font>")
    check_wire("0104e70400070104726f6f74060600e70400046d61726b295b312c6e756c6c2c5b2278222c6e756c6c5d2c7b2278223a317d2c7b2230223a322c2231223a337d5d84e7040104776f726486e70405046d61726b046e756c6c00", "<mark 0=\"1\" 1=\"null\" 2=\"x,\" 3=\"[object Object]\" 4=\"[object Object]\">word</mark>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<mark 0=\\\"1\\\" 1=\\\"null\\\" 2=\\\"x,\\\" 3=\\\"[object Object]\\\" 4=\\\"[object Object]\\\">word</mark>\"]}],\"keys\":{}}", "array-mark-attributes-v1", False, True, "<mark 0=\"1\" 1=\"null\" 2=\"x,\" 3=\"[object Object]\" 4=\"[object Object]\">word</mark>")
    check_wire("0002000203e70902030002080007070006008400861310726f6f746d61726b776f72646d61726b44020301000001060001040075057d017e75027701787f760101787d01740202037e00", "<mark 0=\"1\" 1=\"null\" 2=\"x,\" 3=\"[object Object]\" 4=\"2,3\">word</mark>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<mark 0=\\\"1\\\" 1=\\\"null\\\" 2=\\\"x,\\\" 3=\\\"[object Object]\\\" 4=\\\"2,3\\\">word</mark>\"]}],\"keys\":{}}", "array-mark-attributes-v2", True, True, "<mark 0=\"1\" 1=\"null\" 2=\"x,\" 3=\"[object Object]\" 4=\"[object Object]\">word</mark>")
    check_wire("000300030503e809080600030208030100090700060086028400863126726f6f746e616e696e666e696e66756e646566776f72646e616e696e666e696e66756e6465660443000405044300040503010000010600010a007b7ff80000000000007c7f8000007cff8000007f7e7e7e7e00", "<inf><nan><ninf><undef>word</undef></ninf></nan></inf>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<inf><nan><ninf><undef>word</undef></ninf></nan></inf>\"]}],\"keys\":{}}", "nonfinite-marks-v2", True, False, "")
    check_wire("010fe90400070104726f6f74060600e904000162047472756584e90401016184e90402016284e9040302636484e90405016584e90406016686e904070162046e756c6cc6e90402e9040301690d7b227a223a312c2261223a327dc6e90406e904070169046e756c6cc6e90403e904040162046e756c6cc6e90405e9040601620474727565c6e90405e9040c0169077b2261223a317dc4e9040de9040c0158c6e9040ee9040c01690d7b227a223a312c2261223a327d01e904010301", "<b>a</b><i a=\"2\" z=\"1\">cd</i><i a=\"1\">X</i><b><i a=\"2\" z=\"1\">e</i></b><b>f</b>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<b>a</b><i a=\\\"2\\\" z=\\\"1\\\">cd</i><i a=\\\"1\\\">X</i><b><i a=\\\"2\\\" z=\\\"1\\\">e</i></b><b>f</b>\"]}],\"keys\":{}}", "overlap-tombstones-v1", False, True, "<b>a</b><i a=\"2\" z=\"1\">cd</i><i a=\"1\">X</i><b><i a=\"2\" z=\"1\">e</i></b><b>f</b>")
    check_wire("000300030503e909140d0003010403004a08460400100207060846040c01000d0700060084048600c604c400c61a13726f6f7462616263646566626969626269586904410102410803010000010600010f00787e7602017a7d0101617d027e7e78760101617d017602017a7d0101617d0201e904010300", "<b>a</b><i a=\"2\" z=\"1\">cd</i><i a=\"1\">X</i><b><i a=\"2\" z=\"1\">e</i></b><b>f</b>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<b>a</b><i a=\\\"2\\\" z=\\\"1\\\">cd</i><i a=\\\"1\\\">X</i><b><i a=\\\"2\\\" z=\\\"1\\\">e</i></b><b>f</b>\"]}],\"keys\":{}}", "overlap-tombstones-v2", True, True, "<b>a</b><i a=\"2\" z=\"1\">cd</i><i a=\"1\">X</i><b><i a=\"2\" z=\"1\">e</i></b><b>f</b>")
    check_wire("0110ea0400070104726f6f74060600ea04000162047472756584ea0401016184ea0402016286ea04030162046e756c6cc6ea0402ea040302656d077b2277223a327dc6ea0405ea04030162046e756c6cc5ea0406ea04030d7b22696d616765223a2278227dc6ea0407ea040302656d046e756c6cc6ea0408ea040301620474727565c6ea0408ea0409036172720474727565c5ea040aea04090a5b312c6e756c6c2c325dc6ea040bea040903617272046e756c6cc6ea040cea040904666c61670474727565c5ea040dea04090566616c7365c6ea040eea040904666c6167046e756c6c00", "<b>a</b><em w=\"2\">[object Object]</em><arr>1,,2</arr><flag>false</flag><b>b</b>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<b>a</b><em w=\\\"2\\\">[object Object]</em><arr>1,,2</arr><flag>false</flag><b>b</b>\"]}],\"keys\":{}}", "embedded-values-v1", False, True, "<b>a</b><em w=\"2\">[object Object]</em><arr>1,,2</arr><flag>false</flag><b>b</b>")
    check_wire("000300030703ea09190b0003014206030100040302060601020c0103150700060084018600c601c500c602c500c601c500c6281c726f6f7462616262656d62656d62617272617272666c6167666c6167044102020102014300440003010000010600011000787e760101777d027e760105696d6167657701787e787875037d017e7d027e78797e00", "<b>a</b><em w=\"2\">[object Object]</em><arr>1,,2</arr><flag>false</flag><b>b</b>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<b>a</b><em w=\\\"2\\\">[object Object]</em><arr>1,,2</arr><flag>false</flag><b>b</b>\"]}],\"keys\":{}}", "embedded-values-v2", True, True, "<b>a</b><em w=\"2\">[object Object]</em><arr>1,,2</arr><flag>false</flag><b>b</b>")
    check_wire("010ceb0400070104726f6f74060400eb0400016184eb04010162c6eb0401eb040201620474727565c7eb0403eb040203045350414ec6eb0404eb04020162046e756c6c0700eb0404060400eb040605696e6e6572c6eb0405eb040201690474727565c7eb040ceb040201c6eb040deb04020169046e756c6c2800eb040d016e017d0100", "a<b><span>inner</span></b><i>[object Object]</i>b", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"a<b><span>inner</span></b><i>[object Object]</i>b\"]}],\"keys\":{}}", "embedded-types-v1", False, True, "a<b><span>inner</span></b><i>[object Object]</i>b")
    check_wire("000300030203eb09100b00020004020004420e02000304010317070004008400c600c700c60007000400c600c700c600281d14726f6f746162625350414e62696e6e657269696e04410104010541010301000004060306010101010c00787e787e7d0100", "a<b><span>inner</span></b><i>[object Object]</i>b", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"a<b><span>inner</span></b><i>[object Object]</i>b\"]}],\"keys\":{}}", "embedded-types-v2", True, True, "a<b><span>inner</span></b><i>[object Object]</i>b")
    check_wire("010eec0400070104726f6f740301502800ec0400037374720177037826222800ec0400036e756d017c3fc000002800ec040004626f6f6c01792800ec0400046e756c6c017e2800ec040005756e646566017f2800ec0400066f626a65637401760101787d012800ec04000561727261790175037d017e7701612300ec04000562797465730200ff2800ec0400036e616e017b7ff80000000000002800ec040003696e66017c7f8000002800ec040003626967017a7fffffffffffffff0700ec0400060400ec040c04626f647900", "<p array=\"1,,a\" big=\"9223372036854775807\" bool=\"false\" bytes=\"0,255\" inf=\"Infinity\" nan=\"NaN\" null=\"null\" num=\"1.5\" object=\"[object Object]\" str=\"x&\"\" undef=\"undefined\">body</p>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p array=\\\"1,,a\\\" big=\\\"9223372036854775807\\\" bool=\\\"false\\\" bytes=\\\"0,255\\\" inf=\\\"Infinity\\\" nan=\\\"NaN\\\" null=\\\"null\\\" num=\\\"1.5\\\" object=\\\"[object Object]\\\" str=\\\"x&\\\"\\\" undef=\\\"undefined\\\">body</p>\"]}],\"keys\":{}}", "element-attribute-types-v1", False, True, "<p array=\"1,,a\" big=\"9223372036854775807\" bool=\"false\" bytes=\"0,255\" inf=\"Infinity\" nan=\"NaN\" null=\"null\" num=\"1.5\" object=\"[object Object]\" str=\"x&\"\" undef=\"undefined\">body</p>")
    check_wire("00010003ec090c03010a18000b07002806230028020700044335726f6f74507374726e756d626f6f6c6e756c6c756e6465666f626a656374617272617962797465736e616e696e66626967626f64790401430044000506450043010403010000020306024108010e0077037826227c3fc00000797e7f760101787d0175037d017e7701610200ff7b7ff80000000000007c7f8000007a7fffffffffffffff00", "<p array=\"1,,a\" big=\"9223372036854775807\" bool=\"false\" bytes=\"0,255\" inf=\"Infinity\" nan=\"NaN\" null=\"null\" num=\"1.5\" object=\"[object Object]\" str=\"x&\"\" undef=\"undefined\">body</p>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p array=\\\"1,,a\\\" big=\\\"9223372036854775807\\\" bool=\\\"false\\\" bytes=\\\"0,255\\\" inf=\\\"Infinity\\\" nan=\\\"NaN\\\" null=\\\"null\\\" num=\\\"1.5\\\" object=\\\"[object Object]\\\" str=\\\"x&\\\"\\\" undef=\\\"undefined\\\">body</p>\"]}],\"keys\":{}}", "element-attribute-types-v2", True, True, "<p array=\"1,,a\" big=\"9223372036854775807\" bool=\"false\" bytes=\"0,255\" inf=\"Infinity\" nan=\"NaN\" null=\"null\" num=\"1.5\" object=\"[object Object]\" str=\"x&\"\" undef=\"undefined\">body</p>")
    check_wire("0104ed0400070104726f6f740302c3a92800ed040003ee8080017701622800ed040004f09f9880017701612800ed0400017a0177017a00", "<é z=\"z\" 😀=\"a\" =\"b\"></é>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<é z=\\\"z\\\" 😀=\\\"a\\\" =\\\"b\\\"></é>\"]}],\"keys\":{}}", "element-utf16-sort-v1", False, True, "<é z=\"z\" 😀=\"a\" =\"b\"></é>")
    check_wire("00010003ed09020201010003070028140e726f6f74c3a9ee8080f09f98807a044100020103010000010302410101040077016277016177017a00", "<é z=\"z\" 😀=\"a\" =\"b\"></é>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<é z=\\\"z\\\" 😀=\\\"a\\\" =\\\"b\\\"></é>\"]}],\"keys\":{}}", "element-utf16-sort-v2", True, True, "<é z=\"z\" 😀=\"a\" =\"b\"></é>")
    check_wire("010fee0400070104726f6f740487ee04000301500700ee04000487ee040203014287ee0403060400ee0404016687ee0404050563686172740700ee0402060400ee04070266660700ee040103014987ee040a0487ee040b060400ee040c017087ee040c0505766964656f2800ee0406066e756d626572017d0300", "ff<b></b>f[object Object]<p><i></i>p[object Object]</p>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"ff<b></b>f[object Object]\",\"<p><i></i>p[object Object]</p>\"]}],\"keys\":{}}", "all-xml-nesting-v1", False, True, "ff<b></b>f[object Object]<p><i></i>p[object Object]</p>")
    check_wire("000300030203ee090d0e010004030000440a4c120300004c001907008700070087010400870007000400070087010400870028251b726f6f74504266636861727466664970766964656f6e756d626572044101050241000506030100000b04030403060506030406050101010f007d0300", "ff<b></b>f[object Object]<p><i></i>p[object Object]</p>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"ff<b></b>f[object Object]\",\"<p><i></i>p[object Object]</p>\"]}],\"keys\":{}}", "all-xml-nesting-v2", True, True, "ff<b></b>f[object Object]<p><i></i>p[object Object]</p>")
    check_wire("010bef0400070104726f6f74030741525449434c4587ef0400050563686172740700ef0400060600ef04020162047472756586ef040301610c7b2268726566223a2278227d84ef0404047269636886ef04080162046e756c6c86ef04090161046e756c6c2800ef040106636f6e666967017601046d6f646577036261722700ef040104626f6479020400ef040c046e6f746500", "<article><a href=\"x\"><b>rich</b></a></article>[object Object]", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<article><a href=\\\"x\\\"><b>rich</b></a></article>\",{\"config\":{\"mode\":\"bar\"},\"body\":\"note\"}]}],\"keys\":{}}", "rich-child-and-hook-v1", False, True, "<article><a href=\"x\"><b>rich</b></a></article>[object Object]")
    check_wire("000300030303ef09090a010004030008025000160013070087000700060086008400860128002700043226726f6f7441525449434c4563686172746261726963686261636f6e666967626f64796e6f746504070541000441000644000301000004030506020101010b0078760104687265667701787e7e7601046d6f6465770362617200", "<article><a href=\"x\"><b>rich</b></a></article>[object Object]", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<article><a href=\\\"x\\\"><b>rich</b></a></article>\",{\"config\":{\"mode\":\"bar\"},\"body\":\"note\"}]}],\"keys\":{}}", "rich-child-and-hook-v2", True, True, "<article><a href=\"x\"><b>rich</b></a></article>[object Object]")
    check_wire("010cf00400070104726f6f740301502800f0040001780277036f6c647d040700f00400060400f00403016184f0040402626384f00406016484f00407026566c6f00404f0040501620474727565c6f00407f004080162046e756c6c47f00403030344454c0700f0040c060400f0040d04676f6e6501f00403010204030c06", "<p><b>d</b>ef</p>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p><b>d</b>ef</p>\"]}],\"keys\":{}}", "deleted-rich-and-attrs-v1", False, True, "<p><b>d</b>ef</p>")
    check_wire("000300030103f0090c0a01000602040246060a02030a064a1107002800070004008402c60147000700042015726f6f745078616263646566626244454c676f6e65044101020102410003040301000004030603060102010c0077036f6c647d04787e01f00403010101020505", "<p><b>d</b>ef</p>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p><b>d</b>ef</p>\"]}],\"keys\":{}}", "deleted-rich-and-attrs-v2", True, True, "<p><b>d</b>ef</p>")
    check_wire("0002000203f10902030002080007070006008400860f0a726f6f746e7a65726f6e04010401030100000106000104007606017a7d4001667b3fb999999999999a016e7b7ff800000000000001707c7f800000016d7cff80000001627a00000000000000047e00", "<n b=\"4\" f=\"0.1\" m=\"-Infinity\" n=\"NaN\" p=\"Infinity\" z=\"0\">zero</n>", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<n b=\\\"4\\\" f=\\\"0.1\\\" m=\\\"-Infinity\\\" n=\\\"NaN\\\" p=\\\"Infinity\\\" z=\\\"0\\\">zero</n>\"]}],\"keys\":{}}", "negative-zero-mark-attrs-v2", True, False, "")


def check_step(
    mut doc: Doc, wire: String, expected: String, path: String, payload: String, label: String,
    exact_wire: Bool = True,
) raises:
    check(doc.to_string() == expected, label + " serialization: " + doc.to_string())
    check_event(doc, path, payload, label)
    if exact_wire:
        check(bytes_equal(doc.encode_update(), from_hex(wire)), label + " native wire: " + to_hex(doc.encode_update()))
    wire_record(doc, expected, label, False)
    wire_record(doc, expected, label, True)


def check_local_xml() raises:
    var doc = Doc(700, "root", "xml", gc=False)
    _ = doc.observe(record, True)
    manager(doc, 0)
    var owner = doc._open_event()
    var fragment: Int
    var element: Int
    var text: Int
    var inner: Int
    var hook: Int
    try:
        fragment = doc.insert_xml_fragment(0)
        element = doc.nested_insert_xml_element(700, fragment, 0, "P")
        doc.nested_map_set(700, element, "z", any_int(2))
        doc.nested_map_set(700, element, "a", any_string("A&"))
        text = doc.insert_xml_text(700, fragment, 1, "tail")
        inner = doc.nested_insert_xml_fragment(700, fragment, 2)
        hook = doc.nested_insert_xml_hook(700, inner, 0, "chart")
        doc.nested_map_set(700, hook, "count", any_int(0))
    finally:
        doc._close_event(owner)
    check(len(doc.undo.undo_stack) == 1, "XML transaction is one undo capture")
    check(doc.xml_name(700, element) == "P" and doc.xml_name(700, hook) == "chart", "XML names retain wire case")
    check_step(doc, "0109bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d0000", "<p a=\"A&\" z=\"2\"></p>tail[object Object]", "[]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p a=\\\"A&\\\" z=\\\"2\\\"></p>tail[object Object]\"]}],\"keys\":{}}", "seed")
    doc.nested_map_set(700, hook, "count", any_int(1))
    check_step(doc, "010abc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d0101bc05010b01", "<p a=\"A&\" z=\"2\"></p>tail[object Object]", "[0,2,0]", "{\"count\":{\"action\":\"update\",\"oldValue\":0}}", "hook-update")
    _ = doc.nested_insert_xml_element(700, element, 0, "B")
    check_step(doc, "010bbc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014201bc05010b01", "<p a=\"A&\" z=\"2\"><b></b></p>tail[object Object]", "[0,0]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<b></b>\"]}],\"keys\":{}}", "element-child")
    _ = doc.nested_insert_xml_fragment(700, inner, 1)
    check_step(doc, "010cbc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0401bc05010b01", "<p a=\"A&\" z=\"2\"><b></b></p>tail[object Object]", "[0,2]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"retain\":1},{\"insert\":[\"\"]}],\"keys\":{}}", "fragment-child")
    _ = doc.insert_xml_text(700, inner, 2, "F")
    check_step(doc, "010ebc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014601bc05010b01", "<p a=\"A&\" z=\"2\"><b></b></p>tail[object Object]F", "[0,2]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"retain\":2},{\"insert\":[\"F\"]}],\"keys\":{}}", "text-under-fragment")
    _ = doc.insert_xml_text(700, element, 1, "P")
    check_step(doc, "0110bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015001bc05010b01", "<p a=\"A&\" z=\"2\"><b></b>P</p>tail[object Object]F", "[0,0]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"retain\":1},{\"insert\":[\"P\"]}],\"keys\":{}}", "text-under-element")
    _ = doc.nested_insert_xml_hook(700, element, 2, "video")
    check_step(doc, "0111bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f01bc05010b01", "<p a=\"A&\" z=\"2\"><b></b>P[object Object]</p>tail[object Object]F", "[0,0]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"retain\":2},{\"insert\":[{}]}],\"keys\":{}}", "hook-under-element")
    _ = doc.nested_insert_xml_hook(700, inner, 3, "audio")
    check_step(doc, "0112bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f01bc05010b01", "<p a=\"A&\" z=\"2\"><b></b>P[object Object]</p>tail[object Object]F[object Object]", "[0,2]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"retain\":3},{\"insert\":[{}]}],\"keys\":{}}", "hook-under-fragment")
    _ = doc.nested_insert_xml_element(700, element, 3, "I")
    check_step(doc, "0113bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014901bc05010b01", "<p a=\"A&\" z=\"2\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,0]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"retain\":3},{\"insert\":[\"<i></i>\"]}],\"keys\":{}}", "element-under-element")
    _ = doc.nested_insert_xml_fragment(700, inner, 4)
    check_step(doc, "0114bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc05140401bc05010b01", "<p a=\"A&\" z=\"2\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,2]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"retain\":4},{\"insert\":[\"\"]}],\"keys\":{}}", "fragment-under-fragment")
    doc.nested_map_set(700, element, "z", any_bool(False))
    check_step(doc, "0115bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc0502017901bc050202010b01", "<p a=\"A&\" z=\"false\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,0]", "{\"childListChanged\":false,\"attributesChanged\":[\"z\"],\"delta\":[],\"keys\":{\"z\":{\"action\":\"update\",\"oldValue\":2}}}", "attribute-update")
    doc.nested_map_delete(700, element, "a")
    check_step(doc, "0115bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc0502017901bc050202020b01", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,0]", "{\"childListChanged\":false,\"attributesChanged\":[\"a\"],\"delta\":[],\"keys\":{\"a\":{\"action\":\"delete\",\"oldValue\":\"A&\"}}}", "attribute-delete")
    var body = doc.nested_map_set_type(700, hook, "body", "text")
    check_step(doc, "0116bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc050201792700bc050a04626f64790201bc050202020b01", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,2,0]", "{\"body\":{\"action\":\"add\"}}", "hook-text-type")
    doc.nested_insert(700, body, 0, "note")
    check_step(doc, "0117bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc050201792700bc050a04626f6479020400bc0518046e6f746501bc050202020b01", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,2,0,\"body\"]", "[{\"insert\":\"note\"}]", "hook-text-edit")
    var config = doc.nested_map_set_type(700, hook, "config", "map")
    check_step(doc, "0118bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc050201792700bc050a04626f6479020400bc0518046e6f74652700bc050a06636f6e6669670101bc050202020b01", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,2,0]", "{\"config\":{\"action\":\"add\"}}", "hook-map-type")
    doc.nested_map_set(700, config, "mode", any_string("bar"))
    check_step(doc, "0119bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc050201792700bc050a04626f6479020400bc0518046e6f74652700bc050a06636f6e666967012800bc051d046d6f646501770362617201bc050202020b01", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,2,0,\"config\"]", "{\"mode\":{\"action\":\"add\"}}", "hook-map-edit")
    var values = doc.nested_map_set_type(700, hook, "values", "array")
    check_step(doc, "011abc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc050201792700bc050a04626f6479020400bc0518046e6f74652700bc050a06636f6e666967012800bc051d046d6f64650177036261722700bc050a0676616c7565730001bc050202020b01", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,2,0]", "{\"values\":{\"action\":\"add\"}}", "hook-array-type")
    var items = List[AnyValue]()
    items.append(any_int(1))
    items.append(any_string("x"))
    doc.nested_insert_any(700, values, 0, items)
    check_step(doc, "011bbc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc050201792700bc050a04626f6479020400bc0518046e6f74652700bc050a06636f6e666967012800bc051d046d6f64650177036261722700bc050a0676616c756573000800bc051f027d0177017801bc050202020b01", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,2,0,\"values\"]", "[{\"insert\":[1,\"x\"]}]", "hook-array-edit")
    doc.nested_map_delete(700, hook, "count")
    check_step(doc, "011abc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74027d007d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc050201792700bc050a04626f6479020400bc0518046e6f74652700bc050a06636f6e666967012800bc051d046d6f64650177036261722700bc050a0676616c756573000800bc051f027d0177017801bc050202020b02", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,2,0]", "{\"count\":{\"action\":\"delete\",\"oldValue\":1}}", "hook-delete-key")
    undo(doc)
    check_step(doc, "011cbc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc050201792700bc050a04626f6479020400bc0518046e6f74652700bc050a06636f6e666967012800bc051d046d6f64650177036261722700bc050a0676616c756573000800bc051f027d01770178a8bc050c017d0101bc050202020b02", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,2,0]", "{\"count\":{\"action\":\"add\"}}", "hook-undo-key", False)
    doc.nested_delete(700, inner, 0, 1)
    check_step(doc, "011cbc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc050201792700bc050a04626f6479020400bc0518046e6f74652700bc050a06636f6e666967012800bc051d046d6f64650177036261722700bc050a0676616c756573000800bc051f027d01770178a8bc050c017d0101bc050302020a03180b", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tailF[object Object]", "[0,2]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"delete\":1}],\"keys\":{}}", "delete-nested-hook")
    undo(doc)
    check_step(doc, "0124bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc050201792700bc050a04626f6479020400bc0518046e6f74652700bc050a06636f6e666967012800bc051d046d6f64650177036261722700bc050a0676616c756573000800bc051f027d01770178a8bc050c017d0147bc050a050563686172742700bc052304626f6479020400bc0524046e6f74652700bc052306636f6e666967012800bc0529046d6f64650177036261722700bc05230676616c756573000800bc052b027d017701782800bc052305636f756e74017d0101bc050302020a03180b", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,2]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[{\"body\":\"note\",\"config\":{\"mode\":\"bar\"},\"values\":[1,\"x\"],\"count\":1}]}],\"keys\":{}}", "undo-nested-hook", False)
    redo(doc)
    check_step(doc, "0124bc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc050201792700bc050a04626f6479020400bc0518046e6f74652700bc050a06636f6e666967012800bc051d046d6f64650177036261722700bc050a0676616c756573000800bc051f027d01770178a8bc050c017d0147bc050a050563686172742700bc052304626f6479020400bc0524046e6f74652700bc052306636f6e666967012800bc0529046d6f64650177036261722700bc05230676616c756573000800bc052b027d017701782800bc052305636f756e74017d0101bc050302020a031817", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tailF[object Object]", "[0,2]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"delete\":1}],\"keys\":{}}", "redo-nested-hook", False)
    undo(doc)
    check_step(doc, "012cbc0500070104726f6f74040700bc05000301502800bc0501017a017d022800bc05010161017702412687bc0501060400bc0504047461696c87bc0504040700bc0509050563686172742800bc050a05636f756e74017d00a8bc050b017d010700bc050103014287bc050a0487bc050e060400bc050f014687bc050d060400bc0511015087bc05110505766964656f87bc050f0505617564696f87bc051303014987bc051404a8bc050201792700bc050a04626f6479020400bc0518046e6f74652700bc050a06636f6e666967012800bc051d046d6f64650177036261722700bc050a0676616c756573000800bc051f027d01770178a8bc050c017d0147bc050a050563686172742700bc052304626f6479020400bc0524046e6f74652700bc052306636f6e666967012800bc0529046d6f64650177036261722700bc05230676616c756573000800bc052b027d017701782800bc052305636f756e74017d0147bc0523050563686172742700bc052f04626f6479020400bc0530046e6f74652700bc052f06636f6e666967012800bc0535046d6f64650177036261722700bc052f0676616c756573000800bc0537027d017701782800bc052f05636f756e74017d0101bc050302020a031817", "<p z=\"false\"><b></b>P[object Object]<i></i></p>tail[object Object]F[object Object]", "[0,2]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[{\"body\":\"note\",\"config\":{\"mode\":\"bar\"},\"values\":[1,\"x\"],\"count\":1}]}],\"keys\":{}}", "undo-again", False)
    var restored = doc.store.follow_redone(700, hook)
    check(doc.xml_name(restored.client, restored.clock) == "chart", "undo preserves hook name")
    check(doc.nested_map_get(restored.client, restored.clock, "count").number == 1, "undo preserves hook values")
    var restored_body = doc.store.follow_redone(700, body)
    check(doc.nested_to_string(restored_body.client, restored_body.clock) == "note", "undo restores hook descendants")


def check_array_xml() raises:
    var doc = Doc(711, "root", "array", gc=False)

    doc.apply_update(from_hex("0101c60500070104726f6f740400"))
    _ = doc.observe(record, True)
    manager(doc, 0)
    _ = doc.nested_insert_xml_element(710, 0, 0, "P")
    check(doc.to_json() == "[\"<p></p>\"]", "nested-element array JSON: " + doc.to_json())
    check_event(doc, "[0]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p></p>\"]}],\"keys\":{}}", "nested-element")
    _ = doc.insert_xml_text(710, 0, 1, "tail")
    check(doc.to_json() == "[\"<p></p>tail\"]", "nested-text array JSON: " + doc.to_json())
    check_event(doc, "[0]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"retain\":1},{\"insert\":[\"tail\"]}],\"keys\":{}}", "nested-text")
    _ = doc.nested_insert_xml_fragment(710, 0, 2)
    check(doc.to_json() == "[\"<p></p>tail\"]", "nested-fragment array JSON: " + doc.to_json())
    check_event(doc, "[0]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"retain\":2},{\"insert\":[\"\"]}],\"keys\":{}}", "nested-fragment")
    _ = doc.nested_insert_xml_hook(710, 0, 3, "chart")
    check(doc.to_json() == "[\"<p></p>tail[object Object]\"]", "nested-hook array JSON: " + doc.to_json())
    check_event(doc, "[0]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"retain\":3},{\"insert\":[{}]}],\"keys\":{}}", "nested-hook")
    undo(doc)
    check(doc.to_json() == "[\"<p></p>tail\"]", "nested-undo array JSON: " + doc.to_json())
    check_event(doc, "[0]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"retain\":3},{\"delete\":1}],\"keys\":{}}", "nested-undo")
    redo(doc)
    check(doc.to_json() == "[\"<p></p>tail[object Object]\"]", "nested-redo array JSON: " + doc.to_json())
    check_event(doc, "[0]", "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"retain\":3},{\"insert\":[{}]}],\"keys\":{}}", "nested-redo")
    check(len(doc.undo.undo_stack) == 4, "nested XML wrappers capture under array root")


def reject_insert(mut doc: Doc, parent: Int, index: Int) raises:
    var before = doc.store.state(720)
    var captures = len(doc.undo.undo_stack)
    var rejected = False
    try:
        _ = doc.nested_insert_xml_element(720, parent, index, "BAD")
    except:
        rejected = True
    check(rejected, "invalid XML element insertion rejected")
    rejected = False
    try:
        _ = doc.nested_insert_xml_fragment(720, parent, index)
    except:
        rejected = True
    check(rejected, "invalid XML fragment insertion rejected")
    rejected = False
    try:
        _ = doc.nested_insert_xml_hook(720, parent, index, "bad")
    except:
        rejected = True
    check(rejected, "invalid XML hook insertion rejected")
    rejected = False
    try:
        _ = doc.insert_xml_text(720, parent, index, "BAD")
    except:
        rejected = True
    check(rejected, "invalid XML text insertion rejected")
    check(doc.store.state(720) == before, "invalid XML insertions preserve clocks")
    check(len(doc.undo.undo_stack) == captures, "invalid XML insertions preserve history")


def check_invalid() raises:
    var doc = Doc(720, "root", "xml", gc=False)
    var parent = doc.insert_xml_fragment(0)
    var text = doc.insert_xml_text(720, parent, 0, "abc")
    var hook = doc.nested_insert_xml_hook(720, parent, 1, "chart")
    manager(doc, 0)
    reject_insert(doc, parent, -1)
    reject_insert(doc, parent, 3)
    reject_insert(doc, text, 0)
    reject_insert(doc, text + 1, 0)
    reject_insert(doc, hook, 0)
    reject_insert(doc, 99999, 0)
    doc.delete(0, 1)
    reject_insert(doc, parent, 0)


def main() raises:
    var minimum = Int(-9223372036854775807) - 1
    check(xml_any_string(AnyValue(122, minimum, String())) == "-9223372036854775808", "XML BigInt minimum coercion")
    check_rich_wire()
    check_local_xml()
    check_array_xml()
    check_invalid()
    print("XML rich tests passed: 30 wire imports, 30 editing checkpoints, 60 native events, 28 invalid insertions")

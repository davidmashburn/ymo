"""Historical typed deltas compared with pinned Yjs 13.6.33.

Each expected result is lib0 writeAny(toDelta(...)), retaining non-JSON values.
Source v2 bytes and root selection must remain unchanged, including virtual
snapshot cuts through a non-BMP character. Fixtures use retained history.
"""
from std.collections import List, Optional
from ymo.any import AnyValue, any_array, any_bigint, any_bytes, any_f64, any_int
from ymo.any import any_null, any_object, any_string, any_undefined, encode_any_payload
from ymo.any import _from_hex, _to_hex
from ymo.doc import DELTA_INSERT, SNAP_VALUE, Doc, Target, TextChange, decode_snapshot
from ymo.delta import text_delta, text_delta_previous, text_delta_snapshot
from ymo.id import ID
from ymo.utf16 import utf16_length


def check(ok: Bool, message: String) raises:
    if not ok:
        raise Error(message)


def custom_change(kind: String, id: ID) raises -> AnyValue:
    return any_object(
        ["type", "user", "clock", "payload", "extra"],
        [any_string(kind), any_int(id.client), any_int(id.clock),
         any_bytes([UInt8(0), UInt8(255)]),
         any_object(["u", "n", "b"], [any_undefined(), any_f64("7ff8000000000000"), any_bigint(42)])],
    )


def undefined_change(kind: String, id: ID) raises -> AnyValue:
    return any_undefined()


def null_change(kind: String, id: ID) raises -> AnyValue:
    return any_null()


def delta_hex(ops: List[TextChange]) raises -> String:
    var result = List[AnyValue]()
    for op in ops:
        check(op.action == DELTA_INSERT, "historical delta contains edit action")
        var value = any_string(op.text)
        if op.embed:
            check(op.embed.value().kind == SNAP_VALUE, "unexpected shared embed in Any oracle")
            check(op.length == 1, "historical embed length")
            value = op.embed.value().value
        else:
            check(op.length == utf16_length(op.text), "historical UTF16 length")
        var keys = List[String]()
        var values = List[AnyValue]()
        keys.append("insert")
        values.append(value)
        if len(op.attributes) > 0:
            var mark_keys = List[String]()
            var mark_values = List[AnyValue]()
            for key in op.attributes:
                mark_keys.append(key)
                mark_values.append(op.attributes[key])
            keys.append("attributes")
            values.append(any_object(mark_keys, mark_values))
        result.append(any_object(keys, values))
    return encode_any_payload([any_array(result)])



def check_history() raises:
    var doc = Doc(6000, "body", "text", gc=False)
    doc.apply_update_v2(_from_hex("000300030b03e90f1b0d000206030044080303044c1058080a01044a00140048130600860084018601c602c400c6024600c602c45945626f6479626f6c6474616761f09f988062626f6c64746167636f6c6f72626f6c6474616758636f6c6f72626f6c64746167657874726174616765787472617461677461696c440043000104030504030105040305030503040101000001120078760104636f64657d017e7e77037265647e7e7e78760104636f64657d01760205756e7365747f016e7b7ff8000000000000760104636f64657d027e760104636f64657d0101e90703000404010403"))
    var target = Target("body")
    doc.select_root("unrelated", "map")
    var before = _to_hex(doc.encode_update_v2())
    var snap_0 = decode_snapshot(_from_hex("0001e90708"))
    var result_0 = text_delta_snapshot(doc, snap_0, target)
    check(delta_hex(result_0) == "7501760206696e73657274770661f09f9880620a61747472696275746573760204626f6c647803746167760104636f64657d01", "history/old JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "history/old mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "history/old changed root selection")
    var snap_1 = decode_snapshot(_from_hex("01e9070300020302090101e90713"))
    var result_1 = text_delta_snapshot(doc, snap_1, target)
    check(delta_hex(result_1) == "7503760206696e736572747701610a617474726962757465737602056578747261760205756e7365747f016e7b7ff800000000000003746167760104636f64657d02760206696e736572747701580a61747472696275746573760105636f6c6f727703726564760206696e736572747701620a61747472696275746573760204626f6c647803746167760104636f64657d01", "history/recent JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "history/recent mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "history/recent changed root selection")
    var snap_2 = decode_snapshot(_from_hex("01e9070300020302090101e90713"))
    var previous_2 = decode_snapshot(_from_hex("0001e90708"))
    var result_2 = text_delta_snapshot(doc, snap_2, previous_2, target)
    check(delta_hex(result_2) == "7504760206696e736572747701610a617474726962757465737602056578747261760205756e7365747f016e7b7ff800000000000003746167760104636f64657d02760206696e736572747704f09f98800a617474726962757465737603056578747261760205756e7365747f016e7b7ff800000000000003746167760104636f64657d0207796368616e676576010474797065770772656d6f766564760206696e736572747701580a61747472696275746573760207796368616e6765760104747970657705616464656405636f6c6f727703726564760206696e736572747701620a61747472696275746573760204626f6c647803746167760104636f64657d01", "history/pair JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "history/pair mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "history/pair changed root selection")
    var snap_3 = decode_snapshot(_from_hex("0001e90708"))
    var previous_3 = decode_snapshot(_from_hex("01e9070300020302090101e90713"))
    var result_3 = text_delta_snapshot(doc, snap_3, previous_3, target)
    check(delta_hex(result_3) == "7504760206696e736572747701610a61747472696275746573760204626f6c647803746167760104636f64657d01760206696e736572747704f09f98800a61747472696275746573760304626f6c647803746167760104636f64657d0107796368616e67657601047479706577056164646564760206696e736572747701580a61747472696275746573760304626f6c647803746167760104636f64657d0107796368616e676576010474797065770772656d6f766564760206696e736572747701620a61747472696275746573760204626f6c647803746167760104636f64657d01", "history/reverse JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "history/reverse mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "history/reverse changed root selection")
    var snap_4 = decode_snapshot(_from_hex("01e9070300020302090101e90713"))
    var previous_4 = decode_snapshot(_from_hex("0001e90708"))
    var result_4 = text_delta_snapshot(doc, snap_4, previous_4, target, compute_ychange=custom_change)
    check(delta_hex(result_4) == "7504760206696e736572747701610a617474726962757465737602056578747261760205756e7365747f016e7b7ff800000000000003746167760104636f64657d02760206696e736572747704f09f98800a617474726962757465737603056578747261760205756e7365747f016e7b7ff800000000000003746167760104636f64657d0207796368616e676576050474797065770772656d6f76656404757365727da90f05636c6f636b7d03077061796c6f6164740200ff056578747261760301757f016e7b7ff800000000000001627a000000000000002a760206696e736572747701580a61747472696275746573760207796368616e6765760504747970657705616464656404757365727da90f05636c6f636b7d0b077061796c6f6164740200ff056578747261760301757f016e7b7ff800000000000001627a000000000000002a05636f6c6f727703726564760206696e736572747701620a61747472696275746573760204626f6c647803746167760104636f64657d01", "history/custom JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "history/custom mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "history/custom changed root selection")
    var previous_5 = decode_snapshot(_from_hex("0001e90708"))
    var result_5 = text_delta_previous(doc, previous_5, target)
    check(delta_hex(result_5) == "7504760106696e73657274770561f09f9880760206696e736572747701580a61747472696275746573760205636f6c6f72770372656407796368616e67657601047479706577056164646564760206696e736572747701620a61747472696275746573760204626f6c647803746167760104636f64657d01760206696e7365727477047461696c0a61747472696275746573760304626f6c647803746167760104636f64657d0107796368616e67657601047479706577056164646564", "history/previous JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "history/previous mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "history/previous changed root selection")


def check_surrogate() raises:
    var doc = Doc(6000, "body", "text", gc=False)
    doc.apply_update_v2(_from_hex("000002aa0f000001040e0b626f647941f09f9880424304050101000001010000"))
    var target = Target("body")
    doc.select_root("unrelated", "map")
    var before = _to_hex(doc.encode_update_v2())
    var snap_0 = decode_snapshot(_from_hex("0001ea0702"))
    var result_0 = text_delta_snapshot(doc, snap_0, target)
    check(delta_hex(result_0) == "7501760106696e73657274770441efbfbd", "surrogate/prefix JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "surrogate/prefix mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "surrogate/prefix changed root selection")
    var snap_1 = decode_snapshot(_from_hex("0001ea0704"))
    var previous_1 = decode_snapshot(_from_hex("0001ea0702"))
    var result_1 = text_delta_snapshot(doc, snap_1, previous_1, target)
    check(delta_hex(result_1) == "7502760106696e73657274770441efbfbd760206696e736572747704efbfbd420a61747472696275746573760107796368616e67657601047479706577056164646564", "surrogate/pair JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "surrogate/pair mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "surrogate/pair changed root selection")
    var snap_2 = decode_snapshot(_from_hex("0001ea0704"))
    var previous_2 = decode_snapshot(_from_hex("0001ea0702"))
    var result_2 = text_delta_snapshot(doc, snap_2, previous_2, target, compute_ychange=custom_change)
    check(delta_hex(result_2) == "7502760106696e73657274770441efbfbd760206696e736572747704efbfbd420a61747472696275746573760107796368616e6765760504747970657705616464656404757365727daa0f05636c6f636b7d02077061796c6f6164740200ff056578747261760301757f016e7b7ff800000000000001627a000000000000002a", "surrogate/custom JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "surrogate/custom mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "surrogate/custom changed root selection")


def check_group() raises:
    var doc = Doc(6000, "body", "text", gc=False)
    doc.apply_update_v2(_from_hex("000003eb0f0202010001020504008400c40b07626f64796163620441010101000001030000"))
    var target = Target("body")
    doc.select_root("unrelated", "map")
    var before = _to_hex(doc.encode_update_v2())
    var snap_0 = decode_snapshot(_from_hex("0001eb0703"))
    var previous_0 = decode_snapshot(_from_hex("0000"))
    var result_0 = text_delta_snapshot(doc, snap_0, previous_0, target)
    check(delta_hex(result_0) == "7503760206696e736572747701610a61747472696275746573760107796368616e67657601047479706577056164646564760206696e736572747701620a61747472696275746573760107796368616e67657601047479706577056164646564760206696e736572747701630a61747472696275746573760107796368616e67657601047479706577056164646564", "group/default JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "group/default mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "group/default changed root selection")
    var snap_1 = decode_snapshot(_from_hex("0001eb0703"))
    var previous_1 = decode_snapshot(_from_hex("0000"))
    var result_1 = text_delta_snapshot(doc, snap_1, previous_1, target, compute_ychange=custom_change)
    check(delta_hex(result_1) == "7501760206696e7365727477036162630a61747472696275746573760107796368616e6765760504747970657705616464656404757365727dab0f05636c6f636b7d00077061796c6f6164740200ff056578747261760301757f016e7b7ff800000000000001627a000000000000002a", "group/custom JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "group/custom mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "group/custom changed root selection")
    var snap_2 = decode_snapshot(_from_hex("0001eb0703"))
    var previous_2 = decode_snapshot(_from_hex("0000"))
    var result_2 = text_delta_snapshot(doc, snap_2, previous_2, target, compute_ychange=undefined_change)
    check(delta_hex(result_2) == "7503760206696e736572747701610a61747472696275746573760107796368616e67657f760206696e736572747701620a61747472696275746573760107796368616e67657f760206696e736572747701630a61747472696275746573760107796368616e67657f", "group/undefined JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "group/undefined mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "group/undefined changed root selection")
    var snap_3 = decode_snapshot(_from_hex("0001eb0703"))
    var previous_3 = decode_snapshot(_from_hex("0000"))
    try:
        _ = text_delta_snapshot(doc, snap_3, previous_3, target, compute_ychange=null_change)
    except:
        pass
    else:
        raise Error("group/null expected callback property error")
    check(_to_hex(doc.encode_update_v2()) == before, "group/null mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "group/null changed root selection")


def check_ranges() raises:
    var doc = Doc(6000, "body", "text", gc=False)
    doc.apply_update_v2(_from_hex("000002ac0f000001040d0a626f647961626364656604060101000001010000"))
    var target = Target("body")
    doc.select_root("unrelated", "map")
    var before = _to_hex(doc.encode_update_v2())
    var snap_0 = decode_snapshot(_from_hex("01ec07020102040101ec0706"))
    var result_0 = text_delta_snapshot(doc, snap_0, target)
    check(delta_hex(result_0) == "7501760106696e736572747703616466", "ranges/single JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "ranges/single mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "ranges/single changed root selection")
    var snap_1 = decode_snapshot(_from_hex("01ec07020102040101ec0706"))
    var previous_1 = decode_snapshot(_from_hex("0001ec0706"))
    var result_1 = text_delta_snapshot(doc, snap_1, previous_1, target)
    check(delta_hex(result_1) == "7505760106696e73657274770161760206696e73657274770262630a61747472696275746573760107796368616e676576010474797065770772656d6f766564760106696e73657274770164760206696e736572747701650a61747472696275746573760107796368616e676576010474797065770772656d6f766564760106696e73657274770166", "ranges/pair JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "ranges/pair mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "ranges/pair changed root selection")
    var snap_2 = decode_snapshot(_from_hex("01ec07020102040101ec0706"))
    var previous_2 = decode_snapshot(_from_hex("0001ec0706"))
    var result_2 = text_delta_snapshot(doc, snap_2, previous_2, target, compute_ychange=undefined_change)
    check(delta_hex(result_2) == "7503760106696e73657274770161760206696e7365727477036263640a61747472696275746573760107796368616e67657f760206696e73657274770265660a61747472696275746573760107796368616e67657f", "ranges/undefined JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "ranges/undefined mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "ranges/undefined changed root selection")


def check_embed() raises:
    var doc = Doc(6000, "body", "text", gc=False)
    doc.apply_update_v2(_from_hex("000003ed0f05040002000402040009040085008400c500c40b07626f647961625804410101010000010500760201767a000000000000000103726177740107760201767a00000000000000020372617774010801ed07010001"))
    var target = Target("body")
    doc.select_root("unrelated", "map")
    var before = _to_hex(doc.encode_update_v2())
    var snap_0 = decode_snapshot(_from_hex("0001ed0703"))
    var result_0 = text_delta_snapshot(doc, snap_0, target)
    check(delta_hex(result_0) == "7503760106696e73657274770161760106696e73657274760201767a000000000000000103726177740107760106696e73657274770162", "embed/old JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "embed/old mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "embed/old changed root selection")
    var snap_1 = decode_snapshot(_from_hex("01ed0701000201ed0705"))
    var previous_1 = decode_snapshot(_from_hex("0001ed0703"))
    var result_1 = text_delta_snapshot(doc, snap_1, previous_1, target)
    check(delta_hex(result_1) == "7505760206696e736572747701610a61747472696275746573760107796368616e676576010474797065770772656d6f766564760206696e73657274760201767a0000000000000001037261777401070a61747472696275746573760107796368616e676576010474797065770772656d6f766564760206696e73657274760201767a0000000000000002037261777401080a61747472696275746573760107796368616e676576010474797065770772656d6f766564760206696e736572747701580a61747472696275746573760107796368616e67657601047479706577056164646564760106696e73657274770162", "embed/pair JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "embed/pair mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "embed/pair changed root selection")
    var snap_2 = decode_snapshot(_from_hex("01ed0701000201ed0705"))
    var previous_2 = decode_snapshot(_from_hex("0001ed0703"))
    var result_2 = text_delta_snapshot(doc, snap_2, previous_2, target, compute_ychange=custom_change)
    check(delta_hex(result_2) == "7505760206696e736572747701610a61747472696275746573760107796368616e676576050474797065770772656d6f76656404757365727dad0f05636c6f636b7d00077061796c6f6164740200ff056578747261760301757f016e7b7ff800000000000001627a000000000000002a760206696e73657274760201767a0000000000000001037261777401070a61747472696275746573760107796368616e676576050474797065770772656d6f76656404757365727dad0f05636c6f636b7d00077061796c6f6164740200ff056578747261760301757f016e7b7ff800000000000001627a000000000000002a760206696e73657274760201767a0000000000000002037261777401080a61747472696275746573760107796368616e676576050474797065770772656d6f76656404757365727dad0f05636c6f636b7d00077061796c6f6164740200ff056578747261760301757f016e7b7ff800000000000001627a000000000000002a760206696e736572747701580a61747472696275746573760107796368616e6765760504747970657705616464656404757365727dad0f05636c6f636b7d04077061796c6f6164740200ff056578747261760301757f016e7b7ff800000000000001627a000000000000002a760106696e73657274770162", "embed/custom JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "embed/custom mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "embed/custom changed root selection")


def check_manual() raises:
    var doc = Doc(6000, "body", "text", gc=False)
    doc.apply_update_v2(_from_hex("000300030103ee0f0503000303000b0600860084008601850084241c626f6479796368616e6765626f6c6461796368616e6765626f6c646204070401070401010100000107007601047479706577066d616e75616c787e7e760101767d0100"))
    var target = Target("body")
    doc.select_root("unrelated", "map")
    var before = _to_hex(doc.encode_update_v2())
    var result_0 = text_delta(doc, target)
    check(delta_hex(result_0) == "7503760206696e736572747701610a61747472696275746573760104626f6c6478760106696e73657274760101767d01760106696e73657274770162", "manual/current JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "manual/current mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "manual/current changed root selection")
    var snap_1 = decode_snapshot(_from_hex("0001ee0707"))
    var result_1 = text_delta_snapshot(doc, snap_1, target)
    check(delta_hex(result_1) == "7503760206696e736572747701610a61747472696275746573760104626f6c6478760106696e73657274760101767d01760106696e73657274770162", "manual/snapshot JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "manual/snapshot mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "manual/snapshot changed root selection")


def check_deleted_nested() raises:
    var doc = Doc(6000, "items", "array", gc=False)
    doc.apply_update_v2(_from_hex("0002000203ef0f020300020c0007070006008400861c176974656d737374796c65676f6e65f09f98807374796c654500060503010000010600010400760201757f01627a00000000000000087e01ef07010008"))
    var target = Target("items", 1007, 0)
    doc.select_root("unrelated", "map")
    var before = _to_hex(doc.encode_update_v2())
    var snap_0 = decode_snapshot(_from_hex("0001ef0709"))
    var result_0 = text_delta_snapshot(doc, snap_0, target)
    check(delta_hex(result_0) == "7501760206696e736572747708676f6e65f09f98800a617474726962757465737601057374796c65760201757f01627a0000000000000008", "deleted_nested/old JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "deleted_nested/old mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "deleted_nested/old changed root selection")
    var snap_1 = decode_snapshot(_from_hex("01ef0701000901ef0709"))
    var previous_1 = decode_snapshot(_from_hex("0001ef0709"))
    var result_1 = text_delta_snapshot(doc, snap_1, previous_1, target)
    check(delta_hex(result_1) == "7501760206696e736572747708676f6e65f09f98800a61747472696275746573760107796368616e676576010474797065770772656d6f766564", "deleted_nested/removed JS typed delta")
    check(_to_hex(doc.encode_update_v2()) == before, "deleted_nested/removed mutated source")
    check(doc.store.root == "unrelated" and doc.kind == "map", "deleted_nested/removed changed root selection")


def main() raises:
    check_history()
    check_surrogate()
    check_group()
    check_ranges()
    check_embed()
    check_manual()
    check_deleted_nested()

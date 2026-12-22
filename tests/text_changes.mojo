"""Typed observer deltas from Yjs 13.6.33 transactions, including values JSON loses."""
from std.collections import Dict, List
from ymo import Doc
from ymo.any import ANY_BIGINT, any_bytes_data, any_child, any_is_undefined, any_null
from ymo.any import any_object, any_bigint, _from_hex, _to_hex
from ymo.doc import Event, Transaction, Target, SNAP_TYPE, DELTA_INSERT, DELTA_RETAIN, DELTA_DELETE
from ymo.doc import last_transaction, AFTER_TRANSACTION


def check(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if not txn.has_origin:
        return
    var ops = event.text_delta.copy()
    if txn.origin == "insert":
        if len(ops) != 1 or ops[0].action != DELTA_INSERT or ops[0].length != 4 or ops[0].text != "A🙂B" or ops[0].embed:
            raise Error("UTF-16 insert")
        var a = ops[0].attributes.copy()
        if a["k"].tag != ANY_BIGINT or a["k"].number != 12 or _to_hex(any_bytes_data(a["p"])) != "00ff":
            raise Error("insert attributes")
        if any_child(a["misc"], 0).text != "7ff8000000000000" or not any_is_undefined(any_child(a["misc"], 1)):
            raise Error("nested NaN and undefined")
    elif txn.origin == "format":
        if len(ops) != 2 or ops[0].action != DELTA_RETAIN or ops[0].length != 1 or len(ops[0].attributes):
            raise Error("leading retain")
        if ops[1].action != DELTA_RETAIN or ops[1].length != 2 or len(ops[1].attributes) != 2:
            raise Error("format span")
        var patch = ops[1].attributes.copy()
        if patch["k"].tag != ANY_BIGINT or patch["k"].number != -7 or patch["p"].tag != any_null().tag:
            raise Error("retain replacement and removal")
    elif txn.origin == "embed":
        if len(ops) != 3 or ops[0].length != 3 or ops[1].length != 1 or ops[1].text != "":
            raise Error("countable embed")
        var data = ops[1].embed.value().value
        if any_child(data, 0).number != 42 or _to_hex(any_bytes_data(any_child(data, 1))) != "05":
            raise Error("embedded object")
        if ops[1].attributes["s"].text != "7f800000":
            raise Error("infinite mark")
    elif txn.origin == "delete":
        if len(ops) != 3 or ops[1].action != DELTA_DELETE or ops[1].length != 3:
            raise Error("delete text and embed")
        if ops[2].action != DELTA_RETAIN or ops[2].attributes["k"].number != 12 or ops[2].attributes["s"].tag != any_null().tag:
            raise Error("marks restored after deletion")
    elif txn.origin == "shared":
        if len(ops) != 3 or ops[1].embed.value().kind != SNAP_TYPE or ops[1].embed.value().target.value() != Target("body", 72, 25):
            raise Error("shared embed identity")
    else:
        raise Error("unexpected transaction")
    # A Yjs receiver decodes misc as a distinct object. The sender retains
    # the original reference and omits this last retain from its local event.
    if txn.origin == "embed" or txn.origin == "shared":
        if ops[2].action != DELTA_RETAIN or ops[2].length != 1 or len(ops[2].attributes) != 1 or not any_is_undefined(any_child(ops[2].attributes["misc"], 1)):
            raise Error("restored object on remote receiver")
    meta["direct"] = txn.origin


def verify(phase: String, txn: Transaction, mut meta: Dict[String, String]) raises:
    if phase == AFTER_TRANSACTION and txn.has_origin and meta.get("direct", String()) != txn.origin:
        raise Error("direct observer missing")


def nested(events: List[Event], txn: Transaction, mut meta: Dict[String, String]) raises:
    if len(events) != 1 or events[0].path != "[0]":
        raise Error("nested event path")
    var change = events[0].text_delta[0]
    if change.text != "word" or change.attributes["n"].number != 99:
        raise Error("nested typed delta")
    meta["deep"] = "seen"


def main() raises:
    var doc = Doc(73, "body")
    _ = doc.observe(check)
    _ = doc.observe_transaction(verify)
    # Incremental v2 packets from insert, format, insertEmbed, delete, insertEmbed.
    doc.apply_update_v2(_from_hex("000300030303c80105060003000803000007060086018400861f16626f64796b706d69736341f09f9982426b706d6973630441004400410004010100000107007a000000000000000c740200ff7602016e7b7ff8000000000000016d7f7e7e7e00"), String("insert"))
    doc.apply_update_v2(_from_hex("000300030103c8010704060e4a0e040800040001c607046b706b70410200000001040a7afffffffffffffff97e7a000000000000000c740200ff00"), String("format"))
    doc.apply_update_v2(_from_hex("000300030303c8010d040a1203030318010405c602c500c6130c736b6d697363736b6d69736341000441000400000001070e7c7f8000007e7e760205636f756e747a000000000000002a01707401057e7afffffffffffffff97602016e7b7ff8000000000000016d7f00"), String("embed"))
    doc.apply_update_v2(_from_hex("0000000000000100000000000148020401040a"), String("delete"))
    doc.apply_update_v2(_from_hex("000300030503c80111041a100305030c010605c603c700c61d14666c61676b706d697363666c61676b706d697363044100440041000400010100010915787e7e7e7e7a000000000000000c740200ff7602016e7b7ff8000000000000016d7f0148020401040a"), String("shared"))
    if doc.to_string() != "AB":
        raise Error("observer changed document")
    var parent = Doc(74, "x", "array")
    var target = Target("x", 74, parent.insert_type(0, "xml-text"))
    _ = parent.observe_deep(nested)
    parent.insert_with_attributes(0, "word", any_object(["n"], [any_bigint(99)]), target)
    if last_transaction(parent).meta["deep"] != "seen":
        raise Error("deep observer missing")

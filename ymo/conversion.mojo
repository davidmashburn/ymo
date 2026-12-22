"""Yjs materialization semantics for conversion from the v2 update format."""
from std.collections import List
from ymo.any import AnyValue, any_at, any_bool, any_object, any_to_json, encode_any_payload
from ymo.any import _from_hex, _read_any
from ymo.binary import MAX_SAFE_INTEGER, Reader
from ymo.delete_set import DeleteSet
from ymo.lifecycle import new_guid
from ymo.rle import V2Decoder
from ymo.store import Block, DecodedDelete, DecodedUpdate, Store
from ymo.js_value import _validate_js_assignments
from ymo.js_value import _JsObject, _js_object, _js_normalize, _js_truthy, _js_string, _js_native_string_check


comptime _NATIVE_UTF8_SHORT_LIMIT = 10000


def _normalize_subdoc(mut block: Block) raises:
    var options = any_at(block.payload, 0)
    _validate_js_assignments(options)
    if options.tag == 127 or options.tag == 126:
        raise Error("subdoc options must not be null or undefined")
    var object = _JsObject()
    if options.tag == 118:
        object = _js_object(options, 0)
    var guid = object.find("guid")
    if guid >= 0:
        var value = object.values[guid]
        if value.tag == 126:
            raise Error("subdoc guid must not be null")
        # Unlike encode, TextEncoder.encodeInto requires an actual string.
        _js_native_string_check(value, _NATIVE_UTF8_SHORT_LIMIT)
        block.text = new_guid() if value.tag == 127 else _js_string(value)
    var keys = List[String]()
    var values = List[AnyValue]()
    var gc = object.get("gc")
    if gc.tag != 127 and not _js_truthy(gc):
        keys.append("gc")
        values.append(any_bool(False))
    if _js_truthy(object.get("autoLoad")):
        keys.append("autoLoad")
        values.append(any_bool(True))
    var meta = object.get("meta")
    if meta.tag != 127 and meta.tag != 126:
        keys.append("meta")
        values.append(_js_normalize(meta))
    block.payload = encode_any_payload([any_object(keys, values)])


def _read_deletes(mut decoder: V2Decoder) raises -> DeleteSet:
    var deletes = DeleteSet()
    var clients = decoder.rest.read_varuint()
    for _ in range(clients):
        var client = decoder.rest.read_varuint()
        var ranges = decoder.rest.read_varuint()
        var cursor = 0
        for _ in range(ranges):
            var delta = decoder.rest.read_varuint()
            if delta > MAX_SAFE_INTEGER - cursor:
                raise Error("delete clock exceeds safe integer range")
            var clock = cursor + delta
            var encoded_length = decoder.rest.read_varuint()
            if encoded_length >= MAX_SAFE_INTEGER - clock:
                raise Error("delete range exceeds safe integer range")
            var length = encoded_length + 1
            cursor = clock + length
            deletes.add(client, clock, length)
    return deletes^


def convert_v2_to_v1(update: List[UInt8]) raises -> List[UInt8]:
    var scratch = Store(0, "text")
    var decoder = V2Decoder(update)
    var blocks = scratch._read_blocks_v2(decoder, False)
    var deletes = _read_deletes(decoder)
    if decoder.remaining() != 0 or not decoder.channels_done():
        raise Error("trailing update bytes")
    var decoded = DecodedUpdate()
    for index in range(len(blocks)):
        var block = blocks[index]
        if block.origin_client >= 0 or block.right_origin_client >= 0:
            block.has_parent_sub = False
            block.parent_sub = String()
        if block.kind == 8:
            var values = List[AnyValue]()
            var reader = Reader(_from_hex(block.payload))
            for _ in range(block.length):
                values.append(_js_normalize(_read_any(reader)))
            block.payload = encode_any_payload(values)
        elif block.kind == 5 or block.kind == 6:
            var value = _js_normalize(any_at(block.json_any, 0))
            block.text = any_to_json(value)
        elif block.kind == 9:
            _normalize_subdoc(block)
        decoded.blocks.append(block)
    # Yjs emits delete clients in descending order and retains each range.
    var clients = List[Int]()
    for index in range(len(deletes.clients)):
        var client = deletes.clients[index]
        var at = 0
        while at < len(clients) and clients[at] > client:
            at += 1
        clients.insert(at, client)
    for index in range(len(clients)):
        var source = deletes._client_index(clients[index])
        for at in range(len(deletes.ranges_by_client[source])):
            var span = deletes.ranges_by_client[source][at]
            decoded.deletes.append(DecodedDelete(clients[index], span.clock, span.length))
    return decoded.encode()

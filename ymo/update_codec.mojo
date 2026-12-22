"""Standalone Yjs update wire codecs. Finalization seals each encoder.

Any and JSON values use AnyValue. V1 JSON projects values with JavaScript JSON.stringify number semantics;
V2 JSON uses the complete lib0 Any wire representation.
"""
from std.collections import List
from ymo.any import AnyValue, _JsonAny, _read_any, any_to_json
from ymo.any import encode_any_payload, write_any_value
from ymo.binary import MAX_SAFE_INTEGER, Buf, Reader
from ymo.id import ID
from ymo.rle import V2Decoder, V2Encoder, _read_string, _write_string


def _check_uint(value: Int) raises:
    if value < 0 or value > MAX_SAFE_INTEGER:
        raise Error("unsigned integer out of range")


def _check_byte(value: Int) raises:
    if value < 0 or value > 255:
        raise Error("byte out of range")


def _write_value(mut buf: Buf, value: AnyValue) raises:
    # Validate the whole representation before appending anything to the stream.
    write_any_value(buf, encode_any_payload([value]))


def _write_buf(mut buf: Buf, value: List[UInt8]) raises:
    buf.write_varuint(len(value))
    buf.write_bytes(value)


def _read_buf(mut reader: Reader) raises -> List[UInt8]:
    var length = reader.read_varuint()
    return reader.read_bytes(length)


struct UpdateEncoderV1:
    var rest_encoder: Buf
    var finalized: Bool
    var result: List[UInt8]

    def __init__(out self):
        self.rest_encoder = Buf()
        self.finalized = False
        self.result = List[UInt8]()

    def _open(self) raises:
        if self.finalized:
            raise Error("encoder is finalized")

    def to_uint8_array(mut self) raises -> List[UInt8]:
        if not self.finalized:
            self.result = self.rest_encoder.as_list()
            self.finalized = True
        return self.result.copy()

    def finish(mut self) raises -> List[UInt8]:
        return self.to_uint8_array()

    def reset_ds_cur_val(mut self) raises:
        self._open()

    def write_ds_clock(mut self, clock: Int) raises:
        self._open()
        _check_uint(clock)
        self.rest_encoder.write_varuint(clock)

    def write_ds_len(mut self, length: Int) raises:
        self._open()
        _check_uint(length)
        self.rest_encoder.write_varuint(length)

    def write_left_id(mut self, value: ID) raises:
        self._open()
        _check_uint(value.client)
        _check_uint(value.clock)
        self.rest_encoder.write_varuint(value.client)
        self.rest_encoder.write_varuint(value.clock)

    def write_right_id(mut self, value: ID) raises:
        self._open()
        _check_uint(value.client)
        _check_uint(value.clock)
        self.rest_encoder.write_varuint(value.client)
        self.rest_encoder.write_varuint(value.clock)

    def write_client(mut self, client: Int) raises:
        self._open()
        _check_uint(client)
        self.rest_encoder.write_varuint(client)

    def write_info(mut self, info: Int) raises:
        self._open()
        _check_byte(info)
        self.rest_encoder.write_byte(info)

    def write_type_ref(mut self, type_ref: Int) raises:
        self._open()
        _check_uint(type_ref)
        self.rest_encoder.write_varuint(type_ref)

    def write_len(mut self, length: Int) raises:
        self._open()
        _check_uint(length)
        self.rest_encoder.write_varuint(length)

    def write_string(mut self, value: String) raises:
        self._open()
        _write_string(self.rest_encoder, value)

    def write_key(mut self, key: String) raises:
        self._open()
        _write_string(self.rest_encoder, key)

    def write_parent_info(mut self, is_key: Bool) raises:
        self._open()
        self.rest_encoder.write_varuint(1 if is_key else 0)

    def write_any(mut self, value: AnyValue) raises:
        self._open()
        _write_value(self.rest_encoder, value)

    def write_json(mut self, value: AnyValue) raises:
        self._open()
        _write_string(self.rest_encoder, any_to_json(value))

    def write_buf(mut self, value: List[UInt8]) raises:
        self._open()
        _write_buf(self.rest_encoder, value)

    def write_varuint(mut self, value: Int) raises:
        self._open()
        self.rest_encoder.write_varuint(value)

    def write_byte(mut self, value: Int) raises:
        self._open()
        self.rest_encoder.write_byte(value)

    def write_bytes(mut self, value: List[UInt8]) raises:
        self._open()
        self.rest_encoder.write_bytes(value)


struct UpdateEncoderV2:
    var channels: V2Encoder
    var ds_current: Int
    var rest_encoder: Buf
    var finalized: Bool
    var result: List[UInt8]

    def __init__(out self):
        self.channels = V2Encoder()
        self.ds_current = 0
        self.rest_encoder = Buf()
        self.finalized = False
        self.result = List[UInt8]()

    def _open(self) raises:
        if self.finalized:
            raise Error("encoder is finalized")

    def to_uint8_array(mut self) raises -> List[UInt8]:
        if not self.finalized:
            self.result = self.channels.finish(self.rest_encoder.as_list())
            self.finalized = True
        return self.result.copy()

    def finish(mut self) raises -> List[UInt8]:
        return self.to_uint8_array()

    def reset_ds_cur_val(mut self) raises:
        self._open()
        self.ds_current = 0

    def write_ds_clock(mut self, clock: Int) raises:
        self._open()
        _check_uint(clock)
        if clock < self.ds_current:
            raise Error("delete clock goes backwards")
        self.rest_encoder.write_varuint(clock - self.ds_current)
        self.ds_current = clock

    def write_ds_len(mut self, length: Int) raises:
        self._open()
        _check_uint(length)
        if length == 0 or length > MAX_SAFE_INTEGER - self.ds_current:
            raise Error("invalid delete length")
        self.rest_encoder.write_varuint(length - 1)
        self.ds_current += length

    def write_left_id(mut self, value: ID) raises:
        self._open()
        _check_uint(value.client)
        _check_uint(value.clock)
        self.channels.write_left_id(value.client, value.clock)

    def write_right_id(mut self, value: ID) raises:
        self._open()
        _check_uint(value.client)
        _check_uint(value.clock)
        self.channels.write_right_id(value.client, value.clock)

    def write_client(mut self, client: Int) raises:
        self._open()
        _check_uint(client)
        self.channels.write_client(client)

    def write_info(mut self, info: Int) raises:
        self._open()
        _check_byte(info)
        self.channels.write_info(info)

    def write_type_ref(mut self, type_ref: Int) raises:
        self._open()
        _check_uint(type_ref)
        self.channels.write_type_ref(type_ref)

    def write_len(mut self, length: Int) raises:
        self._open()
        _check_uint(length)
        self.channels.write_len(length)

    def write_string(mut self, value: String) raises:
        self._open()
        self.channels.write_string(value)

    def write_key(mut self, key: String) raises:
        self._open()
        self.channels.write_key(key)

    def write_parent_info(mut self, is_key: Bool) raises:
        self._open()
        self.channels.write_parent_info(is_key)

    def write_any(mut self, value: AnyValue) raises:
        self._open()
        _write_value(self.rest_encoder, value)

    def write_json(mut self, value: AnyValue) raises:
        self._open()
        _write_value(self.rest_encoder, value)

    def write_buf(mut self, value: List[UInt8]) raises:
        self._open()
        _write_buf(self.rest_encoder, value)

    def write_varuint(mut self, value: Int) raises:
        self._open()
        self.rest_encoder.write_varuint(value)

    def write_byte(mut self, value: Int) raises:
        self._open()
        self.rest_encoder.write_byte(value)

    def write_bytes(mut self, value: List[UInt8]) raises:
        self._open()
        self.rest_encoder.write_bytes(value)


struct UpdateDecoderV1:
    var rest_decoder: Reader
    var finalized: Bool

    def __init__(out self, data: List[UInt8]):
        self.rest_decoder = Reader(data)
        self.finalized = False

    def _open(self) raises:
        if self.finalized:
            raise Error("decoder is finalized")

    def remaining(self) -> Int:
        return self.rest_decoder.remaining()

    def done(self) -> Bool:
        return self.rest_decoder.remaining() == 0

    def finish(mut self) raises:
        if not self.done():
            raise Error("unconsumed codec bytes")
        self.finalized = True

    def reset_ds_cur_val(mut self) raises:
        self._open()

    def read_ds_clock(mut self) raises -> Int:
        self._open()
        return self.rest_decoder.read_varuint()

    def read_ds_len(mut self) raises -> Int:
        self._open()
        return self.rest_decoder.read_varuint()

    def read_left_id(mut self) raises -> ID:
        self._open()
        var client = self.rest_decoder.read_varuint()
        var clock = self.rest_decoder.read_varuint()
        return ID(client, clock)

    def read_right_id(mut self) raises -> ID:
        self._open()
        var client = self.rest_decoder.read_varuint()
        var clock = self.rest_decoder.read_varuint()
        return ID(client, clock)

    def read_client(mut self) raises -> Int:
        self._open()
        return self.rest_decoder.read_varuint()

    def read_info(mut self) raises -> Int:
        self._open()
        return self.rest_decoder.read_byte()

    def read_type_ref(mut self) raises -> Int:
        self._open()
        return self.rest_decoder.read_varuint()

    def read_len(mut self) raises -> Int:
        self._open()
        return self.rest_decoder.read_varuint()

    def read_string(mut self) raises -> String:
        self._open()
        return _read_string(self.rest_decoder)

    def read_key(mut self) raises -> String:
        self._open()
        return _read_string(self.rest_decoder)

    def read_parent_info(mut self) raises -> Bool:
        self._open()
        var value = self.rest_decoder.read_varuint()
        if value != 0 and value != 1:
            raise Error("invalid parent info")
        return value == 1

    def read_any(mut self) raises -> AnyValue:
        self._open()
        return _read_any(self.rest_decoder)

    def read_json(mut self) raises -> AnyValue:
        self._open()
        var parser = _JsonAny(_read_string(self.rest_decoder))
        return parser.read()

    def read_buf(mut self) raises -> List[UInt8]:
        self._open()
        return _read_buf(self.rest_decoder)

    def read_varuint(mut self) raises -> Int:
        self._open()
        return self.rest_decoder.read_varuint()

    def read_byte(mut self) raises -> Int:
        self._open()
        return self.rest_decoder.read_byte()

    def read_bytes(mut self, count: Int) raises -> List[UInt8]:
        self._open()
        return self.rest_decoder.read_bytes(count)


struct UpdateDecoderV2:
    var channels: V2Decoder
    var ds_current: Int
    var finalized: Bool

    def __init__(out self, data: List[UInt8]) raises:
        self.channels = V2Decoder(data)
        self.ds_current = 0
        self.finalized = False

    def _open(self) raises:
        if self.finalized:
            raise Error("decoder is finalized")

    def remaining(self) -> Int:
        return self.channels.rest.remaining()

    def done(self) -> Bool:
        return (
            self.channels.rest.remaining() == 0
            and self.channels.channels_done()
            and self.channels.info.count <= 0
            and self.channels.parent_info.count <= 0
        )

    def finish(mut self) raises:
        if not self.done():
            raise Error("unconsumed codec bytes")
        self.finalized = True

    def reset_ds_cur_val(mut self) raises:
        self._open()
        self.ds_current = 0

    def read_ds_clock(mut self) raises -> Int:
        self._open()
        var delta = self.channels.rest.read_varuint()
        if delta > MAX_SAFE_INTEGER - self.ds_current:
            raise Error("delete clock out of range")
        self.ds_current += delta
        return self.ds_current

    def read_ds_len(mut self) raises -> Int:
        self._open()
        var encoded = self.channels.rest.read_varuint()
        if encoded >= MAX_SAFE_INTEGER:
            raise Error("delete length out of range")
        var length = encoded + 1
        if length > MAX_SAFE_INTEGER - self.ds_current:
            raise Error("delete clock out of range")
        self.ds_current += length
        return length

    def read_left_id(mut self) raises -> ID:
        self._open()
        var client = self.channels.read_client()
        var clock = self.channels.read_left_clock()
        return ID(client, clock)

    def read_right_id(mut self) raises -> ID:
        self._open()
        var client = self.channels.read_client()
        var clock = self.channels.read_right_clock()
        return ID(client, clock)

    def read_client(mut self) raises -> Int:
        self._open()
        return self.channels.read_client()

    def read_info(mut self) raises -> Int:
        self._open()
        return self.channels.read_info()

    def read_type_ref(mut self) raises -> Int:
        self._open()
        return self.channels.read_type_ref()

    def read_len(mut self) raises -> Int:
        self._open()
        return self.channels.read_len()

    def read_string(mut self) raises -> String:
        self._open()
        return self.channels.read_string()

    def read_key(mut self) raises -> String:
        self._open()
        return self.channels.read_key()

    def read_parent_info(mut self) raises -> Bool:
        self._open()
        var value = self.channels.read_parent_info()
        if value != 0 and value != 1:
            raise Error("invalid parent info")
        return value == 1

    def read_any(mut self) raises -> AnyValue:
        self._open()
        return _read_any(self.channels.rest)

    def read_json(mut self) raises -> AnyValue:
        self._open()
        return _read_any(self.channels.rest)

    def read_buf(mut self) raises -> List[UInt8]:
        self._open()
        return _read_buf(self.channels.rest)

    def read_varuint(mut self) raises -> Int:
        self._open()
        return self.channels.rest.read_varuint()

    def read_byte(mut self) raises -> Int:
        self._open()
        return self.channels.rest.read_byte()

    def read_bytes(mut self, count: Int) raises -> List[UInt8]:
        self._open()
        return self.channels.rest.read_bytes(count)

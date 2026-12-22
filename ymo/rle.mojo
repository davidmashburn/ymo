from std.collections import List
from ymo.binary import MAX_SAFE_INTEGER, Buf, Reader
from ymo.delete_set import DeleteSet
from ymo.utf16 import split_utf16, utf16_length


comptime _MAX_ENCODED_CLOCK_DELTA = 2 * MAX_SAFE_INTEGER


struct VarInt:
    var value: Int
    var negative: Bool

    def __init__(out self, value: Int, negative: Bool):
        self.value = value
        self.negative = negative


def _write_signed(
    mut buf: Buf, magnitude: Int, negative: Bool, limit: Int = MAX_SAFE_INTEGER
) raises:
    if magnitude < 0 or magnitude > limit:
        raise Error("varint out of range")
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


def _write_varint(mut buf: Buf, value: Int, limit: Int = MAX_SAFE_INTEGER) raises:
    if value < -limit or value > limit:
        raise Error("varint out of range")
    var negative = value < 0
    var magnitude = value
    if negative:
        magnitude = -value
    _write_signed(buf, magnitude, negative, limit)


def _read_varint(mut reader: Reader, limit: Int = MAX_SAFE_INTEGER) raises -> VarInt:
    var first = reader.read_byte()
    var negative = (first & 64) != 0
    var number = first & 63
    if (first & 128) != 0:
        var shift = 6
        while True:
            if shift > 48:
                raise Error("varint too large")
            var byte = reader.read_byte()
            if (byte & 127) > (limit >> shift):
                raise Error("varint too large")
            number |= (byte & 127) << shift
            if number > limit:
                raise Error("varint too large")
            if byte < 128:
                break
            shift += 7
    var signed = number
    if negative and number != 0:
        signed = -number
    return VarInt(signed, negative)


def _low_bit(value: Int) -> Int:
    var magnitude = value
    if magnitude < 0:
        magnitude = -magnitude
    return magnitude % 2


def _floor_div2(value: Int) -> Int:
    if value >= 0:
        return value // 2
    var magnitude = -value
    var quotient = magnitude // 2
    if magnitude % 2 != 0:
        quotient += 1
    return -quotient


def _write_string(mut buf: Buf, value: String) raises:
    var raw = value.as_bytes()
    buf.write_varuint(len(raw))
    for index in range(len(raw)):
        buf.write_byte(Int(raw[index]))


def _read_string(mut reader: Reader) raises -> String:
    var count = reader.read_varuint()
    var raw = reader.read_bytes(count)
    return String(from_utf8=raw[:])


def _slice_utf16(text: String, start: Int, length: Int) raises -> String:
    var tail = split_utf16(text, start).right
    return split_utf16(tail, length).left


def _read_blob(mut reader: Reader) raises -> List[UInt8]:
    var count = reader.read_varuint()
    return reader.read_bytes(count)


def _append_bytes(mut buf: Buf, data: List[UInt8]) raises:
    for index in range(len(data)):
        buf.write_byte(Int(data[index]))


def _write_blob(mut buf: Buf, data: List[UInt8]) raises:
    buf.write_varuint(len(data))
    _append_bytes(buf, data)


struct ByteRleEncoder:
    var buf: Buf
    var value: Int
    var count: Int

    def __init__(out self):
        self.buf = Buf()
        self.value = 0
        self.count = 0

    def write(mut self, value: Int) raises:
        if self.count > 0 and self.value == value:
            self.count += 1
            return
        if self.count > 0:
            self.buf.write_varuint(self.count - 1)
        self.buf.write_byte(value)
        self.value = value
        self.count = 1

    def bytes(self) -> List[UInt8]:
        return self.buf.as_list()


struct ByteRleDecoder:
    var reader: Reader
    var value: Int
    var count: Int

    def __init__(out self, data: List[UInt8]):
        self.reader = Reader(data)
        self.value = 0
        self.count = 0

    def read(mut self) raises -> Int:
        if self.count == 0:
            self.value = self.reader.read_byte()
            if self.reader.remaining() > 0:
                self.count = self.reader.read_varuint() + 1
            else:
                self.count = -1
        self.count -= 1
        return self.value

    def done(self) -> Bool:
        return self.reader.remaining() == 0


struct UintOptRleEncoder:
    var buf: Buf
    var value: Int
    var count: Int

    def __init__(out self):
        self.buf = Buf()
        self.value = 0
        self.count = 0

    def write(mut self, value: Int) raises:
        if self.count > 0 and self.value == value:
            self.count += 1
            return
        self._flush()
        self.count = 1
        self.value = value

    def _flush(mut self) raises:
        if self.count == 0:
            return
        if self.count == 1:
            _write_varint(self.buf, self.value)
        else:
            _write_signed(self.buf, self.value, True)
            self.buf.write_varuint(self.count - 2)
        self.count = 0

    def bytes(mut self) raises -> List[UInt8]:
        self._flush()
        return self.buf.as_list()


struct UintOptRleDecoder:
    var reader: Reader
    var value: Int
    var count: Int

    def __init__(out self, data: List[UInt8]):
        self.reader = Reader(data)
        self.value = 0
        self.count = 0

    def read(mut self) raises -> Int:
        if self.count == 0:
            var parsed = _read_varint(self.reader)
            self.value = parsed.value
            self.count = 1
            if parsed.negative:
                if self.value < 0:
                    self.value = -self.value
                self.count = self.reader.read_varuint() + 2
        self.count -= 1
        return self.value

    def done(self) -> Bool:
        return self.count == 0 and self.reader.remaining() == 0


struct IntDiffOptRleEncoder:
    var buf: Buf
    var state: Int
    var count: Int
    var diff: Int

    def __init__(out self):
        self.buf = Buf()
        self.state = 0
        self.count = 0
        self.diff = 0

    def write(mut self, value: Int) raises:
        if value < 0 or value > MAX_SAFE_INTEGER:
            raise Error("clock out of range")
        if self.diff == value - self.state:
            self.state = value
            self.count += 1
            return
        self._flush()
        self.count = 1
        self.diff = value - self.state
        self.state = value

    def _flush(mut self) raises:
        if self.count == 0:
            return
        var encoded = self.diff * 2
        if self.count != 1:
            encoded += 1
        _write_varint(self.buf, encoded, _MAX_ENCODED_CLOCK_DELTA)
        if self.count > 1:
            self.buf.write_varuint(self.count - 2)
        self.count = 0

    def bytes(mut self) raises -> List[UInt8]:
        self._flush()
        return self.buf.as_list()


struct IntDiffOptRleDecoder:
    var reader: Reader
    var state: Int
    var count: Int
    var diff: Int

    def __init__(out self, data: List[UInt8]):
        self.reader = Reader(data)
        self.state = 0
        self.count = 0
        self.diff = 0

    def read(mut self) raises -> Int:
        if self.count == 0:
            var encoded = _read_varint(self.reader, _MAX_ENCODED_CLOCK_DELTA).value
            var has_count = _low_bit(encoded) == 1
            self.diff = _floor_div2(encoded)
            self.count = 1
            if has_count:
                self.count = self.reader.read_varuint() + 2
        var next_state = self.state + self.diff
        if next_state < 0 or next_state > MAX_SAFE_INTEGER:
            raise Error("invalid clock delta")
        self.state = next_state
        self.count -= 1
        return self.state

    def done(self) -> Bool:
        return self.count == 0 and self.reader.remaining() == 0


struct StringEncoder:
    var text: String
    var lens: UintOptRleEncoder

    def __init__(out self):
        self.text = String()
        self.lens = UintOptRleEncoder()

    def write(mut self, value: String) raises:
        self.text += value
        self.lens.write(utf16_length(value))

    def bytes(mut self) raises -> List[UInt8]:
        var buf = Buf()
        _write_string(buf, self.text)
        _append_bytes(buf, self.lens.bytes())
        return buf.as_list()


struct StringDecoder:
    var text: String
    var lens: UintOptRleDecoder
    var pos: Int
    var length: Int

    def __init__(out self, data: List[UInt8]) raises:
        var reader = Reader(data)
        self.text = _read_string(reader)
        self.length = utf16_length(self.text)
        var rest = reader.read_bytes(reader.remaining())
        self.lens = UintOptRleDecoder(rest)
        self.pos = 0

    def read(mut self) raises -> String:
        var length = self.lens.read()
        if length < 0 or length > self.length - self.pos:
            raise Error("string length exceeds string channel")
        var slice = _slice_utf16(self.text, self.pos, length)
        self.pos += length
        return slice^

    def done(self) -> Bool:
        return self.pos == self.length and self.lens.done()


struct V2Encoder:
    var key_clocks: IntDiffOptRleEncoder
    var key_clock: Int
    var clients: UintOptRleEncoder
    var left_clocks: IntDiffOptRleEncoder
    var right_clocks: IntDiffOptRleEncoder
    var info: ByteRleEncoder
    var strings: StringEncoder
    var parent_info: ByteRleEncoder
    var type_refs: UintOptRleEncoder
    var lengths: UintOptRleEncoder

    def __init__(out self):
        self.key_clocks = IntDiffOptRleEncoder()
        self.key_clock = 0
        self.clients = UintOptRleEncoder()
        self.left_clocks = IntDiffOptRleEncoder()
        self.right_clocks = IntDiffOptRleEncoder()
        self.info = ByteRleEncoder()
        self.strings = StringEncoder()
        self.parent_info = ByteRleEncoder()
        self.type_refs = UintOptRleEncoder()
        self.lengths = UintOptRleEncoder()

    def write_client(mut self, client: Int) raises:
        self.clients.write(client)

    def write_left_id(mut self, client: Int, clock: Int) raises:
        self.clients.write(client)
        self.left_clocks.write(clock)

    def write_right_id(mut self, client: Int, clock: Int) raises:
        self.clients.write(client)
        self.right_clocks.write(clock)

    def write_info(mut self, info: Int) raises:
        self.info.write(info)

    def write_string(mut self, value: String) raises:
        self.strings.write(value)

    def write_parent_info(mut self, is_key: Bool) raises:
        if is_key:
            self.parent_info.write(1)
        else:
            self.parent_info.write(0)

    def write_type_ref(mut self, type_ref: Int) raises:
        self.type_refs.write(type_ref)

    def write_len(mut self, length: Int) raises:
        self.lengths.write(length)

    def write_key(mut self, key: String) raises:
        self.key_clocks.write(self.key_clock)
        self.key_clock += 1
        self.strings.write(key)

    def finish(mut self, rest: List[UInt8]) raises -> List[UInt8]:
        var buf = Buf()
        buf.write_varuint(0)
        _write_blob(buf, self.key_clocks.bytes())
        _write_blob(buf, self.clients.bytes())
        _write_blob(buf, self.left_clocks.bytes())
        _write_blob(buf, self.right_clocks.bytes())
        _write_blob(buf, self.info.bytes())
        _write_blob(buf, self.strings.bytes())
        _write_blob(buf, self.parent_info.bytes())
        _write_blob(buf, self.type_refs.bytes())
        _write_blob(buf, self.lengths.bytes())
        _append_bytes(buf, rest)
        return buf.as_list()


struct V2Decoder:
    var rest: Reader
    var key_clocks: IntDiffOptRleDecoder
    var keys: List[String]
    var clients: UintOptRleDecoder
    var left_clocks: IntDiffOptRleDecoder
    var right_clocks: IntDiffOptRleDecoder
    var info: ByteRleDecoder
    var strings: StringDecoder
    var parent_info: ByteRleDecoder
    var type_refs: UintOptRleDecoder
    var lengths: UintOptRleDecoder

    def __init__(out self, data: List[UInt8]) raises:
        var reader = Reader(data)
        _ = reader.read_varuint()
        var key_clock = _read_blob(reader)
        var client_bytes = _read_blob(reader)
        var left_bytes = _read_blob(reader)
        var right_bytes = _read_blob(reader)
        var info_bytes = _read_blob(reader)
        var string_bytes = _read_blob(reader)
        var parent_bytes = _read_blob(reader)
        var type_bytes = _read_blob(reader)
        var length_bytes = _read_blob(reader)
        var rest_bytes = reader.read_bytes(reader.remaining())
        self.rest = Reader(rest_bytes)
        self.key_clocks = IntDiffOptRleDecoder(key_clock)
        self.keys = List[String]()
        self.clients = UintOptRleDecoder(client_bytes)
        self.left_clocks = IntDiffOptRleDecoder(left_bytes)
        self.right_clocks = IntDiffOptRleDecoder(right_bytes)
        self.info = ByteRleDecoder(info_bytes)
        self.strings = StringDecoder(string_bytes)
        self.parent_info = ByteRleDecoder(parent_bytes)
        self.type_refs = UintOptRleDecoder(type_bytes)
        self.lengths = UintOptRleDecoder(length_bytes)

    def read_varuint(mut self) raises -> Int:
        return self.rest.read_varuint()

    def read_client(mut self) raises -> Int:
        return self.clients.read()

    def read_left_clock(mut self) raises -> Int:
        return self.left_clocks.read()

    def read_right_clock(mut self) raises -> Int:
        return self.right_clocks.read()

    def read_info(mut self) raises -> Int:
        return self.info.read()

    def read_parent_info(mut self) raises -> Int:
        return self.parent_info.read()

    def read_string(mut self) raises -> String:
        return self.strings.read()

    def read_key(mut self) raises -> String:
        var clock = self.key_clocks.read()
        if clock < 0 or clock > len(self.keys):
            raise Error("invalid key clock")
        if clock < len(self.keys):
            return self.keys[clock]
        var key = self.strings.read()
        self.keys.append(key)
        return key

    def read_type_ref(mut self) raises -> Int:
        return self.type_refs.read()

    def read_len(mut self) raises -> Int:
        return self.lengths.read()

    def read_delete_set(mut self) raises -> DeleteSet:
        return DeleteSet.read_v2(self.rest)

    def remaining(self) -> Int:
        return self.rest.remaining()

    def channels_done(self) -> Bool:
        if not self.key_clocks.done():
            return False
        if not self.clients.done():
            return False
        if not self.left_clocks.done():
            return False
        if not self.right_clocks.done():
            return False
        if not self.info.done():
            return False
        if not self.strings.done():
            return False
        if not self.parent_info.done():
            return False
        if not self.type_refs.done():
            return False
        return self.lengths.done()

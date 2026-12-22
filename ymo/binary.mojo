from std.collections import List


comptime MAX_SAFE_INTEGER = 9007199254740991


struct Buf:
    var data: List[UInt8]

    def __init__(out self):
        self.data = List[UInt8]()

    def write_byte(mut self, byte: Int) raises:
        if byte < 0 or byte > 255:
            raise Error("byte out of range")
        self.data.append(UInt8(byte))

    def write_varuint(mut self, value: Int) raises:
        if value < 0 or value > MAX_SAFE_INTEGER:
            raise Error("varuint out of range")
        var remaining = value
        while remaining > 127:
            self.data.append(UInt8((remaining & 127) | 128))
            remaining = remaining // 128
        self.data.append(UInt8(remaining & 127))

    def write_bytes(mut self, bytes: List[UInt8]):
        for byte in bytes:
            self.data.append(byte)

    def as_list(self) -> List[UInt8]:
        return self.data.copy()


struct Reader:
    var data: List[UInt8]
    var index: Int

    def __init__(out self, data: List[UInt8]):
        self.data = data.copy()
        self.index = 0

    def remaining(self) -> Int:
        return len(self.data) - self.index

    def read_byte(mut self) raises -> Int:
        if self.index >= len(self.data):
            raise Error("unexpected end of input")
        var byte = Int(self.data[self.index])
        self.index += 1
        return byte

    def read_varuint(mut self) raises -> Int:
        var result = 0
        var shift = 0
        while True:
            if self.index >= len(self.data):
                raise Error("unexpected end of input")
            var byte = Int(self.data[self.index])
            self.index += 1
            if shift > 49 or (byte & 127) > (MAX_SAFE_INTEGER >> shift):
                raise Error("varuint too large")
            result |= (byte & 127) << shift
            if byte < 128:
                return result
            if shift >= 49:
                raise Error("varuint too large")
            shift += 7

    def read_bytes(mut self, count: Int) raises -> List[UInt8]:
        if count < 0 or count > self.remaining():
            raise Error("unexpected end of input")
        var out = List[UInt8]()
        for _ in range(count):
            out.append(self.data[self.index])
            self.index += 1
        return out^


def bytes_equal(left: List[UInt8], right: List[UInt8]) -> Bool:
    if len(left) != len(right):
        return False
    for i in range(len(left)):
        if left[i] != right[i]:
            return False
    return True

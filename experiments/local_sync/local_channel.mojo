"""Bounded, fragmented Unix stream for cooperating local test processes."""

from std.ffi import external_call
from std.testing import assert_true


comptime MAX_FRAME = 4096
comptime TRUNCATED = -2
comptime INVALID_SIZE = -3


struct Channel:
    var fd: Int32
    var server: Bool

    def __init__(out self, listener: Int32) raises:
        var fd = external_call["local_open", Int32](listener)
        if fd < 0:
            raise Error("cannot open private socket")
        self.fd = fd
        self.server = listener >= 0

    def __deinit__(deinit self):
        _ = external_call["close", Int32](self.fd)

    def send(self, data: List[UInt8]) raises:
        if len(data) == 0 or len(data) > MAX_FRAME:
            raise Error("frame outside trial bounds")
        if not external_call["local_send", Int32](self.fd, data.unsafe_ptr(), len(data)):
            raise Error("frame write failed")

    def read(self, mut data: List[UInt8]) -> Int:
        data.resize(MAX_FRAME, 0)
        return external_call["local_receive", Int](self.fd, data.unsafe_ptr(), len(data))

    def exchange(self, outgoing: List[UInt8]) raises -> List[UInt8]:
        # Use complementary ordering to avoid blocking two simultaneous writers.
        if self.server:
            self.send(outgoing)
        var data = List[UInt8]()
        var count = self.read(data)
        if count < 1:
            raise Error("incomplete or invalid frame")
        data.resize(count, 0)
        if not self.server:
            self.send(outgoing)
        return data^

    def interrupt(self, update: List[UInt8]) raises:
        assert_true(len(update) > 1)
        assert_true(Bool(external_call["local_interrupt", Int32](
            self.fd, UInt32(len(update)), update.unsafe_ptr()
        )))

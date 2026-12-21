from std.collections import List
from ymo.binary import Buf, Reader, bytes_equal


def main() raises:
    var buf0 = Buf()
    buf0.write_varuint(0)
    if not bytes_equal(buf0.as_list(), [0]):
        raise Error("0 encode")
    var reader0 = Reader(buf0.as_list())
    if reader0.read_varuint() != 0:
        raise Error("0 decode")

    var buf127 = Buf()
    buf127.write_varuint(127)
    if not bytes_equal(buf127.as_list(), [127]):
        raise Error("127 encode")

    var buf128 = Buf()
    buf128.write_varuint(128)
    if not bytes_equal(buf128.as_list(), [128, 1]):
        raise Error("128 encode")

    var buf300 = Buf()
    buf300.write_varuint(300)
    if not bytes_equal(buf300.as_list(), [172, 2]):
        raise Error("300 encode")

    var buf_pair = Buf()
    buf_pair.write_varuint(128)
    buf_pair.write_varuint(300)
    var pair_reader = Reader(buf_pair.as_list())
    if pair_reader.read_varuint() != 128:
        raise Error("pair first")
    if pair_reader.read_varuint() != 300:
        raise Error("pair second")
    if pair_reader.remaining() != 0:
        raise Error("pair remaining")

    var empty_reader = Reader(List[UInt8]())
    try:
        _ = empty_reader.read_byte()
    except:
        pass
    else:
        raise Error("read past end")

    var bad_byte = Buf()
    try:
        bad_byte.write_byte(256)
    except:
        pass
    else:
        raise Error("write_byte 256")

    var bad_var = Buf()
    try:
        bad_var.write_varuint(-1)
    except:
        pass
    else:
        raise Error("write_varuint -1")

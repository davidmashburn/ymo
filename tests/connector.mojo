from ymo.doc import Doc, connector, read_update, read_update_v2
from ymo.update_codec import UpdateDecoderV1, UpdateDecoderV2
from ymo.any import AnyValue, any_int
from std.collections import List


def check_payload(value: AnyValue) raises:
    if value.number != 7:
        raise Error("unexpected connector payload")


def main() raises:
    var source = Doc(10)
    var link = connector(source, any_int(9))
    link.doc[].insert(0, "abc")
    link.doc[].delete(1, 1)
    if link.doc[].to_string() != "ac" or link.awareness.number != 9:
        raise Error("connector did not borrow document")
    _ = link.once("connected", check_payload)
    var token = link.on("other", check_payload)
    link.emit("connected", any_int(7))
    if len(link._listeners) != 1:
        raise Error("once")
    link.emit("connected", any_int(0))
    link.off(token)
    link.emit("other", any_int(0))
    _ = link.on("test", check_payload)
    link.destroy()
    link.emit("test", any_int(0))
    if source.to_string() != "ac" or source.is_destroyed:
        raise Error("connector destroyed its document")

    var framed = List[UInt8]()
    framed.append(42)
    framed.extend(source.encode_update())
    framed.append(123)
    var v1 = UpdateDecoderV1(framed)
    var target = Doc(20)
    if v1.read_byte() != 42:
        raise Error("prefix")
    read_update(target, v1, "peer")
    if target.to_string() != "ac" or v1.read_byte() != 123:
        raise Error("framed v1")
    v1.finish()
    try:
        read_update(target, v1)
    except e:
        if String(e) != "decoder is finalized":
            raise e
    else:
        raise Error("reused finalized decoder")
    var data = source.encode_update_v2()
    data.append(124)
    var v2 = UpdateDecoderV2(data)
    var peer = Doc(30)
    read_update_v2(peer, v2)
    if peer.to_string() != "ac" or v2.read_byte() != 124:
        raise Error("framed v2")
    v2.finish()

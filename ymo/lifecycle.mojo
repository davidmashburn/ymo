from std.ffi import external_call
from std.collections import List
from ymo.any import _to_hex


def new_client_id() raises -> Int:
    """Generate the same unsigned 32-bit ID domain as Yjs."""
    var raw = List[UInt8](length=4, fill=0)
    if external_call["getentropy", Int32](raw.unsafe_ptr(), 4) != 0:
        raise Error("could not generate client id")
    var result = 0
    for byte in raw:
        result = (result << 8) | Int(byte)
    return result


def new_guid() raises -> String:
    var raw = List[UInt8](length=16, fill=0)
    if external_call["getentropy", Int32](raw.unsafe_ptr(), 16) != 0:
        raise Error("could not generate document guid")
    raw[6] = (raw[6] & 15) | 64
    raw[8] = (raw[8] & 63) | 128
    var hex = _to_hex(raw)
    return String(hex[byte=0:8]) + "-" + String(hex[byte=8:12]) + "-" + String(hex[byte=12:16]) + "-" + String(hex[byte=16:20]) + "-" + String(hex[byte=20:32])


from ymo.any import AnyValue, any_at, any_bool, any_child, any_key, any_null, any_object
from ymo.store import Block


comptime SUBDOCS = "subdocs"
comptime SYNC = "sync"
comptime LOAD = "load"
comptime DESTROY = "destroy"


struct Subdoc(ImplicitlyCopyable):
    """A parent stores a reference and options. Child edits sync independently."""
    var client: Int
    var clock: Int
    # Local handle replacements keep the wire ID and GUID.
    var generation: Int
    var guid: String
    var collection_id: String
    var gc: Bool
    var auto_load: Bool
    var should_load: Bool
    var meta: AnyValue

    def __init__(out self, block: Block, collection_id: String, local: Bool) raises:
        self.client = block.client
        self.clock = block.clock
        self.generation = 0
        self.guid = block.text
        self.collection_id = collection_id
        self.gc = True
        self.auto_load = False
        self.should_load = local
        self.meta = any_null()
        var opts = any_at(block.payload, 0)
        if opts.tag == 118:
            for index in range(opts.number):
                var key = any_key(opts, index)
                var value = any_child(opts, index)
                if key == "gc":
                    self.gc = value.tag != 121
                elif key == "autoLoad":
                    self.auto_load = value.tag == 120
                elif key == "shouldLoad":
                    self.should_load = value.tag == 120
                elif key == "meta":
                    self.meta = value
        self.should_load = self.should_load or self.auto_load


def subdoc_options(gc: Bool, auto_load: Bool, meta: AnyValue) raises -> AnyValue:
    var keys = List[String]()
    var values = List[AnyValue]()
    if not gc:
        keys.append("gc")
        values.append(any_bool(False))
    if auto_load:
        keys.append("autoLoad")
        values.append(any_bool(True))
    if meta.tag != 126:
        keys.append("meta")
        values.append(meta)
    return any_object(keys, values)


struct DocEvent:
    var kind: String
    var guid: String
    var synced: Bool
    var added: List[Subdoc]
    var removed: List[Subdoc]
    var loaded: List[Subdoc]

    def __init__(out self, kind: String, guid: String, synced: Bool = False):
        self.kind = kind
        self.guid = guid
        self.synced = synced
        self.added = List[Subdoc]()
        self.removed = List[Subdoc]()
        self.loaded = List[Subdoc]()


comptime DocObserver = def(DocEvent) raises thin -> None


struct DocSubscription(ImplicitlyCopyable):
    var token: Int
    var callback: DocObserver

    def __init__(out self, token: Int, callback: DocObserver):
        self.token = token
        self.callback = callback

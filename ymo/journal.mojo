"""Opt-in SQLite provider. Link native/journal.c and libsqlite3."""

from std.ffi import external_call
from ymo.binary import bytes_equal
from ymo.doc import Doc, Edit, Transaction, transact
from ymo.store import SKIP_REF, decode_update

# Yjs update-v1 content references for the flat roots supported here.
comptime _DELETED = 1
comptime _STRING = 4
comptime _ANY = 8


def _check_update(root: String, kind: String, data: List[UInt8]) raises:
    # Inspect the whole packet before integration. Incompatible blocks can
    # be hidden by a dependency gap, deletion or an already known clock.
    if kind != "array" and kind != "text":
        raise Error("journal supports flat arrays and plain text")
    var expected = _ANY if kind == "array" else _STRING
    var decoded = decode_update(data)
    for block in decoded.blocks:
        # A merged packet can skip clocks that will arrive separately.
        # The decoder validates the range. Only real items have a root.
        if block.kind == SKIP_REF:
            continue
        if block.kind != expected and block.kind != _DELETED:
            raise Error("unexpected content for journal root")
        if block.has_parent_sub or block.parent_client >= 0:
            raise Error("journal does not accept keyed or nested content")
        if block.origin_client < 0 and block.right_origin_client < 0 and block.parent != root:
            raise Error("update belongs to another root")



struct Request(ImplicitlyCopyable):
    """Host-owned identity and canonical request bytes, stable across retries."""

    var stream: Int
    var actor: Int
    var command: Int
    var body: String

    def __init__(out self, stream: Int, actor: Int, command: Int, body: String):
        self.stream = stream
        self.actor = actor
        self.command = command
        self.body = body


def _field(value: String) -> String:
    # Byte lengths distinguish embedded delimiters, nulls and Unicode.
    return String(value.byte_length(), ":", value)


def _scope(root: String, kind: String) -> String:
    return _field(root) + _field(kind)


def _intent(root: String, kind: String, edits: List[Edit]) -> String:
    var binding = "L" + _scope(root, kind)
    for edit in edits:
        binding += String(
            _field(edit.op), edit.index, ",", edit.length, ",", edit.parent_client,
            ",", edit.parent_clock, ",", edit.value.tag, ",", edit.value.number,
            ",", _field(edit.text), _field(edit.value.text),
        )
    return binding^


struct Journal:
    var _handle: Int

    def __init__(
        out self, var path: String, *, expected: Int = 0,
        read_only: Bool = False, busy_ms: Int = 2000,
    ) raises:
        if "\0" in path:
            raise Error("invalid database path")
        var c_path = path.as_c_string_span()
        var h = external_call["ymo_open_journal", Int](
            c_path.ptr(), expected, Int(read_only), busy_ms
        )
        if h == 0:
            raise Error("cannot open ymo journal")
        self._handle = h

    def __deinit__(deinit self):
        external_call["ymo_close", NoneType](self._handle)

    def identity(self) -> Int:
        """Opaque workspace discriminator, independent of local sequence."""
        return external_call["ymo_identity", Int](self._handle)

    def head(self) raises -> Int:
        var seq = external_call["ymo_head", Int](self._handle)
        if seq < 0:
            raise Error("unsupported or inconsistent journal")
        return seq

    def prefix(self, through: Int) raises -> Int:
        """Detect accidental divergence of a known workspace at a saved revision."""
        var fingerprint = external_call["ymo_prefix", Int](self._handle, through)
        if fingerprint < 0:
            raise Error("missing or damaged journal prefix")
        return fingerprint

    def audit(self) raises:
        """Check framing and bytes across the full log, including cached history."""
        if not external_call["ymo_audit", Int](self._handle):
            raise Error("unsupported or damaged journal")

    def lookup(self, req: Request) raises -> Int:
        var text = req.body
        var body = text.as_c_string_span()
        var seq = external_call["ymo_lookup", Int](
            self._handle, req.stream, req.actor, req.command,
            body.ptr(), req.body.byte_length(),
        )
        if seq == -2:
            raise Error("conflicting request identity")
        if seq < 0:
            raise Error("cannot read request receipt")
        return seq

    def edit_receipt(
        self, req: Request, root: String, kind: String, edits: List[Edit]
    ) raises -> Int:
        """Check a local operation without applying an unseen request."""
        var seq = self.lookup(req)
        if seq:
            _ = self._binding(req.stream, seq, _intent(root, kind, edits))
        return seq

    def _binding(self, stream: Int, seq: Int, var expected: String) raises -> Bool:
        var n = expected.byte_length()
        var raw = expected.as_c_string_span()
        var status = external_call["ymo_binding", Int](
            self._handle, stream, seq, raw.ptr(), n
        )
        if status < 0:
            raise Error("conflicting edit, origin or document type")
        return status != 0

    def is_remote(self, seq: Int, stream: Int) raises -> Bool:
        """In a two-peer room, suppress echoes for records admitted from the peer."""
        if seq <= 0:
            raise Error("invalid journal sequence")
        return self._binding(stream, seq, "")

    def read(self, seq: Int, stream: Int) raises -> List[UInt8]:
        var buf = List[UInt8](capacity=1)
        var size = external_call["ymo_read", Int](
            self._handle, seq, stream, buf.unsafe_ptr(), Int(0)
        )
        if size < 0:
            raise Error("missing or damaged update")
        if size > 0:
            buf.resize(size, 0)
            if external_call["ymo_read", Int](
                self._handle, seq, stream, buf.unsafe_ptr(), size
            ) != size:
                raise Error("update changed during recovery")
        return buf^

    def restore(
        self, stream: Int, client: Int, root: String, kind: String, through: Int,
        *, use_checkpoint: Bool = True,
    ) raises -> Doc:
        if through < 0 or through > self.head():
            raise Error("revision outside journal")
        _ = self._binding(stream, 0, _scope(root, kind))
        # Retain deleted payloads so replay produces the recorded update bytes.
        var doc = Doc(client, root, kind, gc=False)
        var covered = 0
        if use_checkpoint:
            covered = self._load(stream, through, doc)
        for seq in range(covered + 1, through + 1):
            var data = self.read(seq, stream)
            if len(data):
                doc.apply_update(data)
        # Replay through the ordinary integration path, then discard
        # its transient notifications before handing the replica to a caller.
        doc._root_events.clear()
        doc._transaction = Transaction()
        return doc^

    def _load(self, stream: Int, through: Int, mut doc: Doc) raises -> Int:
        var buf = List[UInt8](capacity=1)
        var size = external_call["ymo_load", Int](
            self._handle, stream, through, buf.unsafe_ptr(), Int(0)
        )
        if size == 0:
            return 0
        buf.resize(size, 0)
        var seq = external_call["ymo_load", Int](
            self._handle, stream, through, buf.unsafe_ptr(), size
        )
        if seq:
            doc.apply_update(buf)
        return seq

    def checkpoint(self, stream: Int, client: Int, root: String, kind: String) raises -> Int:
        """Cache a full update-v1 prefix only when it is self-contained."""
        var seq = self.head()
        if not seq:
            return 0
        # Reuse a verified prefix. Restore falls back to the retained log
        # if the cache is missing, damaged or belongs to another history.
        var doc = self.restore(stream, client, root, kind, seq)
        if len(doc.store.pending) or doc.store.pending_deletes.client_count():
            raise Error("checkpoint would lose pending dependencies")
        var data = doc.encode_update()
        var covered = external_call["ymo_save", Int](
            self._handle, stream, seq, data.unsafe_ptr(), len(data)
        )
        if covered < seq:
            raise Error("cannot save checkpoint")
        return covered

    def receive(
        self, req: Request, base: Int, root: String, kind: String, update: List[UInt8]
    ) raises -> Int:
        """Stage an admitted peer's update. Do not feed this API agent output."""
        var binding = "R" + _scope(root, kind)
        var seq = self.lookup(req)
        if not seq:
            var staged = self.restore(req.stream, req.actor, root, kind, base)
            _check_update(root, kind, update)
            staged.apply_update(update)
            seq = self._append(req, base, update, binding)
        else:
            _ = self._binding(req.stream, seq, binding)
        if not bytes_equal(self.read(seq, req.stream), update):
            raise Error("conflicting peer update")
        return seq

    def _append(
        self, req: Request, base: Int, data: List[UInt8], var binding: String
    ) raises -> Int:
        var text = req.body
        var body = text.as_c_string_span()
        var n = binding.byte_length()
        var raw = binding.as_c_string_span()
        var seq = external_call["ymo_append", Int](
            self._handle, base, req.stream, req.actor, req.command,
            body.ptr(), req.body.byte_length(), data.unsafe_ptr(), len(data), raw.ptr(), n,
        )
        if seq < 0:
            # Resolve races and uncertain commit outcomes by stable identity.
            seq = self.lookup(req)
            if seq == 0:
                raise Error("journal append failed or stale revision")
            _ = self._binding(req.stream, seq, binding)
        return seq

    def edit(
        self, req: Request, base: Int, root: String, kind: String, edits: List[Edit]
    ) raises -> Int:
        """Never mutate the caller's live replica before SQLite commits."""
        var receipt = self.edit_receipt(req, root, kind, edits)
        if receipt:
            return receipt
        var binding = _intent(root, kind, edits)
        # A competing writer can commit an identical request at any point.
        # Stage from the named revision. The locked append checks the base
        # and resolves a competing receipt, even after a stale first lookup.
        var staged = self.restore(req.stream, req.actor, root, kind, base)
        # Even another actor's pending block can refer to a missing clock
        # of this writer. Recover the gap before allocating any local IDs.
        if len(staged.store.pending) or staged.store.pending_deletes.client_count():
            raise Error("synchronize missing dependencies before editing")
        var data = transact(staged, edits)
        _check_update(root, kind, data)
        return self._append(req, base, data, binding)

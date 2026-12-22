"""Deterministic two-peer transport for update-v1 simulations."""

from std.collections import List
from ymo.doc import Doc


def reconcile(mut left: Doc, mut right: Doc) raises:
    # Compute both messages before applying either. Even equal vectors can
    # hide a delete-only change, so always exchange both delete sets.
    var to_right = left.encode_diff(right.encode_state_vector())
    var to_left = right.encode_diff(left.encode_state_vector())
    right.apply_update(to_right)
    left.apply_update(to_left)


struct _Packet:
    var to_right: Bool
    var update: List[UInt8]

    def __init__(out self, to_right: Bool, update: List[UInt8]):
        self.to_right = to_right
        self.update = update.copy()


struct SimulatedLink(Sized):
    """A test queue. Enqueue a second copy for duplication, or drop a packet.

    The caller queues local updates explicitly. A received packet never
    queues an echo. Direction and scheduling stay outside the Yjs bytes.
    """

    var partitioned: Bool
    var _state: Int
    var _queue: List[_Packet]

    def __init__(out self, seed: Int) raises:
        if seed <= 0 or seed >= 2147483647:
            raise Error("seed outside the Park-Miller generator range")
        self.partitioned = False
        self._state = seed
        self._queue = List[_Packet]()
        print("sync seed", seed)

    def __len__(self) -> Int:
        return len(self._queue)

    def send(mut self, update: List[UInt8], *, to_right: Bool):
        self._queue.append(_Packet(to_right, update))

    def _take(mut self) raises -> _Packet:
        if len(self) == 0:
            raise Error("empty sync queue")
        self._state = (self._state * 48271) % 2147483647
        return self._queue.pop(self._state % len(self))

    def drop(mut self) raises:
        var packet = self._take()
        print("drop to_right", packet.to_right, packet.update)

    def deliver(mut self, mut left: Doc, mut right: Doc) raises -> Bool:
        if self.partitioned or len(self) == 0:
            return False
        var packet = self._take()
        print("deliver to_right", packet.to_right, packet.update)
        if packet.to_right:
            right.apply_update(packet.update)
        else:
            left.apply_update(packet.update)
        return True

from std.collections import List
from ymo.binary import Buf, Reader
from ymo.id import ID


struct DeleteRange(ImplicitlyCopyable):
    var clock: Int
    var length: Int

    def __init__(out self, clock: Int, length: Int):
        self.clock = clock
        self.length = length


struct DeleteSet:
    var clients: List[Int]
    var ranges_by_client: List[List[DeleteRange]]

    def __init__(out self):
        self.clients = List[Int]()
        self.ranges_by_client = List[List[DeleteRange]]()

    def _client_index(self, client: Int) -> Int:
        for i in range(len(self.clients)):
            if self.clients[i] == client:
                return i
        return -1

    def add(mut self, client: Int, clock: Int, length: Int) raises:
        if client < 0:
            raise Error("client must be >= 0")
        if clock < 0:
            raise Error("clock must be >= 0")
        if length <= 0:
            raise Error("length must be > 0")
        var idx = self._client_index(client)
        if idx < 0:
            self.clients.append(client)
            var ranges = List[DeleteRange]()
            ranges.append(DeleteRange(clock, length))
            self.ranges_by_client.append(ranges^)
        else:
            self.ranges_by_client[idx].append(DeleteRange(clock, length))

    def sort_and_merge(mut self):
        for i in range(len(self.ranges_by_client)):
            var ranges = self.ranges_by_client[i].copy()
            var n = len(ranges)
            for a in range(n):
                for b in range(a + 1, n):
                    if ranges[b].clock < ranges[a].clock:
                        var tmp = ranges[a]
                        ranges[a] = ranges[b]
                        ranges[b] = tmp
            if n == 0:
                continue
            var merged = List[DeleteRange]()
            var current = ranges[0]
            for k in range(1, n):
                var right = ranges[k]
                if current.clock + current.length >= right.clock:
                    var end_right = right.clock + right.length
                    var end_current = current.clock + current.length
                    var new_len = end_right - current.clock
                    if end_current - current.clock > new_len:
                        new_len = end_current - current.clock
                    current = DeleteRange(current.clock, new_len)
                else:
                    merged.append(current)
                    current = right
            merged.append(current)
            self.ranges_by_client[i] = merged^

    def is_deleted(self, id: ID) -> Bool:
        var idx = self._client_index(id.client)
        if idx < 0:
            return False
        for j in range(len(self.ranges_by_client[idx])):
            var r = self.ranges_by_client[idx][j]
            if id.clock >= r.clock and id.clock < r.clock + r.length:
                return True
        return False

    def client_count(self) -> Int:
        return len(self.clients)

    def write(self, mut buf: Buf) raises:
        var n = len(self.clients)
        buf.write_varuint(n)
        if n == 0:
            return
        var order = List[Int]()
        for i in range(n):
            order.append(i)
        for a in range(n):
            for b in range(a + 1, n):
                if self.clients[order[b]] > self.clients[order[a]]:
                    var tmp = order[a]
                    order[a] = order[b]
                    order[b] = tmp
        for oi in range(n):
            var idx = order[oi]
            var client = self.clients[idx]
            var range_count = len(self.ranges_by_client[idx])
            buf.write_varuint(client)
            buf.write_varuint(range_count)
            for j in range(range_count):
                buf.write_varuint(self.ranges_by_client[idx][j].clock)
                buf.write_varuint(self.ranges_by_client[idx][j].length)

    def encode_v2(self) raises -> List[UInt8]:
        var buf = Buf()
        var n = len(self.clients)
        buf.write_varuint(n)
        if n == 0:
            return buf.as_list()
        var order = List[Int]()
        for i in range(n):
            order.append(i)
        for a in range(n):
            for b in range(a + 1, n):
                if self.clients[order[b]] > self.clients[order[a]]:
                    var tmp = order[a]
                    order[a] = order[b]
                    order[b] = tmp
        for oi in range(n):
            var idx = order[oi]
            var client = self.clients[idx]
            var range_count = len(self.ranges_by_client[idx])
            buf.write_varuint(client)
            buf.write_varuint(range_count)
            var curr = 0
            for j in range(range_count):
                var clock = self.ranges_by_client[idx][j].clock
                var length = self.ranges_by_client[idx][j].length
                if clock < curr:
                    raise Error("delete set clock goes backwards")
                buf.write_varuint(clock - curr)
                curr = clock
                if length <= 0:
                    raise Error("length must be > 0")
                buf.write_varuint(length - 1)
                curr += length
        return buf.as_list()

    @staticmethod
    def read(mut reader: Reader) raises -> DeleteSet:
        var ds = DeleteSet()
        var client_count = reader.read_varuint()
        for _ in range(client_count):
            var client = reader.read_varuint()
            var range_count = reader.read_varuint()
            for _ in range(range_count):
                var clock = reader.read_varuint()
                var length = reader.read_varuint()
                ds.add(client, clock, length)
        return ds^

    @staticmethod
    def read_v2(mut reader: Reader) raises -> DeleteSet:
        var ds = DeleteSet()
        var client_count = reader.read_varuint()
        for _ in range(client_count):
            var curr = 0
            var client = reader.read_varuint()
            var range_count = reader.read_varuint()
            for _ in range(range_count):
                curr += reader.read_varuint()
                var clock = curr
                var length = reader.read_varuint() + 1
                curr += length
                ds.add(client, clock, length)
        return ds^


def merge_delete_sets(left: DeleteSet, right: DeleteSet) raises -> DeleteSet:
    var result = DeleteSet()
    for i in range(len(left.clients)):
        var client = left.clients[i]
        for j in range(len(left.ranges_by_client[i])):
            var r = left.ranges_by_client[i][j]
            result.add(client, r.clock, r.length)
    for i in range(len(right.clients)):
        var client = right.clients[i]
        for j in range(len(right.ranges_by_client[i])):
            var r = right.ranges_by_client[i][j]
            result.add(client, r.clock, r.length)
    result.sort_and_merge()
    return result^


def delete_sets_equal(left: DeleteSet, right: DeleteSet) -> Bool:
    if left.client_count() != right.client_count():
        return False
    for i in range(len(left.clients)):
        var client = left.clients[i]
        var ridx = right._client_index(client)
        if ridx < 0:
            return False
        if len(left.ranges_by_client[i]) != len(right.ranges_by_client[ridx]):
            return False
        for j in range(len(left.ranges_by_client[i])):
            var lr = left.ranges_by_client[i][j]
            var rr = right.ranges_by_client[ridx][j]
            if lr.clock != rr.clock or lr.length != rr.length:
                return False
    return True

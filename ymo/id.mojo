struct ID(Equatable, ImplicitlyCopyable):
    var client: Int
    var clock: Int

    def __init__(out self, client: Int, clock: Int) raises:
        if client < 0:
            raise Error("client must be >= 0")
        if clock < 0:
            raise Error("clock must be >= 0")
        self.client = client
        self.clock = clock

    def __eq__(self, other: Self) -> Bool:
        return self.client == other.client and self.clock == other.clock

    def __ne__(self, other: Self) -> Bool:
        return not (self == other)


def create_id(client: Int, clock: Int) raises -> ID:
    return ID(client, clock)


def compare_ids(left: ID, right: ID) -> Int:
    if left.client < right.client:
        return -1
    if left.client > right.client:
        return 1
    if left.clock < right.clock:
        return -1
    if left.clock > right.clock:
        return 1
    return 0

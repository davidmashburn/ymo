"""Process-local origin identities for bindings, authors and providers."""
from std.collections import Optional
from ymo.lifecycle import new_guid


struct OriginToken(ImplicitlyCopyable, Equatable):
    """Copies share an identity. Equal labels alone never match.

    An optional family token groups instances like a tracked JS constructor.
    Neither the token nor its label travels in an update.
    """
    var label: String
    var _id: String
    var _family: String

    def __init__(out self, label: String = "", *, family: Optional[Self] = None) raises:
        self.label = label
        self._id = new_guid()
        self._family = family.value()._id if family else String()

    def __eq__(self, other: Self) -> Bool:
        return self._id == other._id

    def __ne__(self, other: Self) -> Bool:
        return not (self == other)

    def matches(self, tracked: Self) -> Bool:
        return self == tracked or self._family == tracked._id

from std.collections import List


struct Utf16Parts:
    var left: String
    var right: String

    def __init__(out self, left: String, right: String):
        self.left = left
        self.right = right


def utf16_length(text: String) -> Int:
    var total = 0
    for point in text.codepoints():
        if Int(point) > 0xFFFF:
            total += 2
        else:
            total += 1
    return total


def split_utf16(text: String, offset: Int) raises -> Utf16Parts:
    if offset < 0:
        raise Error("utf16 offset is negative")
    var left = String()
    var right = String()
    var seen = 0
    var placed = offset == 0
    for point in text.codepoints():
        var units = 1
        if Int(point) > 0xFFFF:
            units = 2
        if placed:
            right.write(point)
        elif seen + units <= offset:
            left.write(point)
            seen += units
            if seen == offset:
                placed = True
        else:
            var replacement = Codepoint(unsafe_unchecked_codepoint=UInt32(0xFFFD))
            left.write(replacement)
            right.write(replacement)
            seen += units
            placed = True
    if seen < offset:
        raise Error("utf16 offset past end")
    return Utf16Parts(left, right)

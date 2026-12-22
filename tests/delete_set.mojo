from std.collections import List
from ymo.binary import Buf, Reader, bytes_equal
from ymo.delete_set import DeleteSet, merge_delete_sets, delete_sets_equal
from ymo.id import ID, create_id, compare_ids


def main() raises:
    var id14 = create_id(1, 4)
    if id14 != ID(1, 4):
        raise Error("create_id equals ID")
    if compare_ids(ID(1, 2), ID(1, 3)) >= 0:
        raise Error("(1,2) < (1,3)")
    if compare_ids(ID(1, 3), ID(2, 0)) >= 0:
        raise Error("(1,3) < (2,0)")

    var ds1 = DeleteSet()
    ds1.add(1, 0, 2)
    ds1.add(1, 2, 2)
    ds1.sort_and_merge()
    if len(ds1.ranges_by_client[0]) != 1:
        raise Error("merge two adjacent ranges count")
    if ds1.ranges_by_client[0][0].clock != 0 or ds1.ranges_by_client[0][0].length != 4:
        raise Error("merge two adjacent ranges values")

    var ds2 = DeleteSet()
    ds2.add(1, 0, 2)
    ds2.add(1, 5, 1)
    ds2.sort_and_merge()
    if len(ds2.ranges_by_client[0]) != 2:
        raise Error("non-merge two ranges count")

    var ds3 = DeleteSet()
    ds3.add(1, 0, 3)
    ds3.add(1, 1, 3)
    ds3.sort_and_merge()
    if len(ds3.ranges_by_client[0]) != 1:
        raise Error("overlap merge count")
    if ds3.ranges_by_client[0][0].clock != 0 or ds3.ranges_by_client[0][0].length != 4:
        raise Error("overlap merge values")

    if not ds1.is_deleted(create_id(1, 0)):
        raise Error("deleted clock 0")
    if not ds1.is_deleted(create_id(1, 3)):
        raise Error("deleted clock 3")
    if ds1.is_deleted(create_id(1, 4)):
        raise Error("not deleted clock 4")

    var ds4 = DeleteSet()
    ds4.add(3, 0, 1)
    ds4.add(7, 0, 1)
    ds4.sort_and_merge()
    var buf4 = Buf()
    ds4.write(buf4)
    var expected = List[UInt8]()
    expected.append(UInt8(2))
    expected.append(UInt8(7))
    expected.append(UInt8(1))
    expected.append(UInt8(0))
    expected.append(UInt8(1))
    expected.append(UInt8(3))
    expected.append(UInt8(1))
    expected.append(UInt8(0))
    expected.append(UInt8(1))
    if not bytes_equal(buf4.as_list(), expected):
        raise Error("write two clients")
    var reader4 = Reader(buf4.as_list())
    var ds4b = DeleteSet.read(reader4)
    if not delete_sets_equal(ds4, ds4b):
        raise Error("roundtrip two clients")

    var left = DeleteSet()
    left.add(1, 0, 2)
    left.sort_and_merge()
    var right = DeleteSet()
    right.add(1, 2, 2)
    right.sort_and_merge()
    var merged = merge_delete_sets(left, right)
    merged.sort_and_merge()
    if len(merged.ranges_by_client[0]) != 1:
        raise Error("merge_delete_sets count")
    if merged.ranges_by_client[0][0].clock != 0 or merged.ranges_by_client[0][0].length != 4:
        raise Error("merge_delete_sets values")

    var empty = DeleteSet()
    var empty_buf = Buf()
    empty.write(empty_buf)
    if not bytes_equal(empty_buf.as_list(), [UInt8(0)]):
        raise Error("empty set write")

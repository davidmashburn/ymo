# Differential object ordering and overwrite fixtures from live Yjs/lib0.
from std.collections import List
from ymo.any import AnyValue, _JsonAny, any_at, any_key, any_object
from ymo.any import any_to_json, any_undefined, encode_any_payload


def expect(actual: String, expected: String) raises:
    if actual != expected:
        raise Error("object differential mismatch expected " + expected + " got " + actual)


def check_json(json: String, wire: String, projection: String) raises:
    var parser = _JsonAny(json)
    var value = parser.read()
    expect(encode_any_payload([value]), wire)
    expect(any_to_json(value), projection)


def check_object(
    keys: List[String], json_values: List[String], raw: String,
    canonical: String, projection: String, canonical_keys: List[String],
) raises:
    var values = List[AnyValue]()
    for index in range(len(json_values)):
        if json_values[index] == "undefined":
            values.append(any_undefined())
        else:
            var parser = _JsonAny(json_values[index])
            values.append(parser.read())
    var constructed = any_object(keys, values)
    expect(encode_any_payload([constructed]), canonical)
    expect(any_to_json(constructed), projection)
    if constructed.number != len(canonical_keys):
        raise Error("object duplicate key count")
    for index in range(len(canonical_keys)):
        expect(any_key(constructed, index), canonical_keys[index])
    var received = any_at(raw, 0)
    expect(any_to_json(received), projection)
    expect(encode_any_payload([received]), raw)


def main() raises:
    check_json("{\"b\":1,\"10\":10,\"2\":2,\"a\":3,\"0\":0}", "760501307d0001327d020231307d0a01627d0101617d03", "{\"0\":0,\"2\":2,\"10\":10,\"b\":1,\"a\":3}")
    check_json("{\"01\":1,\"1\":2,\"-0\":3,\"0\":4,\"4294967295\":5,\"4294967294\":6,\"000\":7}", "760701307d0401317d020a343239343936373239347d060230317d01022d307d030a343239343936373239357d05033030307d07", "{\"0\":4,\"1\":2,\"4294967294\":6,\"01\":1,\"-0\":3,\"4294967295\":5,\"000\":7}")
    check_json("{\"a\":1,\"b\":2,\"a\":3,\"b\":4}", "760201617d0301627d04", "{\"a\":3,\"b\":4}")
    check_json("{\"2\":1,\"a\":2,\"1\":3,\"2\":4,\"b\":5,\"a\":6}", "760401317d0301327d0401617d0601627d05", "{\"1\":3,\"2\":4,\"a\":6,\"b\":5}")
    check_json("{\"z\":{\"20\":-0,\"3\":1e400,\"a\":1,\"3\":0.1},\"arr\":[{\"b\":1,\"2\":2,\"1\":1},{\"x\":1,\"x\":2}]}", "7602017a760301337b3fb999999999999a0232307d4001617d01036172727502760301317d0101327d0201627d01760101787d02", "{\"z\":{\"3\":0.1,\"20\":0,\"a\":1},\"arr\":[{\"1\":1,\"2\":2,\"b\":1},{\"x\":2}]}")
    check_json("{\"\":0,\"00\":1,\"-1\":2,\"+1\":3,\"1.0\":4,\"1e0\":5,\"0\":6,\"10\":7,\"2\":8}", "760901307d0601327d080231307d07007d000230307d01022d317d02022b317d0303312e307d04033165307d05", "{\"0\":6,\"2\":8,\"10\":7,\"\":0,\"00\":1,\"-1\":2,\"+1\":3,\"1.0\":4,\"1e0\":5}")
    check_json("{\"a\":1,\"\\u0061\":2,\"\\u0032\":3,\"2\":4}", "760201327d0401617d02", "{\"2\":4,\"a\":2}")
    check_json("{\"4294967294\":1,\"4294967293\":2,\"2147483648\":3,\"2147483647\":4,\"4294967296\":5,\"9007199254740991\":6}", "76060a323134373438333634377d040a323134373438333634387d030a343239343936373239337d020a343239343936373239347d010a343239343936373239367d0510393030373139393235343734303939317d06", "{\"2147483647\":4,\"2147483648\":3,\"4294967293\":2,\"4294967294\":1,\"4294967296\":5,\"9007199254740991\":6}")
    check_json("{\"b\":1,\"2\":2,\"A\":3,\"a\":4,\"10\":5,\"B\":6}", "760601327d020231307d0501627d0101417d0301617d0401427d06", "{\"2\":2,\"10\":5,\"b\":1,\"A\":3,\"a\":4,\"B\":6}")
    check_json("[{\"10\":1,\"2\":2,\"x\":3,\"10\":4},{\"0\":1,\"00\":2,\"0\":3}]", "7502760301327d020231307d0401787d03760201307d030230307d02", "[{\"2\":2,\"10\":4,\"x\":3},{\"0\":3,\"00\":2}]")
    check_json("{\"a\":null,\"a\":1,\"b\":2,\"b\":null}", "760201617d0101627e", "{\"a\":1,\"b\":null}")
    check_json("{\"a\":1e400,\"a\":null,\"b\":null,\"b\":1e400}", "760201617e01627c7f800000", "{\"a\":null,\"b\":null}")
    check_object(List[String](["b", "10", "2", "a", "0"]), List[String](["1", "10", "2", "3", "0"]), "760501627d010231307d0a01327d0201617d0301307d00", "760501307d0001327d020231307d0a01627d0101617d03", "{\"0\":0,\"2\":2,\"10\":10,\"b\":1,\"a\":3}", List[String](["0", "2", "10", "b", "a"]))
    check_object(List[String](["a", "b", "a", "b"]), List[String](["1", "2", "3", "4"]), "760401617d0101627d0201617d0301627d04", "760201617d0301627d04", "{\"a\":3,\"b\":4}", List[String](["a", "b"]))
    check_object(List[String](["2", "a", "1", "2", "b", "a"]), List[String](["1", "2", "3", "4", "5", "6"]), "760601327d0101617d0201317d0301327d0401627d0501617d06", "760401317d0301327d0401617d0601627d05", "{\"1\":3,\"2\":4,\"a\":6,\"b\":5}", List[String](["1", "2", "a", "b"]))
    check_object(List[String](["01", "1", "-0", "0", "4294967295", "4294967294", "000"]), List[String](["1", "2", "3", "4", "5", "6", "7"]), "76070230317d0101317d02022d307d0301307d040a343239343936373239357d050a343239343936373239347d06033030307d07", "760701307d0401317d020a343239343936373239347d060230317d01022d307d030a343239343936373239357d05033030307d07", "{\"0\":4,\"1\":2,\"4294967294\":6,\"01\":1,\"-0\":3,\"4294967295\":5,\"000\":7}", List[String](["0", "1", "4294967294", "01", "-0", "4294967295", "000"]))
    check_object(List[String](["a", "b", "a"]), List[String](["1", "2", "undefined"]), "760301617d0101627d0201617f", "760201617f01627d02", "{\"b\":2}", List[String](["a", "b"]))
    check_object(List[String](["10", "2", "10", "0"]), List[String](["null", "undefined", "1e400", "-0"]), "76040231307e01327f0231307c7f80000001307d40", "760301307d4001327f0231307c7f800000", "{\"0\":0,\"10\":null}", List[String](["0", "2", "10"]))
    check_object(List[String](["x", "x", "y"]), List[String](["{\"2\":2,\"1\":1}", "{\"b\":1,\"a\":2}", "[{\"10\":10,\"2\":2}]"]), "76030178760201317d0101327d020178760201627d0101617d0201797501760201327d020231307d0a", "76020178760201627d0101617d0201797501760201327d020231307d0a", "{\"x\":{\"b\":1,\"a\":2},\"y\":[{\"2\":2,\"10\":10}]}", List[String](["x", "y"]))
    print("JSON object property ordering differential tests passed")

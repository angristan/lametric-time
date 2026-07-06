#!/usr/bin/env python3
import argparse
import struct
from pathlib import Path


NO_INDEX = 0xFFFFFFFF


def u16(buf, off):
    return struct.unpack_from("<H", buf, off)[0]


def u32(buf, off):
    return struct.unpack_from("<I", buf, off)[0]


def uleb(buf, off):
    result = 0
    shift = 0
    while True:
        b = buf[off]
        off += 1
        result |= (b & 0x7F) << shift
        if not (b & 0x80):
            return result, off
        shift += 7


def dex_string(buf, off):
    _, off = uleb(buf, off)
    end = buf.index(0, off)
    return buf[off:end].decode("utf-8", "replace")


def read_uint(buf, off, size):
    value = 0
    for i in range(size):
        value |= buf[off + i] << (i * 8)
    return value, off + size


def read_int(buf, off, size):
    value, off = read_uint(buf, off, size)
    sign_bit = 1 << (size * 8 - 1)
    if value & sign_bit:
        value -= 1 << (size * 8)
    return value, off


def encoded_value(buf, off, strings):
    header = buf[off]
    off += 1
    value_type = header & 0x1F
    value_arg = header >> 5
    size = value_arg + 1
    if value_type == 0x04:  # int
        return read_int(buf, off, size)
    if value_type == 0x06:  # long
        return read_int(buf, off, size)
    if value_type == 0x17:  # string
        idx, off = read_uint(buf, off, size)
        return (strings[idx] if idx < len(strings) else f"string@{idx}"), off
    if value_type == 0x1E:  # null
        return None, off
    if value_type == 0x1F:  # boolean
        return bool(value_arg), off
    _, off = read_uint(buf, off, size)
    return f"encoded_type_0x{value_type:x}", off


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dex")
    ap.add_argument("class_name")
    args = ap.parse_args()
    buf = Path(args.dex).read_bytes()
    strings_size, strings_off = u32(buf, 56), u32(buf, 60)
    types_size, types_off = u32(buf, 64), u32(buf, 68)
    fields_size, fields_off = u32(buf, 80), u32(buf, 84)
    classes_size, classes_off = u32(buf, 96), u32(buf, 100)

    strings = [dex_string(buf, u32(buf, strings_off + i * 4)) for i in range(strings_size)]
    types = [strings[u32(buf, types_off + i * 4)] for i in range(types_size)]
    fields = []
    for i in range(fields_size):
        class_idx = u16(buf, fields_off + i * 8)
        type_idx = u16(buf, fields_off + i * 8 + 2)
        name_idx = u32(buf, fields_off + i * 8 + 4)
        fields.append((types[class_idx], types[type_idx], strings[name_idx]))

    for c in range(classes_size):
        off = classes_off + c * 32
        class_idx = u32(buf, off)
        class_name = types[class_idx]
        if class_name != args.class_name:
            continue
        class_data_off = u32(buf, off + 24)
        static_values_off = u32(buf, off + 28)
        if not class_data_off:
            return
        p = class_data_off
        static_count, p = uleb(buf, p)
        instance_count, p = uleb(buf, p)
        direct_count, p = uleb(buf, p)
        virtual_count, p = uleb(buf, p)
        print(class_name)
        values = []
        if static_values_off:
            vp = static_values_off
            count, vp = uleb(buf, vp)
            for _ in range(count):
                value, vp = encoded_value(buf, vp, strings)
                values.append(value)

        field_idx = 0
        static_seen = 0
        for kind, count in (("static", static_count), ("instance", instance_count)):
            field_idx = 0
            for _ in range(count):
                diff, p = uleb(buf, p)
                field_idx += diff
                access, p = uleb(buf, p)
                owner, typ, name = fields[field_idx]
                suffix = ""
                if kind == "static" and static_seen < len(values):
                    suffix = f"\t= {values[static_seen]!r}"
                print(f"{kind}\t0x{access:x}\t{typ}\t{name}{suffix}")
                if kind == "static":
                    static_seen += 1
        return


if __name__ == "__main__":
    main()

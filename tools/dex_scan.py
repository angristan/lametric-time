#!/usr/bin/env python3
import argparse
import re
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
    start = off
    while True:
        b = buf[off]
        off += 1
        result |= (b & 0x7F) << shift
        if not (b & 0x80):
            return result, off
        shift += 7
        if off - start > 5:
            raise ValueError("bad uleb128")


def dex_string(buf, off):
    _, off = uleb(buf, off)
    end = buf.index(0, off)
    return buf[off:end].decode("utf-8", "replace")


def method_sig(method_ids, type_names, strings, idx):
    if idx < 0 or idx >= len(method_ids):
        return f"method@{idx}"
    class_idx, _proto_idx, name_idx = method_ids[idx]
    cls = type_names[class_idx] if class_idx < len(type_names) else f"type@{class_idx}"
    name = strings[name_idx] if name_idx < len(strings) else f"string@{name_idx}"
    return f"{cls}->{name}"


def scan_code(buf, code_off, strings, method_ids, type_names):
    if code_off == 0:
        return [], []
    insns_size = u32(buf, code_off + 12)
    insns_off = code_off + 16
    end = insns_off + insns_size * 2
    if end > len(buf):
        return [], []
    insns = [u16(buf, insns_off + i * 2) for i in range(insns_size)]
    found_strings = []
    invokes = []
    i = 0
    while i < len(insns):
        first = insns[i]
        op = first & 0xFF
        width = 1

        if op == 0x1A and i + 1 < len(insns):  # const-string
            sidx = insns[i + 1]
            if sidx < len(strings):
                found_strings.append(strings[sidx])
            width = 2
        elif op == 0x1B and i + 2 < len(insns):  # const-string/jumbo
            sidx = insns[i + 1] | (insns[i + 2] << 16)
            if sidx < len(strings):
                found_strings.append(strings[sidx])
            width = 3
        elif 0x6E <= op <= 0x72 and i + 1 < len(insns):  # invoke-kind
            midx = insns[i + 1]
            invokes.append(method_sig(method_ids, type_names, strings, midx))
            width = 3
        elif 0x74 <= op <= 0x78 and i + 1 < len(insns):  # invoke-kind/range
            midx = insns[i + 1]
            invokes.append(method_sig(method_ids, type_names, strings, midx))
            width = 3
        elif op in (0x14, 0x24, 0x25, 0x26, 0x2B, 0x2C):
            width = 3
        elif op in (0x13, 0x15, 0x16, 0x17, 0x18, 0x19, 0x20, 0x22, 0x23):
            width = 2
        elif 0x2E <= op <= 0x3D:
            width = 2
        elif 0x44 <= op <= 0x6D:
            width = 3
        elif 0x90 <= op <= 0xAF:
            width = 2
        elif 0xD0 <= op <= 0xE2:
            width = 2

        i += width
    return found_strings, invokes


def parse_dex(path, pattern, invoke_pattern):
    buf = path.read_bytes()
    if not buf.startswith(b"dex\n"):
        raise ValueError(f"{path}: not a dex file")

    string_ids_size, string_ids_off = u32(buf, 56), u32(buf, 60)
    type_ids_size, type_ids_off = u32(buf, 64), u32(buf, 68)
    method_ids_size, method_ids_off = u32(buf, 88), u32(buf, 92)
    class_defs_size, class_defs_off = u32(buf, 96), u32(buf, 100)

    strings = []
    for i in range(string_ids_size):
        strings.append(dex_string(buf, u32(buf, string_ids_off + i * 4)))

    type_names = []
    for i in range(type_ids_size):
        sidx = u32(buf, type_ids_off + i * 4)
        type_names.append(strings[sidx] if sidx < len(strings) else f"string@{sidx}")

    method_ids = []
    for i in range(method_ids_size):
        method_ids.append(
            (
                u16(buf, method_ids_off + i * 8),
                u16(buf, method_ids_off + i * 8 + 2),
                u32(buf, method_ids_off + i * 8 + 4),
            )
        )

    rows = []
    for c in range(class_defs_size):
        off = class_defs_off + c * 32
        class_idx = u32(buf, off)
        class_name = type_names[class_idx] if class_idx < len(type_names) else f"type@{class_idx}"
        class_data_off = u32(buf, off + 24)
        if class_data_off == 0:
            continue
        p = class_data_off
        static_fields_size, p = uleb(buf, p)
        instance_fields_size, p = uleb(buf, p)
        direct_methods_size, p = uleb(buf, p)
        virtual_methods_size, p = uleb(buf, p)

        for _ in range(static_fields_size + instance_fields_size):
            _, p = uleb(buf, p)
            _, p = uleb(buf, p)

        def read_methods(count, p):
            method_idx = 0
            for _ in range(count):
                diff, p = uleb(buf, p)
                method_idx += diff
                _access, p = uleb(buf, p)
                code_off, p = uleb(buf, p)
                sig = method_sig(method_ids, type_names, strings, method_idx)
                method_strings, invokes = scan_code(buf, code_off, strings, method_ids, type_names)
                text = "\n".join([class_name, sig, *method_strings])
                matched = pattern.search(text)
                matched_invokes = [m for m in invokes if invoke_pattern.search(m)]
                if matched:
                    rows.append((sig, method_strings, matched_invokes))
            return p

        p = read_methods(direct_methods_size, p)
        p = read_methods(virtual_methods_size, p)
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dex", nargs="+")
    ap.add_argument("--pattern", default=r"172\.18|api/v|wifi|wlan|ssid|password|basic|authorization|setup|hotspot|provision|device")
    ap.add_argument("--invoke-pattern", default=r"smartatoms|Http|Https|Network|Wifi|Device|Setup|Client|Request|Response|Auth|Json|Gson")
    ap.add_argument("--limit", type=int, default=200)
    args = ap.parse_args()
    pattern = re.compile(args.pattern, re.I)
    invoke_pattern = re.compile(args.invoke_pattern, re.I)
    count = 0
    for dex in args.dex:
        rows = parse_dex(Path(dex), pattern, invoke_pattern)
        for sig, method_strings, invokes in rows:
            print(f"\n## {Path(dex).name} {sig}")
            for s in method_strings[:80]:
                if pattern.search(s) or len(method_strings) <= 20:
                    print(f"S: {s}")
            for inv in invokes[:80]:
                print(f"I: {inv}")
            count += 1
            if count >= args.limit:
                return


if __name__ == "__main__":
    main()

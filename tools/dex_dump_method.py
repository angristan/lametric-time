#!/usr/bin/env python3
import argparse
import struct
from pathlib import Path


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


def load(path):
    buf = Path(path).read_bytes()
    string_ids_size, string_ids_off = u32(buf, 56), u32(buf, 60)
    type_ids_size, type_ids_off = u32(buf, 64), u32(buf, 68)
    field_ids_size, field_ids_off = u32(buf, 80), u32(buf, 84)
    method_ids_size, method_ids_off = u32(buf, 88), u32(buf, 92)
    class_defs_size, class_defs_off = u32(buf, 96), u32(buf, 100)

    strings = [dex_string(buf, u32(buf, string_ids_off + i * 4)) for i in range(string_ids_size)]
    types = [strings[u32(buf, type_ids_off + i * 4)] for i in range(type_ids_size)]
    fields = []
    for i in range(field_ids_size):
        class_idx = u16(buf, field_ids_off + i * 8)
        type_idx = u16(buf, field_ids_off + i * 8 + 2)
        name_idx = u32(buf, field_ids_off + i * 8 + 4)
        fields.append(f"{types[class_idx]}->{strings[name_idx]}:{types[type_idx]}")
    methods = []
    for i in range(method_ids_size):
        class_idx = u16(buf, method_ids_off + i * 8)
        proto_idx = u16(buf, method_ids_off + i * 8 + 2)
        name_idx = u32(buf, method_ids_off + i * 8 + 4)
        methods.append((types[class_idx], strings[name_idx], f"{types[class_idx]}->{strings[name_idx]}"))
    classes = []
    for c in range(class_defs_size):
        off = class_defs_off + c * 32
        classes.append((types[u32(buf, off)], u32(buf, off + 24)))
    return buf, strings, types, fields, methods, classes


OP_NAMES = {
    0x00: "nop", 0x01: "move", 0x02: "move/from16", 0x03: "move/16",
    0x04: "move-wide", 0x07: "move-object", 0x08: "move-object/from16",
    0x0a: "move-result", 0x0b: "move-result-wide", 0x0c: "move-result-object",
    0x0d: "move-exception", 0x0e: "return-void", 0x0f: "return",
    0x10: "return-wide", 0x11: "return-object", 0x12: "const/4",
    0x13: "const/16", 0x14: "const", 0x15: "const/high16",
    0x1a: "const-string", 0x1b: "const-string/jumbo",
    0x1c: "const-class", 0x1d: "monitor-enter", 0x1e: "monitor-exit",
    0x1f: "check-cast", 0x20: "instance-of", 0x21: "array-length",
    0x22: "new-instance", 0x23: "new-array", 0x26: "fill-array-data",
    0x27: "throw", 0x28: "goto", 0x29: "goto/16", 0x2a: "goto/32",
    0x32: "if-eq", 0x33: "if-ne", 0x34: "if-lt", 0x35: "if-ge",
    0x36: "if-gt", 0x37: "if-le", 0x38: "if-eqz", 0x39: "if-nez",
    0x3a: "if-ltz", 0x3b: "if-gez", 0x3c: "if-gtz", 0x3d: "if-lez",
}
for base, name in [
    (0x44, "aget"), (0x45, "aget-wide"), (0x46, "aget-object"), (0x47, "aget-boolean"),
    (0x4b, "aput"), (0x4c, "aput-wide"), (0x4d, "aput-object"), (0x4e, "aput-boolean"),
    (0x52, "iget"), (0x53, "iget-wide"), (0x54, "iget-object"), (0x55, "iget-boolean"),
    (0x59, "iput"), (0x5a, "iput-wide"), (0x5b, "iput-object"), (0x5c, "iput-boolean"),
    (0x60, "sget"), (0x61, "sget-wide"), (0x62, "sget-object"), (0x63, "sget-boolean"),
    (0x67, "sput"), (0x68, "sput-wide"), (0x69, "sput-object"), (0x6a, "sput-boolean"),
]:
    OP_NAMES[base] = name
for op, name in [
    (0x6e, "invoke-virtual"), (0x6f, "invoke-super"), (0x70, "invoke-direct"),
    (0x71, "invoke-static"), (0x72, "invoke-interface"),
    (0x74, "invoke-virtual/range"), (0x75, "invoke-super/range"),
    (0x76, "invoke-direct/range"), (0x77, "invoke-static/range"),
    (0x78, "invoke-interface/range"),
]:
    OP_NAMES[op] = name


def width(op):
    if op in (0x14, 0x18, 0x24, 0x25, 0x26, 0x2b, 0x2c):
        return 3
    if op in (0x1b,):
        return 3
    if 0x6e <= op <= 0x72 or 0x74 <= op <= 0x78:
        return 3
    if op in (0x13, 0x15, 0x16, 0x17, 0x19, 0x1a, 0x1c, 0x1f, 0x20, 0x22, 0x23, 0x29):
        return 2
    if 0x2e <= op <= 0x3d:
        return 2
    if 0x44 <= op <= 0x6d:
        return 2
    if 0x90 <= op <= 0xe2:
        return 2
    return 1


def decode_ref(op, words, strings, types, fields, methods):
    if op == 0x1a and len(words) > 1:
        idx = words[1]
        return f"string@{idx} {strings[idx]!r}"
    if op == 0x1b and len(words) > 2:
        idx = words[1] | (words[2] << 16)
        return f"string@{idx} {strings[idx]!r}"
    if op in (0x1c, 0x1f, 0x20, 0x22, 0x23) and len(words) > 1:
        idx = words[1]
        return f"type@{idx} {types[idx]}"
    if 0x52 <= op <= 0x6d and len(words) > 1:
        idx = words[1]
        return f"field@{idx} {fields[idx]}"
    if (0x6e <= op <= 0x72 or 0x74 <= op <= 0x78) and len(words) > 1:
        idx = words[1]
        return f"method@{idx} {methods[idx][2]}"
    return ""


def iter_methods(buf, types, methods, classes, target_class, target_method):
    for class_name, class_data_off in classes:
        if class_name != target_class or not class_data_off:
            continue
        p = class_data_off
        static_count, p = uleb(buf, p)
        instance_count, p = uleb(buf, p)
        direct_count, p = uleb(buf, p)
        virtual_count, p = uleb(buf, p)
        for _ in range(static_count + instance_count):
            _, p = uleb(buf, p)
            _, p = uleb(buf, p)
        for count in (direct_count, virtual_count):
            method_idx = 0
            for _ in range(count):
                diff, p = uleb(buf, p)
                method_idx += diff
                access, p = uleb(buf, p)
                code_off, p = uleb(buf, p)
                owner, name, sig = methods[method_idx]
                if target_method in ("*", name):
                    yield name, sig, code_off


def dump_code(buf, strings, types, fields, methods, code_off):
    regs = u16(buf, code_off)
    ins = u16(buf, code_off + 2)
    outs = u16(buf, code_off + 4)
    tries = u16(buf, code_off + 6)
    debug = u32(buf, code_off + 8)
    insns_size = u32(buf, code_off + 12)
    print(f"registers={regs} ins={ins} outs={outs} tries={tries} debug=0x{debug:x} insns={insns_size}")
    insns_off = code_off + 16
    insns = [u16(buf, insns_off + i * 2) for i in range(insns_size)]
    i = 0
    while i < len(insns):
        op = insns[i] & 0xFF
        w = width(op)
        words = insns[i:i + w]
        name = OP_NAMES.get(op, f"op_{op:02x}")
        ref = decode_ref(op, words, strings, types, fields, methods)
        word_s = " ".join(f"{x:04x}" for x in words)
        print(f"{i:04x}: {word_s:<18} {name:<22} {ref}")
        i += w


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dex")
    ap.add_argument("class_name")
    ap.add_argument("method", nargs="?", default="*")
    args = ap.parse_args()
    buf, strings, types, fields, methods, classes = load(args.dex)
    for name, sig, code_off in iter_methods(buf, types, methods, classes, args.class_name, args.method):
        print(f"\n## {sig} code_off=0x{code_off:x}")
        if code_off:
            dump_code(buf, strings, types, fields, methods, code_off)


if __name__ == "__main__":
    main()

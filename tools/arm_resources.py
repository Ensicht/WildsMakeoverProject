"""Build immutable missing-driver variants. No actor access or runtime file generation."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import struct

ROOT = Path(__file__).resolve().parents[1]
TEMPLATES = ROOT / "assets/arm_helpers.json"
BASE_PATH = ROOT / "generated/skeleton/natives/STM/BoneSystemForNPC/Constraints/WyverianPinky_DSG.jcns.102"
BASE_SHA = "7c118a37fd3ad089308c7139a0c62bade10da46913d19acfbe9018b76b4f8fc9"
DONOR_SHA = "7f44781e7d768402d9b1ea24e22a1396ef6a677e5c5141e62caff7b510b2c3de"
TEMPLATE_SHA = "269d286bad3618e6125ec7540c81e93d9b3d76cee475775775dae7da2a3ed791"
NAMES = ("L_Shoulder_HJ_00", "R_Shoulder_HJ_00", "L_UpperArmTwist_HJ_01", "R_UpperArmTwist_HJ_01",
    "L_ForearmTwist_HJ_00", "R_ForearmTwist_HJ_00", "L_ForearmTwist_HJ_02", "R_ForearmTwist_HJ_02")
HASHES = (2310257860, 1630202548, 1261735208, 989870218, 2679308541, 3989021202, 1919485832, 233364624)
PREFIX = "natives/STM/WildsMakeoverProject/Constraints/WyverianPinkyArm_"
EDITS = ((88, 96), (184, 200), (208, 212), (214, 218))


def need(value, reason):
    if not value: raise ValueError(reason)


def sha(value): return hashlib.sha256(value).hexdigest()


def unpack(raw, fmt, offset):
    size = struct.calcsize("<" + fmt)
    need(type(raw) is bytes and type(offset) is int and 0 <= offset <= len(raw) - size, "invalid_span")
    return struct.unpack_from("<" + fmt, raw, offset)


def string(raw, at):
    need(type(at) is int and 240 <= at < len(raw) and at % 2 == 0, "invalid_string")
    for end in range(at, min(at + 256, len(raw) - 1), 2):
        if raw[end:end + 2] == b"\0\0": return raw[at:end].decode("utf-16le")
    raise ValueError("unterminated_string")


def base_tables(raw):
    need(type(raw) is bytes and len(raw) == 3424 and sha(raw) == BASE_SHA, "base_changed")
    return raw[240:1680], raw[3216:3312], list(unpack(raw, "12I", 3376))


def extract_templates(donor):
    need(type(donor) is bytes and len(donor) == 61744 and sha(donor) == DONOR_SHA, "donor_changed")
    scalar_at, deps_at, hashes_at = (unpack(donor, "Q", at)[0] for at in (88, 184, 192))
    hashes = unpack(donor, "176I", hashes_at)
    records = []
    for index in range(301):
        at = scalar_at + index * 80
        record = donor[at:at + 80]
        target_hash = unpack(record, "I", 36)[0]
        if target_hash not in HASHES: continue
        bit = HASHES.index(target_hash)
        source_at = unpack(record, "Q", 8)[0]
        source = donor[source_at:source_at + 72]
        name = string(donor, unpack(record, "Q", 16)[0])
        source_name = string(donor, unpack(source, "Q", 8)[0])
        source_hash = hashes[unpack(source, "i", 16)[0]]
        dependency = []
        for dep in range(127):
            pointer, count, flags = unpack(donor, "QII", deps_at + dep * 16)
            values = unpack(donor, str(count + 1) + "I", pointer)
            if values[0] == target_hash:
                need(count == 1 and flags == 0 and values == (target_hash, source_hash), "unknown_dependency")
                dependency.append(values)
        need(name == NAMES[bit] and len(dependency) == 1, "helper_closure_changed")
        records.append({"bit": bit, "name": name, "hash": target_hash, "source": source_name,
            "source_hash": source_hash, "donor_index": index,
            "scalar": record.hex(), "input": source.hex()})
    result = {"schema": "wildsmakeoverproject.arm_templates.v1", "donor_sha256": DONOR_SHA,
        "bit_names": list(NAMES), "records": records}
    templates(result)
    return result


def templates(value):
    need(type(value) is dict and value.get("schema") == "wildsmakeoverproject.arm_templates.v1"
        and value.get("donor_sha256") == DONOR_SHA and value.get("bit_names") == list(NAMES), "template_schema_changed")
    need(type(value.get("records")) is list and len(value["records"]) == 8, "template_count_changed")
    encoded = (json.dumps(value, indent=2) + "\n").encode("ascii")
    need(sha(encoded) == TEMPLATE_SHA, "native_template_values_changed")
    result, bits, indices = [], set(), []
    for row in value["records"]:
        bit = row["bit"]
        need(type(bit) is int and 0 <= bit < 8 and bit not in bits, "invalid_template_bit")
        bits.add(bit)
        record, source = bytes.fromhex(row["scalar"]), bytes.fromhex(row["input"])
        need(len(record) == 80 and len(source) == 72, "invalid_record_size")
        need(row["name"] == NAMES[bit] and row["hash"] == HASHES[bit]
            and unpack(record, "I", 36)[0] == HASHES[bit], "invalid_target")
        need(row["source"] in (row["name"][0] + "_Hand", row["name"][0] + "_UpperArm",
            row["name"][0] + "_Shoulder") and type(row["source_hash"]) is int, "invalid_source")
        need(unpack(record, "Q", 0)[0] == 0 and unpack(record, "Q", 24)[0] == 0
            and unpack(record, "I", 40)[0] == 0 and record[44] == 0 and record[45] == 1
            and record[77] == 0 and unpack(source, "Q", 0)[0] == 0, "unsupported_template_graph")
        indices.append(row["donor_index"])
        result.append((row, record, source))
    need(bits == set(range(8)) and indices == sorted(set(indices)), "template_order_changed")
    return result


def variant(base, data, mask):
    need(type(mask) is int and 0 <= mask <= 255, "invalid_missing_mask")
    scalars, dependencies, hashes = base_tables(base)
    selected = [(row, target, source) for row, target, source in templates(data) if mask & (1 << row["bit"])]
    if mask == 0: return base
    for row, _, _ in selected:
        for item in (row["hash"], row["source_hash"]):
            if item not in hashes: hashes.append(item)
    out = bytearray(base)

    def allocate(payload, alignment=16):
        out.extend(bytes((-len(out)) % alignment))
        start = len(out); out.extend(payload)
        return start

    count = len(selected)
    scalars_at = allocate(scalars + bytes(count * 80))
    sources_at = allocate(bytes(count * 72))
    strings = {}
    for row, _, _ in selected:
        for name in (row["name"], row["source"]):
            if name not in strings: strings[name] = allocate(name.encode("utf-16le") + b"\0\0", 2)
    dependencies_at = allocate(dependencies + bytes(count * 16))
    indices = {value: index for index, value in enumerate(hashes)}
    for index, (row, target, source) in enumerate(selected):
        target, source = bytearray(target), bytearray(source)
        struct.pack_into("<QQ", target, 8, sources_at + index * 72, strings[row["name"]])
        struct.pack_into("<i", target, 32, indices[row["hash"]])
        struct.pack_into("<Qi", source, 8, strings[row["source"]], indices[row["source_hash"]])
        out[scalars_at + (18 + index) * 80:scalars_at + (19 + index) * 80] = target
        out[sources_at + index * 72:sources_at + (index + 1) * 72] = source
        values_at = allocate(struct.pack("<II", row["hash"], row["source_hash"]), 4)
        struct.pack_into("<QII", out, dependencies_at + (6 + index) * 16, values_at, 1, 0)
    hashes_at = allocate(struct.pack("<" + str(len(hashes)) + "I", *hashes))
    out.extend(bytes((-len(out)) % 16))
    for at, value in ((88, scalars_at), (184, dependencies_at), (192, hashes_at)):
        struct.pack_into("<Q", out, at, value)
    struct.pack_into("<I", out, 208, len(hashes))
    struct.pack_into("<HH", out, 214, 18 + count, 6 + count)
    return bytes(out)


def payload(base, data):
    return {PREFIX + f"{mask:02x}.jcns.102": variant(base, data, mask) for mask in range(1, 256)}


def main():
    import build as package

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("templates", "build"))
    parser.add_argument("--donor", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    package.reject_links(args.output)
    output = args.output.resolve()
    need(output.is_relative_to(ROOT.resolve()), "output_outside_project")
    if args.action == "templates":
        need(args.donor is not None, "donor_required")
        data = extract_templates(args.donor.read_bytes())
        raw = (json.dumps(data, indent=2) + "\n").encode("ascii")
        need(not output.exists() or output.read_bytes() == raw, "different_template_exists")
        output.parent.mkdir(parents=True, exist_ok=True)
        if not output.exists(): output.write_bytes(raw)
        print("Native template", sha(raw), len(raw))
    else:
        files = payload(BASE_PATH.read_bytes(), json.loads(TEMPLATES.read_bytes()))
        for name, raw in files.items():
            path = package.checked_path(output, name)
            need(not path.exists() or path.read_bytes() == raw, "different_resource_exists")
        for name, raw in files.items():
            path = package.checked_path(output, name); path.parent.mkdir(parents=True, exist_ok=True)
            if not path.exists(): path.write_bytes(raw)
        print(json.dumps({"files": len(files), "bytes": sum(map(len, files.values())),
            "all_helpers_sha256": sha(files[PREFIX + "ff.jcns.102"])}))


if __name__ == "__main__": main()

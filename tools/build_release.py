"""Build the WMP installers declared by the editable release source."""
from __future__ import annotations

import argparse
from io import BytesIO
import json
from pathlib import Path
from zipfile import ZipFile

from build_current import BuildError, PREFIX, README_FILES, archive, collect, no_links, relative, sha256, source_path
from rebuild_native import TARGETS

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = json.loads((ROOT / "source_manifest.json").read_bytes())
VERSION = MANIFEST["version"]
BUNDLE = "WildsMakeoverProject"
BACKENDS = ("BoneSystem", "UBS")
RELEASE_BACKENDS = tuple(MANIFEST.get("release_backends", BACKENDS))
LANGUAGES = ("zh", "en")
DEFAULT_LANGUAGE = "zh"
COMPATIBILITY = ROOT / "compatibility"


def output_directory(default_language: str) -> Path:
    directory = "dist" if default_language == DEFAULT_LANGUAGE else f"dist-{default_language}"
    return ROOT.parent / directory


def delivery_folder(out: Path) -> Path:
    return out / f"{BUNDLE}_v{VERSION}"


def installer_path(out: Path, backend: str) -> Path:
    return delivery_folder(out) / f"{BUNDLE}_{backend}_v{VERSION}.zip"


def split_distribution(files: dict[str, bytes]) -> tuple[dict[str, bytes], dict[str, bytes]]:
    """Separate the installable Mod from its external licenses."""
    payload, licenses = {}, {}
    notice = files["THIRD_PARTY_NOTICES.md"]
    if files["licenses/THIRD_PARTY_NOTICES.md"] != notice:
        raise BuildError("duplicate WMP notices differ")
    for name, data in files.items():
        if name == "THIRD_PARTY_NOTICES.md":
            continue
        if name == "LICENSE" or name.startswith("licenses/"):
            licenses[name] = data
        elif name in README_FILES or name == "modinfo.ini" or name.startswith(("reframework/", "natives/")):
            payload[name] = data
        else:
            raise BuildError(f"unexpected WMP release member: {name}")
    return payload, licenses


def native_inputs(root: Path) -> dict[str, bytes]:
    result = {}
    for component, name in TARGETS.items():
        directory = PREFIX + "Compatibility/" if component == "guard-status" else "reframework/plugins/"
        result[directory + name] = source_path(root, f"{component}/{name}").read_bytes()
    return result


def add_compatibility(files: dict[str, bytes], backend: str, inputs: Path) -> None:
    manifest = json.loads(source_path(COMPATIBILITY, "manifest.json").read_bytes())
    for component, spec in manifest.items():
        if backend not in spec["backends"]:
            continue
        raw = source_path(inputs, spec["archive"]).read_bytes()
        if sha256(raw) != spec["sha256"]:
            raise BuildError(f"compatibility installer digest differs: {component}")
        with ZipFile(BytesIO(raw)) as installer:
            members = [relative(item.filename) for item in installer.infolist() if not item.is_dir()]
            if len({name.casefold() for name in members}) != len(members):
                raise BuildError(f"duplicate compatibility paths: {component}")
            runtime = {name for name in members if name.startswith(("reframework/", "natives/"))}
            if runtime != set(spec["runtime"]):
                raise BuildError(f"compatibility payload changed: {component}")
            for name in members:
                if name in runtime:
                    destination = name
                elif name == "LICENSE" or name.startswith("licenses/"):
                    destination = relative(f"licenses/{component}/{name.removeprefix('licenses/')}")
                else:
                    continue
                if destination in files:
                    raise BuildError(f"compatibility file overlaps WMP: {destination}")
                files[destination] = installer.read(name)


def package(backend: str, compiled: Path | None = None,
            compatibility: Path = COMPATIBILITY, *,
            default_language: str = DEFAULT_LANGUAGE) -> dict[str, bytes]:
    if default_language not in LANGUAGES:
        raise BuildError(f"unsupported default language: {default_language}")
    base, files = collect(ROOT, native=native_inputs(compiled) if compiled else None)
    if base["version"] != VERSION:
        raise BuildError("release version differs from the source manifest")
    # Both editions ship the same stock sources in WMP's resource directory.
    for rig in base["stock_rigs"]:
        files[f"natives/STM/WMPSkeleton/{rig}.fbxskel.7"] = files.pop(f"natives/STM/BoneSystem/{rig}.fbxskel.7")
    if backend == "UBS":
        overlay = json.loads(source_path(ROOT, "variants/UBS/manifest.json").read_bytes())
        for name in overlay["remove"]:
            del files[relative(name)]
        for name, entry in overlay["replace"].items():
            relative(name)
            data = source_path(ROOT, entry["source"]).read_bytes()
            if entry.get("sha256") and sha256(data) != entry["sha256"]:
                raise BuildError(f"UBS asset digest changed: {name}")
            files[name] = data

    metadata = "\r\n".join((
        f"name=少女荒野 / Wilds Makeover Project {backend} v{VERSION}",
        f"version={VERSION}",
        "author=Laz, MK",
        f"NameAsBundle={BUNDLE}",
        "",
    ))
    files["modinfo.ini"] = metadata.encode("utf-8")
    files[PREFIX + "Config/DefaultLanguage.lua"] = f"return {json.dumps(default_language)}\n".encode("ascii")
    if not files[PREFIX + "Main.lua"].count(f'Main.VERSION = "{VERSION}"'.encode()) == 1:
        raise BuildError("Main.VERSION differs from the release")
    # Only declared compatibility installers can add their component paths.
    bad = [name for name in files if name.casefold().endswith((
        "/bonesystem.dll", "/unifiedbonesystem.dll", "/bonesystemlookupfix.dll",
        "/dstoragefilelifetimeguard.dll", "/wmplifetimeguard.dll", "/wmpskscompatibility.dll", "/wmpskssetter.dll",
        "/settings.json", "/personalfacecache.json",
    )) or name.startswith(("reframework/data/GameModDebug/", "reframework/WMPStaticPayloads/"))]
    if bad:
        raise BuildError(f"external or user-owned files in WMP installer: {bad}")
    stock = "reframework/plugins/WMPBoneSystemBridge.dll"
    if (stock in files) != (backend == "BoneSystem"):
        raise BuildError("incorrect skeleton backend")
    if backend == "UBS" and any(b"WMPBoneSystemBridge.dll" in data or b"wmp_npc_face_gate_control" in data
                               for name, data in files.items() if name.endswith(".lua")):
        raise BuildError("UBS Lua uses the old BoneSystem adapter")
    add_compatibility(files, backend, compatibility)
    if len({name.casefold() for name in files}) != len(files):
        raise BuildError("case-insensitive installer path collision")
    return files


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--default-language", choices=LANGUAGES, default=DEFAULT_LANGUAGE,
                        help="menu language for new settings (default: zh)")
    parser.add_argument("--out", type=Path, help="output directory (defaults to dist for zh, dist-en for en)")
    parser.add_argument("--check", action="store_true", help="compare the combined delivery folder byte for byte")
    parser.add_argument("--native", type=Path, help="compile output from tools/rebuild_native.py")
    parser.add_argument("--compatibility", type=Path, default=COMPATIBILITY,
                        help="directory with the independently rebuilt compatibility ZIPs")
    args = parser.parse_args()
    out = (args.out or output_directory(args.default_language)).absolute()
    no_links(out)
    folder = delivery_folder(out)
    no_links(folder)
    expected: dict[str, bytes] = {}
    result = []
    for backend in RELEASE_BACKENDS:
        files = package(backend, args.native.resolve() if args.native else None, args.compatibility.resolve(),
                        default_language=args.default_language)
        payload, licenses = split_distribution(files)
        raw = archive(payload)
        path = installer_path(out, backend)
        expected[path.name] = raw
        for name, data in licenses.items():
            if expected.setdefault(name, data) != data:
                raise BuildError(f"external license differs between backends: {name}")
        result.append({"backend": backend, "folder": folder.name, "archive": path.name,
                       "sha256": sha256(raw), "members": len(payload)})

    present = set()
    if folder.is_dir():
        for path in folder.rglob("*"):
            no_links(path)
            if path.is_file():
                present.add(path.relative_to(folder).as_posix())
    if present - expected.keys():
        raise BuildError(f"unexpected files in the delivery folder: {sorted(present - expected.keys())}")
    for name, data in expected.items():
        target = folder / name
        no_links(target)
        if not args.check:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
        if not target.is_file() or target.read_bytes() != data:
            raise BuildError(f"delivery file differs from the source: {target}")
    expected_items = {"LICENSE", "licenses", *(item["archive"] for item in result)}
    if {entry.name for entry in folder.iterdir()} != expected_items:
        raise BuildError(f"unexpected entries in the delivery folder: {folder}")
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()

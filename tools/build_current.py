"""Build maintained runtime sources; never install files, launch the game or apply research patches."""
from __future__ import annotations

import argparse
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import re
import stat
import zipfile

import arm_resources
import adult_support_resources
from pack_ground_sit import pack_ground_sit

PROJECT = Path(__file__).resolve().parents[1]
WORK = PROJECT.parents[1]
PREFIX = "reframework/autorun/WildsMakeoverProject/"
README_FILES = frozenset(("README.md", "README_ADVANCED.md"))
MAX_BYTES = 64 * 1024 * 1024
MAX_MEMBERS = 528
GENERATED_INPUTS = {
    "reframework/plugins/WMPUninstall.exe": "artifacts/native/WMPUninstall.exe",
    "reframework/plugins/WMPStaticSession.dll": "artifacts/native/WMPStaticSession.dll",
    PREFIX + "Compatibility/WMPLifetimeGuardStatus.dll": "artifacts/native-status/WMPLifetimeGuardStatus.dll",
    "licenses/nlohmann-json.txt": "src/static/NLOHMANN-LICENSE.txt",
}
COMPANIONS = {
    'reframework/autorun/ArmorVariantManager.lua',
    *('reframework/autorun/ShapeKeySystem_Core/' + name + '.lua' for name in
      ('API', 'ActorInstances', 'Scene', 'Writer', 'BoneSignals', 'FaceHold', 'WmpCompatibility')),
    'reframework/autorun/ShapeKeySystem_Games/Wilds/Playback.lua',
}


class BuildError(ValueError):
    """A source or output violates the current package contract."""


def sha256(raw: bytes) -> str:
    return hashlib.sha256(raw).hexdigest()


def relative(name: str) -> str:
    if not isinstance(name, str) or not name or any(c in name for c in "\\:\0"):
        raise BuildError(f"unsafe relative path: {name!r}")
    path = PurePosixPath(name)
    if path.is_absolute() or path.as_posix() != name or any(p in (".", "..") for p in path.parts):
        raise BuildError(f"unsafe relative path: {name!r}")
    for part in path.parts:
        stem = part.split(".", 1)[0].upper()
        if (part.endswith((".", " ")) or any(ord(c) < 32 or c in '<>"|?*' for c in part)
                or stem in {"CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"}
                or re.fullmatch(r"(?:COM|LPT)[0-9\u00b9\u00b2\u00b3]", stem)):
            raise BuildError(f"unsafe Windows path: {name!r}")
    return name


def no_links(path: Path) -> None:
    for part in (path, *path.parents):
        if part.exists() or part.is_symlink():
            info = part.lstat()
            if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & 0x400:
                raise BuildError(f"link/reparse point refused: {part}")


def source_path(project: Path, name: str) -> Path:
    relative(name)
    path = project / name
    no_links(path)
    if not path.resolve().is_relative_to(project.resolve()) or not path.is_file():
        raise BuildError(f"missing/escaped source: {name}")
    return path


def collect(project: Path = PROJECT, *, native: dict[str, bytes] | None = None) -> tuple[dict, dict[str, bytes]]:
    manifest = json.loads(source_path(project, "source_manifest.json").read_bytes())
    if manifest.get("schema") != "wildsmakeoverproject.current_sources.v1":
        raise BuildError("unknown current source manifest")
    version, inputs = manifest.get("version"), manifest.get("files")
    if not isinstance(version, str) or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:-[a-z0-9]+)?", version):
        raise BuildError("invalid version")
    if not isinstance(inputs, dict) or not 1 <= len(inputs) <= MAX_MEMBERS:
        raise BuildError("invalid input inventory")
    files, seen, used_sources = {}, set(), set()
    native = native or {}
    if any(name not in inputs or (not name.endswith(".dll") and name != "reframework/plugins/WMPUninstall.exe") for name in native):
        raise BuildError("native override must name a listed WMP binary")
    for name, entry in inputs.items():
        relative(name)
        if name.casefold() in seen or not isinstance(entry, dict):
            raise BuildError(f"duplicate/invalid entry: {name}")
        seen.add(name.casefold())
        source = entry.get("source")
        raw = native[name] if name in native else source_path(project, source).read_bytes()
        if not raw.strip() or len(raw) > MAX_BYTES:
            raise BuildError(f"empty/oversized input: {source}")
        pin = entry.get("sha256")
        if pin is not None and sha256(raw) != pin:
            raise BuildError(f"changed pinned dependency/resource: {source}")
        if name.endswith('.lua'):
            expected = ("src/runtime/" + name.removeprefix(PREFIX) if name.startswith(PREFIX)
                else "src/Entry.lua" if name == "reframework/autorun/WildsMakeoverProject.lua"
                else "src/bootstrap/WMPBoneSystemBridge.lua" if name == "reframework/autorun/WMPBoneSystemBridge/bootstrap.lua"
                else "src/runtime/BoneSystemLookupEntry.lua" if name == "reframework/autorun/BoneSystemLookupFix.lua"
                else "assets/runtime/" + name if manifest.get("distribution") != "core" and name in COMPANIONS
                else None)
            if source != expected:
                raise BuildError(f"unexpected Lua input mapping: {name}")
        elif name in GENERATED_INPUTS:
            if source != GENERATED_INPUTS[name] or not pin:
                raise BuildError(f"unexpected generated package input: {source}")
        elif name == "licenses/Zstandard-LICENSE.txt":
            if source != "vendor/zstd/LICENSE" or not pin:
                raise BuildError("unexpected Zstandard license input")
        elif not source.startswith("assets/runtime/") and not (name in README_FILES and source == name):
            raise BuildError(f"unexpected asset input mapping: {name}")
        # 坐姿数据只在打包时缩短。保留原始源码和按需读入方式。
        if source == "src/runtime/NpcSmallGroundSitData.lua":
            raw = pack_ground_sit(raw)
        files[name] = raw
        used_sources.add(source)
    actual = {p.relative_to(project).as_posix() for p in (project / "src/runtime").rglob('*') if p.is_file()}
    if actual != {s for s in used_sources if s.startswith('src/runtime/')}:
        raise BuildError("unlisted/missing current runtime source")
    pinky = "natives/STM/WildsMakeoverProject/Constraints/WyverianPinky_DSG.jcns.102"
    generated = arm_resources.payload(files[pinky], json.loads(source_path(project, "assets/arm_helpers.json").read_bytes()))
    for name, spec in manifest.get("stock_rigs", {}).items():
        if name not in {"WMP_StockHumanFemale", "WMP_StockHumanMale"}:
            raise BuildError(f"invalid stock rig alias: {name}")
        raw = source_path(project, spec["source"]).read_bytes()
        if sha256(raw) != spec["sha256"]:
            raise BuildError(f"stock rig bytes changed: {name}")
        generated[f"natives/STM/WMPSkeleton/{name}.fbxskel.7"] = raw
    support = manifest.get("adult_support")
    if support is not None:
        palette = adult_support_resources.payload(*(source_path(project, support[name]).read_bytes()
                                                    for name in ("reset", "place")))
        if set(generated) & set(palette):
            raise BuildError("adult support resource collision")
        generated.update(palette)
    for name, raw in generated.items():
        relative(name)
        if name.casefold() in seen:
            raise BuildError(f"generated collision: {name}")
        seen.add(name.casefold())
        files[name] = raw
    metadata = {}
    for line in files['modinfo.ini'].decode('utf-8-sig').splitlines():
        key, separator, value = line.partition('=')
        if not separator or key in metadata:
            raise BuildError("invalid/duplicate modinfo field")
        metadata[key] = value
    if metadata.get('version') != version or metadata.get('author') != 'Laz, MK' or metadata.get('NameAsBundle') != 'WildsMakeoverProject':
        raise BuildError("version/author/bundle mismatch")
    if ('Main.VERSION = "' + version + '"').encode() not in files[PREFIX + 'Main.lua']:
        raise BuildError("Main.VERSION mismatch")
    forbidden = ('PrivateTiming', '__GameModDebugTiming_v1', 'wmp.visibility.phase')
    for name, raw in files.items():
        if name.endswith('.lua') and any(v.encode() in raw for v in forbidden):
            raise BuildError(f"research instrumentation in {name}")
        if name.endswith(('/BoneSystem.dll', '/BoneSystemLookupFix.dll', '/HCNpcSkeletonBinding.dll')):
            raise BuildError(f"retired/core binary in package: {name}")
    if len(files) > MAX_MEMBERS or sum(map(len, files.values())) > MAX_BYTES:
        raise BuildError("package budget")
    return manifest, files


def archive(files: dict[str, bytes]) -> bytes:
    output = io.BytesIO()
    with zipfile.ZipFile(output, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as saved:
        for name, raw in sorted(files.items()):
            item = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))
            item.compress_type, item.external_attr = zipfile.ZIP_DEFLATED, 0o100644 << 16
            saved.writestr(item, raw)
    data = output.getvalue()
    with zipfile.ZipFile(io.BytesIO(data)) as saved:
        if set(saved.namelist()) != set(files) or any(saved.read(n) != raw for n, raw in files.items()):
            raise BuildError('ZIP readback mismatch')
    return data


def write_archive(destination: Path, raw: bytes, *, check: bool = False) -> None:
    no_links(destination)
    if not destination.resolve().is_relative_to(WORK.resolve()):
        raise BuildError('output must stay inside NPCStaticReplacement_Work')
    relative(destination.resolve().relative_to(WORK.resolve()).as_posix())
    if destination.exists() and (not destination.is_file() or destination.read_bytes() != raw):
        raise BuildError('existing output differs; review or change the version, never overwrite it blindly')
    if check and not destination.is_file():
        raise BuildError('check requires an existing matching output')
    if not check and not destination.exists():
        destination.parent.mkdir(parents=True, exist_ok=True)
        with destination.open('xb') as saved:
            saved.write(raw)


def build(project: Path = PROJECT, *, check: bool = False, expect_baseline: bool = False,
          output: Path | None = None) -> dict:
    manifest, files = collect(project)
    raw = archive(files)
    digest = sha256(raw)
    if expect_baseline and digest != manifest['baseline_archive_sha256']:
        raise BuildError('rebuilt bytes differ from the frozen tested baseline')
    destination = output or WORK / ('build/WildsMakeoverProject_v' + manifest['version'] + '.zip')
    write_archive(destination, raw, check=check)
    return {'version': manifest['version'], 'archive': str(destination), 'archive_sha256': digest,
        'members': len(files), 'Lua_sources': sum(n.endswith('.lua') for n in files),
        'generated_constraints': len(files) - len(manifest['files']),
        'matches_frozen_baseline': digest == manifest['baseline_archive_sha256'],
        'check_only': check, 'installs_or_launches_game': False}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    parser.add_argument('--expect-baseline', action='store_true')
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    try:
        result = build(check=args.check, expect_baseline=args.expect_baseline, output=args.output)
    except (BuildError, OSError, ValueError, KeyError, zipfile.BadZipFile) as error:
        parser.exit(1, f'current build refused: {error}\n')
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()

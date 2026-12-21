"""Build an additive WMP SKS compatibility update and replay its mechanisms."""
from __future__ import annotations

import argparse
from hashlib import sha256
from io import BytesIO
import json
import re
from pathlib import Path
import subprocess
import sys
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
VERSION = "1.1.1-test62"
ACTORS_SHA256 = "9725feb57a2a48b2b1716a3a1d131be4fa10f6c2bcbfa88e041a7b449241e817"
BASE_ARCHIVE = "WMPSKSCompatibility_v1.1.0.zip"
BASE_SHA256 = "fc3d8d247b9a4f670a4e6a523f79e319772edbe7a171f8878ce3aaadb510d6d5"
CHANNELS_SHA256 = "4cb302cf9a0ddd4e4110242d801109cb8e27ee41540148b861922c1535aacf33"
UPSTREAM_SHA256 = "7e0a4a8eb650c90a57bd855113d35154ff8299cf83386ff5c801aef47e6fba1a"
COMPANION = "reframework/plugins/WMPSKSCompatibility.dll"
RUNTIME = {
    COMPANION,
    "reframework/plugins/WMPSksSetter.dll",
    "reframework/data/ShapeKeySystem/wmp-binding-root.marker",
}


def digest(data: bytes) -> str:
    return sha256(data).hexdigest()


def pinned(path: Path, expected: str) -> bytes:
    data = path.read_bytes()
    if digest(data) != expected:
        raise ValueError(f"archive digest differs: {path}")
    return data


def adapter(project: Path):
    sys.path.insert(0, str(project / "artifacts/sks-1.24-upstream"))
    import AdaptSKS124
    return AdaptSKS124


def official_sources(archive: bytes) -> dict[str, bytes]:
    with ZipFile(BytesIO(archive)) as source:
        return {
            path.split("/reframework/autorun/", 1)[1]: source.read(path)
            for path in source.namelist()
            if "/reframework/autorun/" in path and path.endswith(".lua")
        }


def native_admission(legacy, source: str) -> str:
    source = legacy.edit_helper(
        source, "SksCompanion",
        """function C.allow_face(face, primary)
    local b = bridge()
    return not b or b.allow_sks(face) ~= false
end

function C.allow_rig(rig)
    local b = bridge()
    return not b or b.allow_sks(rig) ~= false
end""",
        """local function native_admission(b)
    local allow = b.allow_native_sks_admission
    if type(allow) ~= "function" then return nil end
    local receipt = rawget(_G, "__WMP_SksMechanisms_v1")
    local features = type(receipt) == "table" and receipt.features
    local policy = type(features) == "table" and features.native_expression_policy
    if type(policy) == "table" and policy.state == "matched" then return allow end
end

function C.allow_face(face, primary)
    local b = bridge()
    return not b or (native_admission(b) or b.allow_sks)(face) ~= false
end

function C.allow_rig(rig)
    local b = bridge()
    return not b or (native_admission(b) or b.allow_sks)(rig) ~= false
end""",
    )
    source = legacy.edit_helper(
        source, "SksCompanion",
        '    local allow = type(b.allow_parked_sks) == "function" and b.allow_parked_sks or b.allow_sks',
        '    local allow = native_admission(b) '
        'or (type(b.allow_parked_sks) == "function" and b.allow_parked_sks) or b.allow_sks',
    )
    return legacy.edit_helper(
        source, "SksView",
        """function View.allow_hold(rig)
    local token = pauses[rig]
    return token == nil or token.keep_hold == true
end""",
        """function View.allow_hold(rig)
    local token = pauses[rig]
    return rig.__wmp_expression_allowed ~= false and rig.__wmp_expression_paused ~= true
        and (token == nil or token.keep_hold == true)
end""",
    )


def streaming_cleanup(legacy, source: str) -> str:
    key = "WMPDependencyCompatibility.SksCleanup"
    prefix = '["' + key + '"]='
    entry, = re.findall(re.escape(prefix) + r'"(?:[^"\\]|\\\d{3})*"', source)
    module = (HERE / "SksCleanup.lua").read_bytes()
    return legacy.once(source, entry, prefix + legacy.build_sks.lua(module))


def scene_lifetime(legacy, source: str) -> str:
    source = legacy.edit_helper(
        source, "SksCompanion",
        """function C.clear_registration(scope)
    parked[scope], requested[scope] = nil, nil
    parked_epochs[scope] = nil
end""",
        """function C.clear_registration(scope)
    parked[scope], requested[scope] = nil, nil
    parked_epochs[scope] = nil
end

function C.has_scene_registration()
    return next(meshes) ~= nil or parked.main and #parked.main > 0
        or parked.additional and #parked.additional > 0
end

function C.clear_scene_registration()
    meshes = setmetatable({}, {__mode = "k"})
end

function C.scene_cleanup_counts()
    if cleanup then return cleanup.calls, cleanup.original_calls end
end

function C.forget_actor(parent, retired_meshes)
    for mesh in pairs(retired_meshes) do
        local owner = meshes[mesh]
        if owner and owner.parent == parent then meshes[mesh] = nil end
    end
    for scope, candidates in pairs(parked) do
        for i = #candidates, 1, -1 do
            if candidates[i].parent == parent then table.remove(candidates, i) end
        end
        if #candidates == 0 then C.clear_registration(scope) end
    end
end""",
    )
    patch = (HERE / "SksSceneLifetimePatch.lua").read_text(encoding="ascii")
    return legacy.install_extra(source, patch, {
        "WMPDependencyCompatibility.SksSceneLifetime": (HERE / "SksSceneLifetime.lua").read_bytes(),
    })


def candidate(legacy, baseline: bytes) -> bytes:
    fragment = (HERE / "SksNativePolicyPatch.lua").read_text(encoding="ascii")
    helper = HERE / "SksNativePolicy.lua"
    from SksActorChannels import actors_and_channels
    source = native_admission(legacy, baseline.decode("ascii"))
    source = streaming_cleanup(legacy, source)
    face_hold = (HERE / "SksNativeFaceHoldPatch.lua").read_text(encoding="ascii")
    boundary = "\nreturn M\n\nend)()\nlocal Loader = (function()"
    source = legacy.once(source, boundary, "\n" + face_hold + boundary)
    source = legacy.edit_helper(
        source, "SksAnimatedPoseBatch",
        "snapshot, snapshot_targets, epsilon)\n    if entry.phase",
        "snapshot, snapshot_targets, epsilon, reuse_watched)\n    if entry.phase",
    )
    source = legacy.edit_helper(
        source, "SksAnimatedPoseBatch",
        "        p[saved.names[i]] = { unpack_pose(animated, index) }",
        """        local key = saved.names[i]
        local prior = reuse_watched and p[key]
        if prior then prior[1], prior[2], prior[3] = unpack_pose(animated, index)
        else p[key] = { unpack_pose(animated, index) } end""",
    )
    if helper.is_file():
        source = legacy.install_extra(
            source, fragment, {"WMPDependencyCompatibility.SksNativePolicy": helper.read_bytes()}
        )
    else:
        boundary = "\nreturn M\n\nend)()\nlocal Loader = (function()"
        source = legacy.once(source, boundary, "\n" + fragment + boundary)
    source = scene_lifetime(legacy, source)
    retirement = (HERE / "SksActorRetirementPatch.lua").read_text(encoding="ascii")
    source = legacy.install_extra(source, retirement, {
        "WMPDependencyCompatibility.SksActorRetirement": (HERE / "SksActorRetirement.lua").read_bytes(),
    })
    from SksActorScopes import support_scoped_expressions
    source = actors_and_channels(legacy, source)
    source = support_scoped_expressions(legacy, source)
    roster = (HERE / "LoadingRoster.lua").read_text(encoding="ascii").rstrip()
    code = legacy.once(source, boundary, "\n" + roster + "\n" + boundary).encode("ascii")
    legacy.build_sks.check_syntax(code)
    return code


def replay_streaming_cleanup(legacy, versions):
    guard = "ShapeKeySystem_Core/Guard.lua"
    inputs = {
        "cleanup": (HERE / "SksCleanup.lua").read_bytes(),
        "old_guard": versions["1.24.0"][guard],
        "new_guard": versions["1.26.0"][guard],
    }
    fields = ", ".join(f"{name}={legacy.build_sks.lua(data)}" for name, data in inputs.items())
    result = subprocess.run(["lua", "-E", str(HERE / "TestStreamingCleanup.lua")],
                            input=f"return {{{fields}}}".encode("ascii"), capture_output=True)
    if result.returncode:
        raise ValueError(result.stderr.decode("utf-8", errors="replace"))


def replay(legacy, baseline, code, upstream, required):
    versions = {"1.24.0": legacy.official_sources(), "1.26.0": official_sources(upstream)}
    replay_streaming_cleanup(legacy, versions)
    subprocess.run(["lua", "-E", str(HERE / "TestSceneLifetime.lua"),
                    str(HERE / "SksSceneLifetime.lua")], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(["lua", "-E", str(HERE / "TestActorRetirement.lua"),
                    str(HERE / "SksActorRetirement.lua")], check=True, stdout=subprocess.DEVNULL)
    results = {}
    for version, sources in versions.items():
        before = legacy.decisions(baseline, sources, f"SKS {version}")
        after = legacy.decisions(code, sources, f"SKS {version}")
        results[version] = {
            "baseline_matched": sum(row["state"] == "matched" for row in before.values()),
            "candidate_matched": sum(row["state"] == "matched" for row in after.values()),
            "changed": {name: row for name, row in after.items()
                        if row["state"] != before.get(name, {}).get("state")},
            "candidate": after,
        }
        if version == "1.24.0":
            regressions = [
                name for name, old in before.items()
                if old["state"] == "matched" and after.get(name, {}).get("state") != "matched"
            ]
            if regressions:
                raise ValueError(f"SKS 1.24 mechanisms regressed: {', '.join(sorted(regressions))}")
    guard = "ShapeKeySystem_Core/Guard.lua"
    inputs = {
        "cleanup": (HERE / "SksCleanup.lua").read_bytes(),
        "old_guard": versions["1.24.0"][guard],
        "new_guard": versions["1.26.0"][guard],
    }
    proof = subprocess.run(
        ["lua", "-E", str(HERE / "TestStreamingCleanup.lua")],
        input=("return " + legacy.build_sks.lua(inputs)).encode("ascii"),
        capture_output=True,
    )
    if proof.returncode:
        raise ValueError(proof.stderr.decode("utf-8", errors="replace"))
    results["1.26.0"]["cleanup_replay"] = proof.stdout.decode("ascii").strip()
    new_states = results["1.26.0"]["candidate"]
    missing = [name for name in required if new_states.get(name, {}).get("state") != "matched"]
    if missing:
        raise ValueError(f"SKS 1.26 mechanisms did not match: {', '.join(missing)}")
    import tempfile
    with tempfile.TemporaryDirectory() as work:
        write_transformed(legacy, code, upstream, Path(work))
        results["1.26.0"]["initial_roster"] = test_loading_roster(Path(work))
    return results


def test_loading_roster(root):
    proof = subprocess.run(["lua", "-E", str(HERE / "TestLoadingRoster.lua"),
                            str(root / "ShapeKeySystem_Core.API.lua")], capture_output=True)
    if proof.returncode:
        raise ValueError("TestLoadingRoster: " + proof.stderr.decode("utf-8", errors="replace"))
    return proof.stdout.decode("utf-8", errors="replace").strip()


def write_transformed(legacy, code, upstream, destination):
    from sks_motion_face_readers import source_replay

    tail = """
local modules = {"ShapeKeySystem_Core.API", "ShapeKeySystem_Core.ActorInstances", "ShapeKeySystem_Core.Scene", "ShapeKeySystem_Core.FaceHold"}
for i, name in ipairs(modules) do
    if i ~= 1 then assert(pkg.preload[name])(name) end
    assert(delivered[name], name .. " did not execute its transformed chunk")
end
for _, name in ipairs({"SksNativePolicy", "SksCompanion", "SksView", "SksAnimatedPoseBatch", "SksCleanup", "SksSceneLifetime", "SksActorRetirement", "SksOutfitProfiles"}) do
    local key = "WMPDependencyCompatibility." .. name
    delivered[key] = assert(raw[":WMPSKSCompatibility/" .. key], key)
end
for name, bytes in pairs(delivered) do
    print("module", name, (bytes:gsub(".", function(ch) return string.format("%02x", ch:byte()) end)))
end
"""
    scenario = {"name": "SKS transformed modules", "features": {"native_expression_policy": "matched"}}
    script = source_replay(code, official_sources(upstream), scenario, tail)
    # The replay loads everything through the actual compatibility preload. Capture
    # the source used by that chunk, since raw also includes failed compile attempts.
    script = legacy.once(script, "local observations, raw = {}, {}",
                         "local observations, raw, delivered = {}, {}, {}")
    script = legacy.once(
        script,
        'if parsed and bytes:match("^local __wmp_sks = ") then return function() return true end end',
        'if parsed and bytes:match("^local __wmp_sks = ") then\n'
        '        return function() delivered[name:sub(2)] = bytes; return true end\n    end',
    )
    run = subprocess.run(["lua", "-E", "-"], input=script.encode("ascii"), capture_output=True)
    if run.returncode:
        raise ValueError(run.stderr.decode("utf-8", errors="replace"))
    destination.mkdir(parents=True, exist_ok=True)
    hashes = {}
    for line in run.stdout.splitlines():
        if not line.startswith(b"module\t"):
            continue
        _, name, hex_source = line.decode("ascii").split("\t")
        source = bytes.fromhex(hex_source)
        (destination / f"{name}.lua").write_bytes(source)
        hashes[name] = digest(source)
    return hashes


def check_channels(legacy, code, upstream, results, key="1.28.0"):
    import tempfile

    sources = official_sources(upstream)
    after = legacy.decisions(code, sources, "SKS with split expression sources")
    for name in ("npc_admission", "native_expression_policy", "registered_npc_faces", "face_ownership", "actor_source_controls",
                 "native_facehold_animated_pose_batch", "primary_binding", "outfit_program_cache", "scene_lifetime"):
        if after.get(name, {}).get("state") != "matched":
            raise ValueError(f"missing expression compatibility: {name}")
    for name in ("raw_positions", "same_scene_actor_retirement"):
        if after[name]["state"] != "original":
            raise ValueError(f"unexpected replacement of built-in SKS work: {name}")
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        write_transformed(legacy, code, upstream, root)
        proofs = {"TestLoadingRoster": test_loading_roster(root)}
        for test, author in (("TestNativeRebuild", "API"), ("TestNativeFaceHold", "FaceHold"),
                             ("TestActorPolicy", None),
                             ("TestChannels", "Expression")):
            label = "1.28.0"
            if author:
                label = root / f"{author}.original.lua"
                label.write_bytes(sources[f"ShapeKeySystem_Core/{author}.lua"])
            proof = subprocess.run(["lua", "-E", str(HERE / (test + ".lua")), str(root), str(label)],
                                   capture_output=True)
            if proof.returncode:
                raise ValueError(f"{test}: " + proof.stderr.decode("utf-8", errors="replace"))
            proofs[test] = proof.stdout.decode("utf-8", errors="replace").strip()
    results[key] = {"candidate": after, "candidate_matched": sum(
        item["state"] == "matched" for item in after.values()), "proofs": proofs}


def package(legacy, code, members, results, out, readme):
    # Same native readers as the 1.1.0 companion. Only its authored Lua payload changes.
    dll = legacy.build_sks.build_native(
        "SKS", code, output_dir=out / "native",
        sks_source_reader=True, sks_core_playback_reader=True,
        sks_mesh_guard_reader=True, sks_eye_input_reader=True, sks_watch_fields_reader=True,
        sks_wilds_adapter_reader=True, sks_sculpt_target_reader=True, sks_mesh_state_reader=True,
        sks_rig_profile_reader=True, sks_outfit_program_reader=True, sks_motion_discovery=True,
        sks_facehold_layout=True, sks_rig_joint_reader=True, sks_binding_absence=True,
    ).read_bytes()
    if code not in dll:
        raise ValueError("compiled companion does not contain the candidate payload")
    members[COMPANION] = dll
    members["modinfo.ini"] = members["modinfo.ini"].replace(b"1.1.0", VERSION.encode("ascii"))
    members["README.md"] = (readme or HERE / "README.md").read_bytes()
    archive = out / f"WMPSKSCompatibility_v{VERSION}.zip"
    raw = legacy.build_sks.zip_members(members)
    if archive.exists() and archive.read_bytes() != raw:
        raise ValueError(f"refusing to replace a different existing candidate: {archive}")
    archive.write_bytes(raw)
    report = {
        "archive": archive.name,
        "sha256": digest(raw),
        "companion_sha256": digest(dll),
        "baseline_sha256": BASE_SHA256,
        "official_1_26_sha256": UPSTREAM_SHA256,
        "runtime": sorted(RUNTIME),
        "replay": results,
    }
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--legacy-project", type=Path, required=True,
                        help="WMPDependencyCompatibility source directory")
    parser.add_argument("--upstream", type=Path, required=True, help="official 1.26.0 ZIP used only for replay")
    parser.add_argument("--actors", type=Path, help="optional official actor-scoped SKS archive for replay")
    parser.add_argument("--channels", type=Path, help="optional official 1.28.0 ZIP for source-channel replay")
    parser.add_argument("--out", type=Path, help="destination for the compatibility candidate")
    parser.add_argument("--readme", type=Path, help="README for the candidate")
    parser.add_argument("--match", action="store_true", help="replay without compiling or writing output")
    parser.add_argument("--expect-126", action="append", default=[], metavar="MECHANISM",
                        help="require this mechanism to match official 1.26.0")
    parser.add_argument("--transformed-out", type=Path, help="local destination for the actual preloaded test modules")
    args = parser.parse_args()
    if not args.match and args.out is None:
        parser.error("supply --out or --match")
    legacy = adapter(args.legacy_project.resolve())
    upstream = pinned(args.upstream, UPSTREAM_SHA256)
    path = legacy.HERE / "release/1.1.0/dist" / BASE_ARCHIVE
    with ZipFile(BytesIO(pinned(path, BASE_SHA256))) as source:
        members = {name: source.read(name) for name in source.namelist()}
    if {name for name in members if name.startswith(("reframework/", "natives/"))} != RUNTIME:
        raise ValueError("the sealed companion contains unexpected runtime files")
    baseline = legacy.payload()
    if baseline not in members[COMPANION]:
        raise ValueError("1.1.0 source does not match the sealed companion")
    from DetachedFace import detached_faces, verify_detached, verify_contracts
    previous = candidate(legacy, baseline)
    code = detached_faces(legacy, previous, needs_pose_guard=True)
    results = replay(legacy, baseline, code, upstream, args.expect_126)
    if args.channels:
        check_channels(legacy, code, pinned(args.channels, CHANNELS_SHA256), results)
        verify_detached(legacy, code, pinned(args.channels, CHANNELS_SHA256), write_transformed, results["1.28.0"]["proofs"])
        results["1.28.0"]["face_contract"] = verify_contracts(legacy, code, previous, {
            "1.24": legacy.official_sources(), "1.26": official_sources(upstream),
            "1.28": official_sources(pinned(args.channels, CHANNELS_SHA256))})
    if args.actors:
        from SksActorScopes import verify_actor_contracts
        actors = pinned(args.actors, ACTORS_SHA256)
        check_channels(legacy, code, actors, results, key="1.29.0")
        row = results["1.29.0"]
        verify_detached(legacy, code, actors, write_transformed, row["proofs"])
        row["scope_contracts"] = verify_actor_contracts(legacy, code, official_sources(actors), row["candidate"])
    verify_detached(legacy, code, upstream, write_transformed, results["1.26.0"])
    if args.match:
        report = results
    else:
        report = package(legacy, code, members, results, args.out.resolve(), args.readme)
    if args.transformed_out:
        report["transformed_source"] = write_transformed(legacy, code, (args.actors or args.channels or args.upstream).read_bytes(),
                                                          args.transformed_out.resolve())
    encoded = json.dumps(report, indent=2)
    if not args.match:
        (args.out.resolve() / "build.json").write_text(encoded + "\n", encoding="utf-8")
    print(encoded)


if __name__ == "__main__":
    main()

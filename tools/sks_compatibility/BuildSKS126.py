"""Build an additive WMP SKS compatibility update and replay its mechanisms."""
from __future__ import annotations

import argparse
import tempfile
from hashlib import sha256
from io import BytesIO
import json
import re
from pathlib import Path
import subprocess
import sys
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
VERSION = "1.1.1-test11"
TEST12_VERSION = "1.1.1-test12"
TEST13_VERSION = "1.1.1-test13"
TEST14_VERSION = "1.1.1-test14"
TEST15_VERSION = "1.1.1-test15"
TEST16_VERSION = "1.1.1-test16"
TEST17_VERSION = "1.1.1-test17"
TEST18_VERSION = "1.1.1-test18"
TEST19_VERSION = "1.1.1-test19"
TEST20_VERSION = "1.1.1-test20"
TEST21_VERSION = "1.1.1-test21"
TEST22_VERSION = "1.1.1-test22"
TEST23_VERSION = "1.1.1-test23"
TEST24_VERSION = "1.1.1-test24"
TEST25_VERSION = "1.1.1-test25"
TEST26_VERSION = "1.1.1-test26"
TEST27_VERSION = "1.1.1-test27"
TEST30_VERSION = "1.1.1-test30"
TEST31_VERSION = "1.1.1-test31"
TEST33_VERSION = "1.1.1-test33"
TEST34_VERSION = "1.1.1-test34"
TEST35_VERSION = "1.1.1-test35"
TEST37_VERSION = "1.1.1-test37"
TEST38_VERSION = "1.1.1-test38"
TEST39_VERSION = "1.1.1-test39"
TEST40_VERSION = "1.1.1-test40"
TEST41_VERSION = "1.1.1-test41"
TEST42_VERSION = "1.1.1-test42"
TEST43_VERSION = "1.1.1-test43"
CURRENT_VERSION = "1.1.1-test133"
SCULPT_SCANS = ("sculpt_view_rows", "sculpt_scan_indices")
SCAN_NAMES = "wilds_scan_names"
SIGNATURE_WORKSPACE = "wilds_signature_workspace"
HOLD_LISTS = "native_facehold_lists"
TEST10_VERSION = "1.1.1-test10"
SCULPT_FEATURE = "sculpt_single_owner"
TEST9_VERSION = "1.1.1-test9"
TEST8_VERSION = "1.1.1-test8"
EARLY_FEATURE = "early_expired_replica"
TEST8_PAYLOAD = "a5c1bca8fd6ccc2dedfa3f3350d9f8bc14d8706fb4447730edf7b0d1c5f11e52"
TEST9_PAYLOAD = "cd2256163c59349f4bb1b13939bfd0954f031a622602ff488cf0ed9913b56574"
TEST7_VERSION = "1.1.1-test7"
TEST6_VERSION = "1.1.1-test6"
TEST5_VERSION = "1.1.1-test5"
TEST4_VERSION = "1.1.1-test4"
BASE_ARCHIVE = "WMPSKSCompatibility_v1.1.0.zip"
BASE_SHA256 = "fc3d8d247b9a4f670a4e6a523f79e319772edbe7a171f8878ce3aaadb510d6d5"
# Offline replay inputs only. The plugin selects capabilities on actual calls.
ACTOR_SAMPLES = {
    "9c3caef0fb7c60cbb20c33a9d001545290f1e8d9c32dfd34decddef7a53a2795": "1.31.0",
    "9725feb57a2a48b2b1716a3a1d131be4fa10f6c2bcbfa88e041a7b449241e817": "1.29.0",
    "0976333b5a3f05f843ba00245083eab1b168666fcbb0dfbf1ee55ae17773a4fb": "1.30.0",
}
CHANNELS_SHA256 = "4cb302cf9a0ddd4e4110242d801109cb8e27ee41540148b861922c1535aacf33"
UPSTREAM_SHA256 = "7e0a4a8eb650c90a57bd855113d35154ff8299cf83386ff5c801aef47e6fba1a"
COMPANION = "reframework/plugins/WMPSKSCompatibility.dll"
SETTER = "reframework/plugins/WMPSksSetter.dll"
RUNTIME = {
    COMPANION,
    SETTER,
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


def public_getters(legacy, code, upstream, results):
    # 两处分别判定。无法使用类方法时按当前对象查找，完整保留原写入顺序。
    patch = "ManagedAddresses.lua"
    candidate = add_feature(legacy, code, patch)
    run = subprocess.run(["lua", "-E", str(HERE / "TestManagedAddresses.lua"), str(HERE / patch)],
                         capture_output=True, check=True)
    expected = {"hold_object_address", "writer_object_address"}
    for version, raw in [("1.24.0", legacy.official_sources()), ("1.26.0", official_sources(upstream))]:
        old = legacy.decisions(code, raw, version)
        new = legacy.decisions(candidate, raw, version)
        if any(new[name]["state"] != v["state"] for name, v in old.items()):
            raise ValueError("existing mechanism changed while matching public getters")
        matched = sorted(name for name in expected if new[name]["state"] == "matched")
        if version == "1.26.0" and set(matched) != expected:
            raise ValueError("public getter sites not observed in the upstream replay")
        results[version]["object_address"] = dict(matches=matched, checks=run.stdout.decode("ascii").strip())
    return candidate


def live_cast(legacy, code, upstream, results):
    # 读档重复登记和在场角色的外观查询是两项独立能力。原模块结构不匹配时各自跳过。
    features = ("active_cast_signature", "initial_roster")
    improved = add_feature(legacy, code, "ActiveCast.lua")
    improved = add_feature(legacy, improved, "LoadingRoster.lua")
    for tag, source in (("1.24.0", legacy.official_sources()), ("1.26.0", official_sources(upstream))):
        original = legacy.decisions(code, source, tag)
        revised = legacy.decisions(improved, source, tag)
        if any(revised[name]["state"] != old["state"] for name, old in original.items()):
            raise ValueError("another compatibility feature was altered")
        matched = [k for k in features if revised[k]["state"] == "matched"]
        results[tag]["live_cast"] = {"features": matched}
    if results["1.26.0"]["live_cast"]["features"] != list(features):
        raise ValueError("expected roster operations missing from the bundled offline fixture")
    with tempfile.TemporaryDirectory() as tmp:
        old, new = Path(tmp) / "before", Path(tmp) / "after"
        a = write_transformed(legacy, code, upstream, old)
        b = write_transformed(legacy, improved, upstream, new)
        api, adapter = "ShapeKeySystem_Core.API", "ShapeKeySystem_Games.Wilds.Adapter"
        if set(a) != set(b) or {k for k in a if a[k] != b[k]} != {api, adapter}:
            raise ValueError("unexpected module change in actor registration")
        commands = {
            "identity": ["TestActiveCast.lua", old / (adapter + ".lua"), new / (adapter + ".lua")],
            "initial": ["TestLoadingRoster.lua", new / (api + ".lua")],
        }
        for key, args in commands.items():
            receipt = subprocess.run(["lua", "-E", str(HERE / args[0]), *args[1:]], capture_output=True)
            if receipt.returncode:
                raise ValueError(receipt.stderr.decode("utf-8", errors="replace"))
            results["1.26.0"]["live_cast"][key] = receipt.stdout.decode("ascii").strip()
    return improved


def live_method_reads(legacy, code, upstream, results):
    improved = add_feature(legacy, code, "LiveMethods.lua")
    feature = "live_part_methods"
    for tag, source in (("1.24.0", legacy.official_sources()), ("1.26.0", official_sources(upstream))):
        original = legacy.decisions(code, source, tag)
        revised = legacy.decisions(improved, source, tag)
        if any(revised[name]["state"] != old["state"] for name, old in original.items()):
            raise ValueError("unexpected compatibility change on part dispatch")
        results[tag][feature] = revised.get(feature, {}).get("state")
    if results["1.26.0"][feature] != "matched" or results["1.24.0"][feature] == "matched":
        raise ValueError("unexpected part lookup fixture state")
    with tempfile.TemporaryDirectory() as tmp:
        old, new = Path(tmp) / "before", Path(tmp) / "after"
        a = write_transformed(legacy, code, upstream, old)
        b = write_transformed(legacy, improved, upstream, new)
        adapter = "ShapeKeySystem_Games.Wilds.Adapter"
        if set(a) != set(b) or {k for k in a if a[k] != b[k]} != {adapter}:
            raise ValueError("unexpected module change in registered mesh lookup")
        receipt = subprocess.run(["lua", "-E", str(HERE / "TestLiveMethods.lua"),
                                  str(new / (adapter + ".lua"))], capture_output=True)
        if receipt.returncode:
            raise ValueError(receipt.stderr.decode("utf-8", errors="replace"))
        results["1.26.0"]["check_part_methods"] = receipt.stdout.decode("ascii").strip()
    return improved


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


def stable_allocations(legacy, source: str) -> str:
    # Reuse the sealed private-batch matcher, guards and scratch helper. The newer
    # Writer only requests a limit for strict adapters. The private non-strict
    # path must not query extra SDK methods. Keep the older matcher and recovery
    # chain intact for installations with their original contract.
    start = "local function weight_buffers(get, plan)"
    end = 'id = "weight_buffers", modules = {names.writer}, patch = weight_buffers,\n}'
    if source.count(start) != 1 or source.count(end) != 1:
        raise ValueError("ambiguous private Writer matcher")
    writer = source[source.index(start):source.index(end) + len(end)]
    writer = legacy.once(writer, 'id = "weight_buffers"', 'id = "native_weight_buffers"')
    writer = legacy.once(writer, "limit = @api.limit(@mesh), context = @context",
                         "limit = @api.adapter.strict_bounds and @api.limit(@mesh) or nil, context = @context")
    writer = legacy.once(writer, "borrow(@mesh, @api.limit(@mesh), @native", "borrow(@mesh, nil, @native")
    signature = (HERE / "SksSignatureAddressesPatch.lua").read_text(encoding="ascii")
    boundary = "\nreturn M\n\nend)()\nlocal Loader = (function()"
    return legacy.once(source, boundary, f"\ndo\n{writer}\nend\n{signature}" + boundary)


def replay_stable_allocations(legacy, code, sources, version):
    from sks_motion_face_readers import source_replay
    from sks_weight_buffers import HELPER, REPLAY, WRITER

    expected = {"native_weight_buffers": "matched", "weight_context_stamp": "matched",
                "weight_commit_recovery": "original", "wilds_signature_addresses": "matched"}
    fixture = (HERE / "TestStableAllocations.lua").read_text(encoding="ascii")
    if b"__wmp_try_names" in code:
        fixture += "\n" + (HERE / "TestSignatureReader.lua").read_text(encoding="ascii")
    scenario = {"name": f"SKS {version} stable allocations", "features": expected}
    tail = (f"local writer = {legacy.build_sks.lua(WRITER)}\n"
            f"local helper = {legacy.build_sks.lua(HELPER)}\n" + REPLAY + "\n" + fixture)
    script = source_replay(code, sources, scenario, tail)
    run = subprocess.run(["lua", "-E", "-"], input=script.encode("ascii"), capture_output=True)
    if run.returncode:
        raise ValueError(run.stderr.decode("utf-8", errors="replace"))
    return run.stdout.decode("ascii").splitlines()


def replay_changed_contracts(legacy, code, sources):
    writer = "ShapeKeySystem_Core/Writer.lua"
    adapter = "ShapeKeySystem_Games/Wilds/Adapter.lua"
    cases = (
        (writer, b"batch.n, batch.idx[n], batch.val[n]", b"batch.n, batch.idx[n], batch.val[n+1]"),
        (writer, b"W.flush(batch)\r\n    return writes", b"W.flush(batch)\r\n    W.kept = batch\r\n    return writes"),
        (adapter, b"e.reuse < SIG_FULL_EVERY", b"e.reuse <= SIG_FULL_EVERY"),
        (adapter, b"addrs[1] = owner.face", b"addrs[1] = owner.other_face"),
    )
    proof = {}
    for module, old, new in cases:
        mutated = sources | {module: legacy.once(sources[module], old, new)}
        name = "native_weight_buffers" if module == writer else "wilds_signature_addresses"
        decision = legacy.decisions(code, mutated, "changed contract")[name]
        if decision["state"] != "original":
            raise ValueError(f"changed SKS contract was optimized: {old}")
        proof[old.decode("ascii").splitlines()[0]] = decision
    if b"__wmp_try_names" in code:
        # Both helpers are private to the adapter. A modified helper keeps
        # its original logic without turning off unrelated scan features.
        for old, new in ((b'return ok and n or "?"', b'return ok and n or "changed"'),
                         (b'return node:call("get_GameObject"):call("getComponent(System.Type)", M_MESH_TYPE)',
                          b'return node:call("get_GameObject"):call("anotherGetter", M_MESH_TYPE)')):
            changed = sources | {adapter: legacy.once(sources[adapter], old, new)}
            from sks_motion_face_readers import source_replay
            scenario = {"name": "changed signature helper", "features": {"wilds_signature_addresses": "matched"}}
            tail = 'assert(not raw["ShapeKeySystem_Games.Wilds.Adapter"]:find("__wmp_try_names",1,true))'
            run = subprocess.run(["lua", "-E", "-"], input=source_replay(code, changed, scenario, tail).encode("ascii"),
                                 capture_output=True)
            if run.returncode:
                raise ValueError(run.stderr.decode(errors="replace"))
            proof[old.decode("ascii")] = {"reader": "original"}
    return proof


def actor_retirement_source(control=False) -> bytes:
    source = (HERE / "SksActorRetirement.lua").read_bytes()
    if not control:
        return source
    # Older comparison packages keep the original session adapter.
    start = source.index(b"function Retirement.attach_remote(")
    end = source.index(b"function Retirement.hook_rebuilt(")
    data = source[:start] + (HERE / "ControlLobbyV7.lua").read_bytes() + b"\n" + source[end:]
    if digest(data) != "9877ee14b7172d47140d7848b921b1bf9a89409677d84cee6a73c5d6914df566":
        raise ValueError("changed the legacy retirement control")
    return data


def test4_candidate(legacy, baseline: bytes, *, control=False) -> bytes:
    fragment = (HERE / "PolicyBeforeChannels.lua").read_text(encoding="ascii")
    helper = HERE / "SksNativePolicy.lua"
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
        "WMPDependencyCompatibility.SksActorRetirement": actor_retirement_source(control),
    })
    source = stable_allocations(legacy, source)
    code = source.encode("ascii")
    legacy.build_sks.check_syntax(code)
    return code


def defer_watched_pose(legacy, before: bytes) -> bytes:
    """Keep the test4 implementation as the fallback for unrecognized adapters."""
    source = before.decode("ascii")
    helper = "SksAnimatedPoseBatch"
    old_watch = """    for i, index in ipairs(saved.watched) do
        local key = saved.names[i]
        local prior = reuse_watched and p[key]
        if prior then prior[1], prior[2], prior[3] = unpack_pose(animated, index)
        else p[key] = { unpack_pose(animated, index) } end
    end"""
    anchor = "local function unpack_pose(data, i)"
    prefix = (HERE / "SksScalarRows.lua").read_text(encoding="ascii")
    watch = (HERE / "SksWatchScalar.lua").read_text(encoding="ascii")
    patch = (HERE / "SksDeferredWatchPatch.lua").read_text(encoding="ascii")
    source = legacy.edit_helper(source, helper, anchor, prefix + "\n" + anchor)
    source = legacy.edit_helper(source, helper, old_watch, watch.strip("\n"))
    boundary = "\nreturn M\n\nend)()\nlocal Loader = (function()"
    code = legacy.once(source, boundary, "\n" + patch + boundary).encode("ascii")
    legacy.build_sks.check_syntax(code)
    return code


def ordered_walk(legacy, code: bytes) -> bytes:
    """Use only the children already observed by this signature call."""
    old = (HERE / "SksSignatureAddressesPatch.lua").read_text(encoding="ascii")
    patch = (HERE / "SksSignatureWalkPatch.lua").read_text(encoding="ascii")
    updated = legacy.once(code.decode("ascii"), old, patch).encode("ascii")
    legacy.build_sks.check_syntax(updated)
    return updated


def expired_sources(legacy, code: bytes) -> bytes:
    """Only retire a verified obsolete FaceHold source. Do not retire the actor."""
    boundary = "\nreturn M\n\nend)()\nlocal Loader = (function()"
    patch = (HERE / "PolicyBeforeRetirement.lua").read_text(encoding="ascii")
    result = legacy.once(code.decode("ascii"), boundary, "\n" + patch + boundary).encode("ascii")
    legacy.build_sks.check_syntax(result)
    return result


def test8_candidate(legacy, baseline: bytes) -> bytes:
    control = ordered_walk(legacy, defer_watched_pose(legacy, test4_candidate(legacy, baseline)))
    return expired_sources(legacy, control)


def early_expiry(legacy, previous: bytes) -> bytes:
    """在 test8 上只追加经过核对的失效源处理，其他机制和原生代码不变。"""
    if digest(previous) != TEST8_PAYLOAD:
        raise ValueError("unexpected test8 source")
    patch = (HERE / "EarlyExpiryPatch.lua").read_text(encoding="utf-8")
    # 中文说明不进入 Lua 载荷。保留已验收版本的行号、缩进和末尾换行。
    patch = re.sub(r"(?m)--! .*$", "", patch).rstrip("\n") + "\n"
    boundary = "\nreturn M\n\nend)()\nlocal Loader = (function()"
    result = legacy.once(previous.decode("ascii"), boundary, "\n" + patch + boundary).encode("ascii")
    if digest(result) != TEST9_PAYLOAD:
        raise ValueError("test9 differs from the frozen production payload")
    legacy.build_sks.check_syntax(result)
    return result


def candidate(legacy, baseline: bytes) -> bytes:
    code = typed_signature(legacy, early_expiry(legacy, test8_candidate(legacy, baseline)))
    return sculpt_retirement(legacy, code)


def sculpt_retirement(legacy, code: bytes) -> bytes:
    if digest(code) != "f76a655f2a7518452541caffaa70838e70f81ed0c9d5016e09a7b1057b024cc9":
        raise ValueError("unexpected signature reader baseline")
    patch = (HERE / "SculptRetirementPatch.lua").read_text(encoding="ascii")
    boundary = "\nreturn M\n\nend)()\nlocal Loader = (function()"
    result = legacy.once(code.decode("ascii"), boundary, "\n" + patch + "\n" + boundary).encode("ascii")
    legacy.build_sks.check_syntax(result)
    return result


def replay_player_weights(legacy, previous, code, upstream, results):
    """Exercise the generated Writer, not a hand-copied version of the loop."""
    import tempfile

    with tempfile.TemporaryDirectory() as tmp:
        old, new = Path(tmp) / "prior", Path(tmp) / "current"
        write_transformed(legacy, previous, upstream, old)
        write_transformed(legacy, code, upstream, new)
        run = subprocess.run(["lua", "-E", str(HERE / "TestPlayerWeightQueue.lua"), str(old), str(new)],
                             capture_output=True, check=True)
        results["1.26.0"]["player_weight_queue"] = run.stdout.decode("ascii").strip()
        if b".can_queue_weights(" in (new / "ShapeKeySystem_Core.Writer.lua").read_bytes():
            run = subprocess.run(["lua", "-E", str(HERE / "TestPlayerWeightQueue.lua"),
                                  str(old), str(new), "npc"], capture_output=True, check=True)
            results["1.26.0"]["npc_weight_queue"] = run.stdout.decode("ascii").strip()
        run = subprocess.run(["lua", "-E", str(HERE / "TestScanNames.lua"), str(old), str(new), str(legacy.HERE.parents[1])],
                             capture_output=True)
        if run.returncode:
            raise ValueError(run.stderr.decode("utf-8", errors="replace"))
        results["1.26.0"][SCAN_NAMES] = run.stdout.decode("ascii").splitlines()
        adapter = "ShapeKeySystem_Games.Wilds.Adapter.lua"
        # Isolate storage from the adapted name reader in the same candidate.
        reference = Path(tmp) / "before-storage"
        write_transformed(legacy, player_weights(legacy, previous, workspace=False), upstream, reference)
        run = subprocess.run(["lua", "-E", str(HERE / "TestSignatureWalk.lua"), str(reference / adapter),
                              str(new / adapter), "--workspace"], capture_output=True)
        if run.returncode:
            raise ValueError(run.stderr.decode("utf-8", errors="replace"))
        results["1.26.0"][SIGNATURE_WORKSPACE] = run.stdout.decode("ascii").splitlines()

        run = subprocess.run(["lua", "-E", str(HERE / "TestHoldInputs.lua"), str(old), str(new),
                              str(legacy.HERE.parents[1])], capture_output=True)
        if run.returncode:
            raise ValueError((run.stdout + run.stderr).decode("utf-8", errors="replace"))
        results["1.26.0"][HOLD_LISTS] = run.stdout.decode("ascii").splitlines()

        # An upstream filter may replace the setter before the original buffer
        # patch captures the methods. Also cover a new callback in the loop.
        changes = (
            (b"function W.flush(batch)", b"local orig=W.set_weight; local function filter(m,i,...) "
             b"if i==2 then return false end return orig(m,i,...) end; W.set_weight=filter\nfunction W.flush(batch)"),
            (b"local s = slots[k]", b"if W.on_write then W.on_write() end; local s = slots[k]"),
        )
        for anchor, replacement in changes:
            data = BytesIO()
            with ZipFile(BytesIO(upstream)) as original, ZipFile(data, "w") as mutated:
                for name in original.namelist():
                    part = original.read(name)
                    if name.endswith("/ShapeKeySystem_Core/Writer.lua"):
                        if part.count(anchor) != 1:
                            raise ValueError("missing Writer control")
                        part = part.replace(anchor, replacement)
                    mutated.writestr(name, part)
            current = Path(tmp) / "custom"
            write_transformed(legacy, code, data.getvalue(), current)
            writer = (current / "ShapeKeySystem_Core.Writer.lua").read_bytes()
            if (b".can_queue_player(" in writer or b".can_queue_weights(" in writer
                    or b"local __wmp_sks_private_batch" not in writer):
                raise ValueError("custom Writer did not retain per-channel policy")


def reuse_reference(legacy, code: bytes) -> bytes:
    """Reuse the validated reference as scratch only after the first successful hold."""
    source = code.decode("ascii")
    # 校验姿态只交给本次调用，两个部件都采到后才交换。失败时不把它当作已提交的表情。
    edits = (
        ('    if not native.validate(pointers) then return end',
         """    if native.pack_joints then
        pointers = native.pack_joints(pointers, joints)
        if not pointers then return end
    elseif not native.validate(pointers) then return end"""),
        ("neutral = neutral, scratch = actual }", "neutral = neutral, scratch = actual }, reference"),
        ("local source = plan(entry.joints,", "local source, source_ref = plan(entry.joints,"),
        ("local target\n    local pose = entry.tpose", "local target, target_ref\n    local pose = entry.tpose"),
        ("target = plan(pose.joints,", "target, target_ref = plan(pose.joints,"),
        ("target_pose = pose, watched = {}, names = {} }",
         "target_pose = pose, watched = {}, names = {} }, source_ref, target_ref"),
        ("    if saved == nil then\n        local ok, initialized = pcall(initialize,",
         "    local source_ref, target_ref\n    if saved == nil then\n"
         "        local ok, initialized\n        ok, initialized, source_ref, target_ref = pcall(initialize,"),
        ("saved.source.animated = saved.source.animated, animated",
         "saved.source.animated = saved.source.animated or source_ref, animated"),
        ("target.animated = target.animated, target_animated",
         "target.animated = target.animated or target_ref, target_animated"),
    )
    for before, after in edits:
        source = legacy.edit_helper(source, "SksAnimatedPoseBatch", before, after)
    result = source.encode("ascii")
    legacy.build_sks.check_syntax(result)
    return result


def npc_weight_queue(legacy, code: bytes) -> bytes:
    patch = code.decode("ascii")
    # 只在 Writer 的纯数值批次里询问扩展接口。画外判断仍只能使用联机猎人接口。
    patch = legacy.edit_helper(patch, 'SksCompanion', "    return b and native_admission(b) and type(b.can_queue_player_weights) == \"function\"\n        and b.can_queue_player_weights(owner)",
                       "    if not b or not native_admission(b) then return false end\n    local ask = b.can_queue_batch_weights or b.can_queue_player_weights\n    return type(ask) == \"function\" and ask(owner)")
    patch = legacy.edit_helper(patch, 'SksCompanion', "Unregistered meshes, custom policies and NPCs stay on SKS.",
                        "Unknown owners and custom policies use the original queue.")
    patch = legacy.edit_helper(patch, "SksCompanion", "function C.can_queue_player(mesh)", "function C.can_queue_weights(mesh)")
    patch = legacy.once(patch, "__wmp_sks.can_queue_player(@mesh)", "__wmp_sks.can_queue_weights(@mesh)")
    patch = legacy.once(patch, "type(__wmp_sks.can_queue_player)", "type(__wmp_sks.can_queue_weights)")
    result = patch.encode("ascii")
    legacy.build_sks.check_syntax(result)
    return result


def player_weights(legacy, code: bytes, *, workspace=True) -> bytes:
    # Extend only the native private-buffer path. An unrecognized loop retains the old per-channel route.
    source = code.decode("ascii")
    patch = (HERE / "PlayerWeightQueue.lua").read_text(encoding="ascii")
    owner, loop, begin, queue = [part.strip() for part in patch.split("-- section --")]
    anchor = "function C.park(scope, candidates)"
    source = legacy.edit_helper(source, "SksCompanion", anchor, owner + "\n\n" + anchor)
    head, marker, body = source.rpartition("local function weight_buffers(get, plan)")
    if not marker:
        raise ValueError("private buffer patch missing")
    end = body.index('id = "native_weight_buffers"')
    span, rest = body[:end], body[end:]
    here = '    local declaration = find(d, "local @batch for", t, write)'
    span = legacy.once(span, here, here + "\n    " + loop)
    span = legacy.once(span, '"local __wmp_sks_private_batch", t)', '"local __wmp_sks_private_batch, __wmp_queue", t)')
    private = "__wmp_sks_private_batch = @batch and @batch.__wmp_owned_writer and @batch"
    span = legacy.once(span, private, private + "\n]=] .. (supported and [=[\n        " + begin + "\n]=] or '') .. [=[")
    span = legacy.once(span, "if __wmp_sks_current_writer(@mesh,", queue + "\nif __wmp_added or __wmp_sks_current_writer(@mesh,")
    boundary = "\nreturn M\n\nend)()\nlocal Loader = (function()"
    scan = (HERE / "ScanNamesPatch.lua").read_text(encoding="ascii")
    scan += "\n" + (HERE / "HoldInputsPatch.lua").read_text(encoding="ascii")
    if workspace:
        scan += "\n" + (HERE / "SignatureWorkspacePatch.lua").read_text(encoding="ascii")
    result = legacy.once(head + marker + span + rest, boundary, "\n" + scan + "\n" + boundary).encode("ascii")
    legacy.build_sks.check_syntax(result)
    return result


def replay_sculpt(legacy, before, code, upstream, results):
    from sks_motion_face_readers import source_replay
    import tempfile

    official = official_sources(upstream)
    for version, sources in (("1.26.0", official), ("1.24.0", legacy.official_sources()),
                             ("1.23.0", legacy.older_sources())):
        prior = legacy.decisions(before, sources, "test10 " + version)
        current = legacy.decisions(code, sources, "sculpt " + version)
        expected = "matched" if version == "1.26.0" else "original"
        extra = {SCAN_NAMES, SIGNATURE_WORKSPACE, HOLD_LISTS} if b"__wmp_read_object_name" in code else set()
        if set(current) != set(prior) | frame_features(code) | {SCULPT_FEATURE} | extra or current[SCULPT_FEATURE]["state"] != expected:
            raise ValueError("sculpt identity contract: " + version)
        if any(current[k]["state"] != v["state"] for k, v in prior.items()):
            raise ValueError("sculpt changed other features: " + version)
    key = "ShapeKeySystem_Core/Sculpt.lua"
    changed = official | {key: official[key].replace(b"sculpt mesh no longer ready:", b"changed failure:")}
    if legacy.decisions(code, changed, "changed error")[SCULPT_FEATURE]["state"] != "original":
        raise ValueError("modified error path must retain original handling")
    tail = """
for _,n in ipairs({"ShapeKeySystem_Core.Sculpt","ShapeKeySystem_Core.API"}) do
    if pkg.preload[n] then pkg.preload[n](n) end
    print("##"..n.."##")
    print(assert(raw[n]))
end
"""
    script = source_replay(code, official, {"name": "sculpt retirement", "features": {SCULPT_FEATURE: "matched"}}, tail)
    run = subprocess.run(["lua", "-E", "-"], input=script.encode("ascii"), capture_output=True, check=True)
    with tempfile.TemporaryDirectory() as tmp:
        for name in ("ShapeKeySystem_Core.API", "ShapeKeySystem_Core.Sculpt"):
            marker = ("##" + name + "##").encode("ascii")
            if run.stdout.count(marker) != 1:
                raise ValueError("missing transformed " + name)
            body = run.stdout.split(marker)[1].split(b"##ShapeKeySystem_Core.", 1)[0]
            (Path(tmp) / (name + ".lua")).write_bytes(body)
        proof = subprocess.run(["lua", "-E", str(HERE / "TestSculptRetirement.lua"), tmp,
                                str(HERE / "SksActorRetirement.lua")], capture_output=True)
        if proof.returncode:
            raise ValueError(proof.stderr.decode("utf8","replace"))
        results["1.26.0"]["sculpt_retirement"] = proof.stdout.decode("ascii").strip()


def typed_signature(legacy, previous: bytes) -> bytes:
    """Bind SDK getters only for the checked full-read branch."""
    if digest(previous) != TEST9_PAYLOAD:
        raise ValueError("unexpected signature baseline")
    source = previous.decode("ascii")
    first = '    add(plan, key, d, "replace", first, [=[\nlocal __wmp_pos, @child = 1'
    extension = (HERE / "SignatureReaderPatch.lua").read_text(encoding="ascii")
    source = legacy.once(source, first, extension + "\n\n" + first)
    source = legacy.once(source, '    @child = __wmp_nodes[1]\nelse\n    @child = @root:call',
                         ']=] .. typed .. [=[\nelse\n    @child = @root:call')
    source = legacy.once(source, 'signature.header, [=[\n-- A borrowed vector',
                         'signature.header, prefix .. [=[\n-- A borrowed vector')
    result = source.encode("ascii")
    legacy.build_sks.check_syntax(result)
    return result


def replay_early_expiry(legacy, previous, code, upstream, results):
    from sks_motion_face_readers import source_replay

    decisions = {}
    author = official_sources(upstream)
    for version, sources in (("1.26.0", author), ("1.24.0", legacy.official_sources()),
                             ("1.23.0", legacy.older_sources())):
        before = legacy.decisions(previous, sources, "test8 " + version)
        after = results[version]["candidate"] if version in results else legacy.decisions(code, sources, version)
        expected = "matched" if version == "1.26.0" else "original"
        extra = {SCULPT_FEATURE} if b"__wmp_sculpt_owner" in code else set()
        if b"__wmp_read_object_name" in code:
            extra.update((SCAN_NAMES, SIGNATURE_WORKSPACE, HOLD_LISTS))
        if (set(after) != set(before) | frame_features(code) | {EARLY_FEATURE} | extra
                or any(after[k]["state"] != v["state"] for k, v in before.items())
                or after[EARLY_FEATURE]["state"] != expected):
            raise ValueError("unexpected SKS early-expiry contract: " + version)
        decisions[version] = after[EARLY_FEATURE]

    # 借用现有 FaceHold 替身完成七轮预热，后续使用本次实际生成的驱动和退场代码。
    fixture = (HERE / "TestExpiredSource.lua").read_text(encoding="ascii")
    marker = "    for _,r in ipairs(current.list) do r.joint.valid=false end"
    if fixture.count(marker) != 1:
        raise ValueError("expired-source fixture changed")
    fixture = fixture.split(marker, 1)[0] + (HERE / "TestEarlyExpiry.lua").read_text(encoding="ascii")
    lit = legacy.build_sks.lua
    retirement = (HERE / "SksActorRetirement.lua").read_bytes()
    if b"remote_refresh_scope" in code:
        # The scoped path also returns the root it has just validated. Exercise
        # that exact helper, including the original two-argument readiness calls.
        signature = b"function adapter.wmp_remote_rebuild_ready(expected, mesh_ready)"
        finish = b'return found and "ready" or "wait"'
        if retirement.count(signature) != 1 or retirement.count(finish) != 1:
            raise ValueError("retirement adapter contract changed")
        retirement = retirement.replace(signature, signature[:-1] + b", supply_root)").replace(
            finish, b'if found and supply_root then return "ready", root end\n        ' + finish)
    if lit(retirement).encode("ascii") not in code:
        raise ValueError("missing original test8 retirement helper")
    cases = ("first normal tenth primary released live unknownmesh getterthrows guardthrows guardnil "
             "partial unknown short stale forget renew replaced differentface differenttarget warm "
             "menu shared duplicate other skip no_pose").split()
    tail = '''
local hold="ShapeKeySystem_Core.FaceHold"
if pkg.preload[hold] then pkg.preload[hold](hold) end
local a=assert(raw["ShapeKeySystem_Core.API"])
local function section(start,finish)
    local i=assert(a:find(start,1,true),start)
    local j=assert(a:find(finish,i,true),finish)
    return a:sub(i,j-1)
end
local wrapper=""
if a:find("local function __wmp_actor_scan(",1,true) then
    wrapper="local __wmp_actor_list_only "..section("local function __wmp_actor_scan(","local MENU_SCAN_FRAMES")
end
local drive=section("local function __wmp_early(","local function update_live(")
assert(drive:find("pcall(__wmp_early",1,true)<drive:find("X.read(rig",1,true))
local data={
    transformed=assert(raw[hold]),
    helper=assert(raw[":WMPSKSCompatibility/WMPDependencyCompatibility.SksAnimatedPoseBatch"]),
    flow=wrapper..section("local function retire_rig(","local function bind_raw(")..drive..
        section(a:find("local function __wmp_prepare_motion()",1,true)
            and "local function __wmp_prepare_motion()" or "function SKS.prepare_motion()", "function SKS.update_motion()")..
        "return function() "..section("if not FaceHold.capturing() then","        update_live()").." end",
    retire='''+lit(retirement)+''',cases='''+lit(cases)+'''
}
assert(not a:find("Rows11 path=",1,true))
assert(load('''+lit(fixture.encode('ascii'))+''',"=early-test","t"))(data)
'''
    scenario = {"name": "early expiry", "features": {EARLY_FEATURE: "matched"}}
    script = source_replay(code, author, scenario, tail)
    trial = subprocess.run(["lua", "-E", "-"], input=script.encode("ascii"), capture_output=True)
    if trial.returncode:
        raise ValueError((trial.stdout + trial.stderr).decode("utf-8", "replace"))
    lines = trial.stdout.decode("ascii").splitlines()
    if f"PASS early expiry: {len(cases)} cases" not in lines:
        raise ValueError("early-expiry fixture did not finish")
    return {"versions": decisions, "cases": cases, "results": lines,
            "test8_payload_sha256": digest(previous), "candidate_payload_sha256": digest(code)}


def replay_expiry(legacy, previous, code, upstream, results, *, include_early=False):
    from sks_mechanisms import SETUP
    from sks_motion_face_readers import source_replay

    feature = "expired_source_joints"
    versions = {"1.26.0": official_sources(upstream), "1.24.0": legacy.official_sources(),
                "1.23.0": legacy.older_sources()}
    decisions = {}
    for version, sources in versions.items():
        control = legacy.decisions(previous, sources, "test6 " + version)
        changed = results[version]["candidate"] if version in results else legacy.decisions(code, sources, version)
        added = {feature, EARLY_FEATURE} if include_early else {feature}
        if b"__wmp_sculpt_owner" in code:
            added.add(SCULPT_FEATURE)
        if b"__wmp_read_object_name" in code:
            added.update((SCAN_NAMES, SIGNATURE_WORKSPACE, HOLD_LISTS))
        if set(changed) != set(control) | frame_features(code) | added or any(
                changed[k]["state"] != v["state"] for k, v in control.items()):
            raise ValueError("changed a previous SKS feature: " + version)
        if changed[feature]["state"] != ("matched" if version == "1.26.0" else "original"):
            raise ValueError("unexpected FaceHold lifecycle: " + version)
        decisions[version] = changed[feature]
    author = versions["1.26.0"]
    key = "ShapeKeySystem_Core/FaceHold.lua"
    altered = author | {key: legacy.once(author[key], b'        e.layers, e.rates = nil, nil\n        e.phase = "await"',
                                        b'        e.layers, e.rates = {}, {}\n        e.phase = "await"')}
    if legacy.decisions(code, altered, "changed layer cleanup")[feature]["state"] != "original":
        raise ValueError("claimed an unsupported layer contract")
    prior = ("local previous = (function()\nlocal payload = " + legacy.build_sks.lua(previous)
             + '\nlocal scenario = {name="test6",features={}}\n' + SETUP + "\nreturn raw\nend)()\n")
    test = legacy.build_sks.lua((HERE / "TestExpiredSource.lua").read_bytes())
    tail = f"""
assert(load({test}, "=expired-tests", "t"))({{
    original=input["ShapeKeySystem_Core.FaceHold"],
    previous=previous["ShapeKeySystem_Core.FaceHold"],
    transformed=raw["ShapeKeySystem_Core.FaceHold"],
    helper=raw[":WMPSKSCompatibility/WMPDependencyCompatibility.SksAnimatedPoseBatch"]
}})
"""
    scenario = {"name":"FaceHold retirement", "features": {feature:"matched"}}
    script = source_replay(code, author, scenario, prior + tail)
    replayed = subprocess.run(["lua", "-E", "-"], input=script.encode("ascii"), capture_output=True)
    if replayed.returncode:
        raise ValueError((replayed.stdout + replayed.stderr).decode("utf8", "replace"))
    return {"versions": decisions, "changed_contract": "original",
            "results": replayed.stdout.decode("ascii").splitlines()}


def replay_deferred_pose(legacy, previous, code, upstream, results, *, include_expiry=False, include_early=False, num_buffers=4):
    from sks_mechanisms import SETUP
    from sks_motion_face_readers import source_replay

    feature = "deferred_watched_pose"
    author = official_sources(upstream)
    scenario = {"name": "SKS 1.26 watched poses", "features": {feature: "matched"}}
    prior = ("local previous = (function()\nlocal payload = " + legacy.build_sks.lua(previous)
             + '\nlocal scenario = {name="test4",features={}}\n' + SETUP + "\nreturn raw\nend)()\n")
    full = legacy.build_sks.lua((HERE / "TestNativeFaceHold.lua").read_bytes())
    trial = f"local num_buffers = {num_buffers}\n" + (HERE / "TestDeferredWatch.lua").read_text(encoding="ascii")
    public_replay = f"""
assert(load({full}, "=public-pose-test", "t"))({{
    original=input["ShapeKeySystem_Core.FaceHold"],
    transformed=raw["ShapeKeySystem_Core.FaceHold"],
    helper=raw[":WMPSKSCompatibility/WMPDependencyCompatibility.SksAnimatedPoseBatch"]
}})
"""
    script = source_replay(code, author, scenario, prior + public_replay + trial)
    run = subprocess.run(["lua", "-E", "-"], input=script.encode("ascii"), capture_output=True)
    if run.returncode:
        raise ValueError(run.stderr.decode("utf-8", errors="replace"))
    proof = {
        "scope": "Offline Lua and SDK stand-ins. Allocation bytes and times do not represent live frames.",
        "test4_payload_sha256": digest(previous),
        "candidate_payload_sha256": digest(code),
        "fixture": run.stdout.decode("ascii").splitlines(),
        "compatibility": {},
        "changed_contracts": {},
    }
    for version, sources in (("1.26.0", author), ("1.24.0", legacy.official_sources()),
                             ("1.23.0", legacy.older_sources())):
        before = legacy.decisions(previous, sources, "test4 " + version)
        after = results[version]["candidate"] if version in results else legacy.decisions(code, sources, version)
        expected = "matched" if version == "1.26.0" else "original"
        same = all(after.get(k, {}).get("state") == v["state"] for k, v in before.items())
        added = {feature, "expired_source_joints"} if include_expiry else {feature}
        if include_early:
            added.add(EARLY_FEATURE)
        if b"__wmp_sculpt_owner" in code:
            added.add(SCULPT_FEATURE)
        if b"__wmp_read_object_name" in code:
            added.update((SCAN_NAMES, SIGNATURE_WORKSPACE, HOLD_LISTS))
        if not same or set(after) - set(before) != frame_features(code) | added or after[feature]["state"] != expected:
            raise ValueError(f"unexpected SKS mechanism change for {version}")
        proof["compatibility"][version] = after[feature]
    for module, old, new in (
        ("ShapeKeySystem_Core/FaceHold.lua", b"p = p and p[name]", b"p = p and p[name]; H.in_use = p"),
        ("ShapeKeySystem_Games/Wilds/Adapter.lua", b"local hp, hr = FaceHold.pose(addr, spec.bone or name)",
         b"local hp, hr = FaceHold.pose(addr, name)"),
        ("ShapeKeySystem_Core/BoneSignals.lua", b"return B.measure(spec, sample(name))",
         b"return B.measure(spec, sample(name), true)"),
    ):
        mutated = author | {module: legacy.once(author[module], old, new)}
        row = legacy.decisions(code, mutated, "changed pose contract")[feature]
        if row["state"] != "original":
            raise ValueError(f"changed SKS adapter was optimized: {module}")
        proof["changed_contracts"][module] = row
    return proof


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
        results[version]["stable_allocations"] = replay_stable_allocations(legacy, code, sources, version)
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
    results["1.26.0"]["changed_contracts"] = replay_changed_contracts(legacy, code, versions["1.26.0"])
    new_states = results["1.26.0"]["candidate"]
    missing = [name for name in required if new_states.get(name, {}).get("state") != "matched"]
    if missing:
        raise ValueError(f"SKS 1.26 mechanisms did not match: {', '.join(missing)}")
    return results


def write_transformed(legacy, code, upstream, destination):
    from sks_motion_face_readers import source_replay

    tail = """
local modules = {"ShapeKeySystem_Core.API", "ShapeKeySystem_Core.ActorInstances", "ShapeKeySystem_Core.Scene", "ShapeKeySystem_Core.FaceHold",
    "ShapeKeySystem_Core.Writer", "ShapeKeySystem_Games.Wilds.Adapter"}
if state.features.deferred_watched_pose and state.features.deferred_watched_pose.state == "matched" then
    modules[#modules+1] = "ShapeKeySystem_Core.BoneSignals"
end
if state.features.rig_refresh_scratch and state.features.rig_refresh_scratch.state=="matched" then
    modules[#modules+1]="ShapeKeySystem_Core.Profile"
end
if state.features.scene_channel_keys and state.features.scene_channel_keys.state=="matched" then
    modules[#modules+1]="ShapeKeySystem_Core.Names"
end
if state.features.ready_mesh_status and state.features.ready_mesh_status.state=="matched" then
    modules[#modules+1]="ShapeKeySystem_Core.Guard"
end
if state.features.sculpt_scan_indices and state.features.sculpt_scan_indices.state=="matched" then
    modules[#modules+1]="ShapeKeySystem_Core.Sculpt"
end
if state.features.metric_sort_storage and state.features.metric_sort_storage.state=="matched" then
    modules[#modules+1]="ShapeKeySystem_Core.Perf"
end
if state.features.idle_condition_tables and state.features.idle_condition_tables.state=="matched" then
    modules[#modules+1]="ShapeKeySystem_Core.CondExpr"
end
if state.features.lazy_signal_context and state.features.lazy_signal_context.state=="matched" then
    modules[#modules+1]="ShapeKeySystem_Core.NativeSignals"
end
for i, name in ipairs(modules) do
    if i ~= 1 then assert(pkg.preload[name])(name) end
    assert(delivered[name], name .. " did not execute its transformed chunk")
end
for _, name in ipairs({"SksNativePolicy", "SksCompanion", "SksView", "SksAnimatedPoseBatch", "SksCleanup", "SksSceneLifetime", "SksActorRetirement", "SksWeightBuffers"}) do
    local key = "WMPDependencyCompatibility." .. name
    delivered[key] = assert(raw[":WMPSKSCompatibility/" .. key], key)
end
for name, bytes in pairs(delivered) do
    print("module", name, (bytes:gsub(".", function(ch) return string.format("%02x", ch:byte()) end)))
end
"""
    scenario = {"name": "SKS 1.26 transformed modules", "features": {"native_expression_policy": "matched"}}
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


FRAME_MODULES = ("Perf", "CondExpr", "NativeSignals")
FRAME_FEATURES = ("outfit_profile_module", "tick_laps", "wilds_primary_reads",
                  "metric_sort_storage", "idle_condition_tables", "lazy_signal_context")


def frame_improvements(legacy, code: bytes) -> bytes:
    boundary = "\nreturn M\n\nend)()\nlocal Loader = (function()"
    patch = (HERE / "FrameWorkPatch.lua").read_text(encoding="ascii").rstrip()
    result = legacy.once(code.decode("ascii"), boundary, "\n" + patch + "\n" + boundary).encode("ascii")
    legacy.build_sks.check_syntax(result)
    return result


def add_feature(legacy, code: bytes, filename: str) -> bytes:
    boundary = "\nreturn M\n\nend)()\nlocal Loader = (function()"
    patch = (HERE / filename).read_text("ascii").rstrip()
    result = legacy.once(code.decode("ascii"), boundary, "\n" + patch + "\n" + boundary).encode("ascii")
    legacy.build_sks.check_syntax(result)
    return result


def part_walk(legacy, code):
    return add_feature(legacy, code, "CurrentPartWalk.lua")


def frame_features(code):
    features = set(FRAME_FEATURES) if b"__wmp_fourth" in code else set()
    if b'current_part_walk' in code:
        features.add("current_part_walk")
    features.update(name for name in SCULPT_SCANS if name.encode("ascii") in code)
    if b"buffered_signal_rules" in code:
        features.add("buffered_signal_rules")
    for feature in ("sculpt_copy_rows", "scene_channel_keys", "sculpt_scalar_inventory", "rig_refresh_scratch",
                    "signature_class_calls", "scene_stream_digest", "late_target_weights", "sculpt_owner_masks", "actor_debug_rows", "npc_part_dispatch", "ordered_signature", "retire_pose_snapshot", "first_pose_reference", "compact_neutral_capture", "actor_expression_view_reuse", "remote_pose_visibility", "direct_children", "actor_signature_buffer", "rebuild_workspace", "remote_refresh_scope", "private_base_storage"):
        if feature.encode() in code:
            features.add(feature)
    return features


def build_frame_companion(legacy, code: bytes, root: Path) -> Path:
    """Compile a private reader with exactly three additional SKS module paths."""
    root.mkdir(parents=True, exist_ok=True)
    orig = legacy.HERE.parents[1] / "src"
    bootstrap = (orig / "Bootstrap.cpp").read_text("utf8")
    # An anonymous namespace embeds the build path in MSVC COMDAT names.
    bootstrap = legacy.once(bootstrap, 'namespace {\nconst REFrameworkPluginFunctions* functions =',
                            'namespace wmp_sks_runtime {\nconst REFrameworkPluginFunctions* functions =')
    export = 'extern "C" __declspec(dllexport) void reframework_plugin_required_version'
    bootstrap = legacy.once(bootstrap, export, 'using namespace wmp_sks_runtime;\n\n'+export)
    reader = (orig / "SksSourceReader.hpp").read_text("utf8")
    # A local lambda also derives its COMDAT name from the absolute source path.
    # Keep the reader's one-time initialization, empty return and allowlist.
    reader = legacy.once(reader, """const std::filesystem::path& autorun_root() {
    static const auto root = []() -> std::filesystem::path {""",
                         "static std::filesystem::path locate_autorun_directory() {")
    reader = legacy.once(reader, """    }();
    return root;
}""", """}

const std::filesystem::path& autorun_root() {
    static const auto root = locate_autorun_directory();
    return root;
}""")
    marker = '        L"ShapeKeySystem_Core/API.lua",'
    extra = ''.join(f'\n        L"ShapeKeySystem_Core/{name}.lua",' for name in FRAME_MODULES)
    extra += '\n        L"ShapeKeySystem_Core/ActorView.lua",'
    (root / "SksSourceReader.hpp").write_text(legacy.once(reader, marker, marker + extra), "utf8")
    (root / "Bootstrap.cpp").write_text(bootstrap, "utf8")
    rows = [",".join(map(str, code[i:i+40])) for i in range(0, len(code), 40)]
    (root / "Payload.hpp").write_text(
        "static constexpr char kPayload[] = {\n" + ",\n".join(rows) + ",\n0};\n", "ascii")
    compiler, sdk, library, env = legacy.build_sks.toolchain()
    flags = ("SOURCE_READER", "CORE_PLAYBACK_READER", "MESH_GUARD_READER", "EYE_INPUT_READER",
             "WATCH_FIELDS_READER", "WILDS_ADAPTER_READER", "SCULPT_TARGET_READER",
             "MESH_STATE_READER", "RIG_PROFILE_READER", "OUTFIT_PROGRAM_READER", "MOTION_DISCOVERY",
             "FACEHOLD_LAYOUT", "RIG_JOINT_READER", "BINDING_ABSENCE")
    target = root / "WMPSKSCompatibility.dll"
    args = [str(compiler), "/nologo", "/std:c++17", "/EHsc", "/W4", "/WX", "/O2", "/MT", "/utf-8", "/LD"]
    args += ["/DWMP_SKS_" + f for f in flags]
    args += [f"/I{sdk / 'include'}", f"/I{sdk / 'dependencies/lua/src'}", f"/I{orig}", "Bootstrap.cpp",
             str(library), "bcrypt.lib", f"/Fe:{target}", "/link", "/INCREMENTAL:NO", "/Brepro"]
    subprocess.run(args, cwd=root, env=env, check=True)
    dll = target.read_bytes()
    for name in FRAME_MODULES:
        if ("ShapeKeySystem_Core/" + name + ".lua").encode("utf-16-le") not in dll:
            raise ValueError("missing reader module " + name)
    return target


def replay_frames(legacy, previous, code, upstream, results):
    from sks_motion_face_readers import source_replay
    import tempfile
    official = official_sources(upstream)
    current = results["1.26.0"]["candidate"]
    if not all(current[k]["state"] == "matched" for k in FRAME_FEATURES):
        raise ValueError("one or more SKS frame optimizations failed to load")
    with tempfile.TemporaryDirectory() as tmp:
        old, new = Path(tmp) / "old", Path(tmp) / "new"
        write_transformed(legacy, previous, upstream, old)
        write_transformed(legacy, code, upstream, new)
        for path in old.glob("*.lua"):
            if path.name not in ("ShapeKeySystem_Core.API.lua", "ShapeKeySystem_Games.Wilds.Adapter.lua") and not (
                    (path.name == "ShapeKeySystem_Core.Scene.lua" and b"current_part_walk" in code)
                    or (path.name == "ShapeKeySystem_Core.Names.lua"
                        and b"scene_channel_keys" in code and current["scene_channel_keys"]["state"] == "matched")
                    or (path.name == "ShapeKeySystem_Core.Sculpt.lua"
                        and b"sculpt_copy_rows" in code and current["sculpt_copy_rows"]["state"] == "matched")
                    or (path.name == "ShapeKeySystem_Core.BoneSignals.lua"
                        and b"buffered_signal_rules" in code and current["buffered_signal_rules"]["state"] == "matched")):
                observed = (new / path.name).read_bytes()
                if path.name == "ShapeKeySystem_Core.ActorInstances.lua" and current.get("actor_debug_rows", {}).get("state") == "matched":
                    # Actor state is the only new writer. Compare every byte outside
                    # its new helper and the one replacement in the publish row.
                    pos = observed.index(b"\nlocal __wmp_snapshot_copy")
                    stop = observed.index(b"local function publish(", pos)
                    restored = observed[:pos] + observed[stop:]
                    observed = legacy.once(restored, b"\ngains=__wmp_copy_gains(rig.gains)\n",
                                           b"gains = U.copy(rig.gains)")
                if observed != path.read_bytes():
                    raise ValueError("unexpected frame patch change in " + path.name)
        for name in FRAME_MODULES:
            key = "ShapeKeySystem_Core/" + name + ".lua"
            (old / key.replace("/", ".")).write_bytes(official[key])
        check = subprocess.run(
            ["lua", "-E", str(HERE / "TestFrameWork.lua"), str(old), str(new),
             str(legacy.HERE.parents[1] / "src/SksOutfitProfiles.lua")], capture_output=True)
        if check.returncode:
            raise ValueError((check.stdout + check.stderr).decode("utf8", "replace"))
        proof = {"functional": check.stdout.decode("ascii").splitlines(), "cases": []}
        # Older adapters have fewer metrics and use the author's actor options.
        # Compare each with its own control, including its own feature decisions.
        core = ("API", "CondExpr", "Perf", "NativeSignals")
        modules = ["ShapeKeySystem_Core." + name for name in core] + ["ShapeKeySystem_Games.Wilds.Adapter"]
        for label, inputs in (("1.24.0", legacy.official_sources()), ("1.23.0", legacy.older_sources())):
            before = legacy.decisions(previous, inputs, "previous frame policy")
            after = legacy.decisions(code, inputs, "current frame policy")
            if not all(after[k]["state"] == v["state"] for k, v in before.items()):
                raise ValueError("preexisting mechanism mismatch on " + label)
            if not all(after[k]["state"] == "matched" for k in FRAME_FEATURES):
                raise ValueError("missing frame mechanism on sealed " + label)
            for blob, directory in ((previous, old), (code, new)):
                tail = f"local modules = {legacy.build_sks.lua(modules)}\n" + """
for _,n in ipairs(modules) do
    if n ~= "ShapeKeySystem_Core.API" and pkg.preload[n] then pkg.preload[n](n) end
    local b = assert(raw[n] or input[n])
    print("frame", n, (b:gsub(".",function(c)return string.format("%02x",c:byte()) end)))
end
"""
                replay = source_replay(blob, inputs, {"name": label, "features": {}}, tail)
                control = subprocess.run(["lua", "-E", "-"], input=replay.encode("ascii"), capture_output=True, check=True)
                pending = set(modules)
                for row in control.stdout.splitlines():
                    if row.startswith(b"frame\t"):
                        _, name, content = row.decode("ascii").split("\t")
                        pending.remove(name)
                        (directory / (name + ".lua")).write_bytes(bytes.fromhex(content))
                if pending:
                    raise ValueError("missing frame modules for " + label)
            check = subprocess.run(check.args, capture_output=True)
            if check.returncode:
                raise ValueError((check.stdout + check.stderr).decode("utf8", "replace"))
            proof[label] = check.stdout.decode("ascii").splitlines()
    def case(name, sources, disabled=(), **options):
        expected = {k: "original" if k in disabled else "matched" for k in FRAME_FEATURES}
        expected["native_expression_policy"] = "matched"
        tested = source_replay(code, sources, dict(name=name, features=expected, **options), "")
        check = subprocess.run(["lua", "-E", "-"], input=tested.encode("ascii"), capture_output=True)
        if check.returncode:
            raise ValueError(name + " " + check.stderr.decode("utf8", "replace"))
        proof["cases"].append(name)
    case("different game", official, game="other")
    for name, feature in zip(FRAME_MODULES, FRAME_FEATURES[3:]):
        module = "ShapeKeySystem_Core." + name
        key = "ShapeKeySystem_Core/" + name + ".lua"
        case("first " + name, official, first=module)
        case("loaded " + name, official, [feature], loaded=module)
        case("preloaded " + name, official, [feature], preloaded=module)
        case("missing " + name, {k:b for k,b in official.items() if k != key}, [feature], absent=module)
    for key, before, after, feature in (
        ("ShapeKeySystem_Core/Perf.lua", b"* 0.95", b"* 0.975", "metric_sort_storage"),
        ("ShapeKeySystem_Core/CondExpr.lua", b"local changed = false", b"local changed = false; publish(want_of)", "idle_condition_tables"),
        ("ShapeKeySystem_Core/NativeSignals.lua", b"function N.tick(adapter, stable, context)",
         b"function N.tick(adapter, stable, context, other)", "lazy_signal_context"),
        ("ShapeKeySystem_Games/Wilds/Adapter.lua", b'call("get_IsSetUp")', b'call("custom_ready")', "wilds_primary_reads"),
        ("ShapeKeySystem_Core/API.lua", b"local function lap(name)", b"local function lap(name, extra)", "tick_laps"),
    ):
        modified = legacy.once(official[key], before, after)
        case("custom " + key, official | {key: modified}, [feature])
    results["1.26.0"]["frame_replay"] = proof


def vector_inputs(legacy, code: bytes) -> bytes:
    """Preserve the three channel reads and the independent native reference check."""
    route = "local function pack_pose(count, pos, rot, scale)"
    patch = route + """
    -- Current setters can build the exact same rows without transient strings.
    if native.from_vectors then return native.from_vectors(count, pos, rot, scale) end"""
    source = legacy.edit_helper(code.decode("ascii"), "SksAnimatedPoseBatch", route, patch)
    result = source.encode("ascii")
    legacy.build_sks.check_syntax(result)
    return result


def compact_neutral(legacy, code):
    """Keep packed source neutral samples until the first write or an actual Lua reader."""
    h = "local function animation(plan)"
    helper = (HERE / "CompactReader.lua").read_text(encoding="ascii")
    script = code.decode("ascii")
    for before, after in (
        ("    if #joints == 0 or not scale then return end",
         """    local packed=not scale and state and state.__wmp_capture
    if packed and (packed.count~=#joints) then return end
    if #joints == 0 or not (scale or packed) then return end"""),
        ("    local neutral = pack_pose(#joints, pos, rot, scale)",
         "    local neutral = packed and packed.neutral or pack_pose(#joints, pos, rot, scale)"),
        (h, helper + "\n" + h),
    ):
        script = legacy.edit_helper(script, "SksAnimatedPoseBatch", before, after)
    return add_feature(legacy, script.encode("ascii"), "CapturePatch.lua")


def first_pose_reference(legacy, code):
    name = "SksAnimatedPoseBatch"
    anchor = "local function animation(plan)"
    prefix = r"""local function initial_pose(entry)
    local row = entry.animated
    return row[1], row[2], row[3]
end

-- The normal snapshot is already complete. Verify it against an independent SDK
-- read before submitting the first hold. Keep the normal restore for that frame.
function M.submit_initial(entry, write_targets)
    if entry[field] ~= nil then return end
    entry.__wmp_reference = nil
    local target = entry.tanimated
    local function initial_target()
        return target[1], target[2], target[3]
    end
    local keys = {}
    local ok, batch, a, b = pcall(initialize, entry, initial_pose, initial_target, keys)
    if not ok or not batch then return end
    -- No comparison flag here. The first pass must write every channel, in
    -- order. An exception after a write propagates and never causes a replay.
    local sent = native.apply(batch.source.pointers, batch.source.neutral)
    if sent == nil then return end
    if not sent then error("Initial source pose writer failed") end
    if batch.target then
        sent = native.apply(batch.target.pointers, batch.target.neutral)
        if sent == nil then write_targets(entry.tpose); return true end
        if not sent then error("Initial target pose writer failed") end
    end
    keys.batch, keys.source, keys.target = batch, a, b
    entry.__wmp_reference = keys
    return true
end

-- Only the first hold checks this short-lived witness. Resolve the current
-- joints before consuming any saved binding, also when a table changed in place.
local function same_entry(entry, keys)
    if not usable(entry, keys.batch) then return false end
    for joints, addresses in pairs(keys) do
        if type(joints) == "table" then
            if #joints ~= #addresses then return false end
            for i, item in ipairs(joints) do
                if pointer(item.joint:get_address()) ~= addresses[i] then return false end
            end
        end
    end
    return true
end

"""
    prior = r"""        local ok, initialized
        ok, initialized, source_ref, target_ref = pcall(initialize, entry, snapshot, snapshot_targets)
        saved = ok and initialized or false
"""
    updated = r"""        local first = entry.__wmp_reference
        if first then entry.__wmp_reference = nil end
        local ok, matched
        if first then ok, matched = pcall(same_entry, entry, first) end
        if ok and matched then
            saved, source_ref, target_ref = first.batch, first.source, first.target
        else
            local initialized
            ok, initialized, source_ref, target_ref = pcall(initialize, entry, snapshot, snapshot_targets)
            saved = ok and initialized or false
        end
"""
    body = code.decode("ascii")
    for left, right in (
        ("local function initialize(entry, snapshot, snapshot_targets)",
         "local function initialize(entry, snapshot, snapshot_targets, keys)"),
        ("local function plan(joints, pos, rot, scale, sample, state)",
         "local function plan(joints, pos, rot, scale, sample, state, keys)"),
        ("    if native.pack_joints then", "    if keys then keys[joints] = pointers end\n    if native.pack_joints then"),
        ("entry.scale, snapshot, entry)", "entry.scale, snapshot, entry, keys)"),
        ("pose.scale, snapshot_targets, pose)", "pose.scale, snapshot_targets, pose, keys)"),
        (anchor, prefix + anchor)
    ):
        body = legacy.edit_helper(body, name, left, right)
    body = legacy.edit_helper(body, name, prior, updated)
    return add_feature(legacy, body.encode("ascii"), "FirstPose.lua")


def build_pose_setter(legacy, destination: Path, *, fixed_channels=False, ordered=False, vectors=False, channels=False, live_pose=False, direct_children=False) -> bytes:
    """Build the production setter against the same REFramework SDK as the companion."""
    destination.mkdir(parents=True, exist_ok=True)
    compiler, sdk, library, env = legacy.build_sks.toolchain()
    source = HERE / "pose" / "AnimatedPosePlugin.cpp"
    dll = destination / "WMPSksSetter.dll"
    args = [
        str(compiler), "/nologo", "/std:c++20", "/EHsc", "/W4", "/WX", "/O2", "/MT",
        "/utf-8", "/fp:precise", "/DNOMINMAX", "/DWIN32_LEAN_AND_MEAN", "/external:W0",
        "/DWMP_SKS_POSE_BATCH", "/DWMP_SKS_RAW_POSITIONS", "/DWMP_SKS_EYE_ROTATION",
        "/DNDEBUG", "/LD",
    ]
    for root in ("include", "shared", "dependencies/glm", "dependencies/lua/src"):
        args.append(f"/external:I{sdk / root}")
    if channels:
        args.append("/DWMP_SKS_JOINT_CHANNELS")
    if direct_children:
        args.append("/DWMP_SKS_DIRECT_CHILDREN")
    if live_pose:
        args.append("/DWMP_SKS_SUBMIT")
        args.append("/DWMP_SKS_SCALE_CHANNEL")
    if fixed_channels:
        args.append("/DWMP_SKS_FIXED_CHANNELS")
    if ordered:
        args.append("/DWMP_SKS_ORDERED")
    if vectors:
        if not fixed_channels:
            raise ValueError("pose vectors require fixed channel validation")
        args.append("/DWMP_SKS_VECTOR_PACK")
    args += [str(source), str(library), f"/Fo:{destination / 'Setter.obj'}", f"/Fe:{dll}",
             "/link", "/INCREMENTAL:NO", "/Brepro"]
    subprocess.run(args, cwd=destination, env=env, check=True)
    return dll.read_bytes()


def test_loading_roster(root):
    proof = subprocess.run(["lua", "-E", str(HERE / "TestLoadingRoster.lua"),
                            str(root / "ShapeKeySystem_Core.API.lua")], capture_output=True)
    if proof.returncode:
        raise ValueError("TestLoadingRoster: " + proof.stderr.decode("utf-8", errors="replace"))
    return proof.stdout.decode("utf-8", errors="replace").strip()


def write_channel_sources(legacy, code, upstream, destination, *, with_adapter=True):
    from sks_motion_face_readers import source_replay

    tail = """
local modules = {"ShapeKeySystem_Core.API", "ShapeKeySystem_Core.ActorInstances", "ShapeKeySystem_Core.Scene", "ShapeKeySystem_Core.FaceHold"}
if state.features.ready_mesh_status and state.features.ready_mesh_status.state=="matched" then
    modules[#modules+1]="ShapeKeySystem_Core.Guard"
end
if state.features.sculpt_scan_indices and state.features.sculpt_scan_indices.state=="matched" then
    modules[#modules+1]="ShapeKeySystem_Core.Sculpt"
end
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
    if with_adapter:
        tail = tail.replace('"ShapeKeySystem_Core.FaceHold"}', '"ShapeKeySystem_Core.FaceHold", "ShapeKeySystem_Core.BoneReads"}')
        tail = tail.replace('"ShapeKeySystem_Core.API",',
                            '"ShapeKeySystem_Core.API", "ShapeKeySystem_Games.Wilds.Adapter",', 1)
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


def check_channels(legacy, code, upstream, results, before_retirement=None, before_motion=None, *, source_label="1.28.0", control127=None):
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
        write_channel_sources(legacy, code, upstream, root)
        proofs = {"TestLoadingRoster": test_loading_roster(root)}
        if control127 is not None:
            from SourceSnapshot127 import verify
            proofs.update(verify(legacy, write_channel_sources, control127, code, upstream, root, after))
        # Refresh the actor's own signature only. Even a changed SKS adapter
        # must leave independent features such as face retirement available.
        key = "ShapeKeySystem_Games/Wilds/Adapter.lua"
        if after["native_child_cast_signature"]["state"] != "matched":
            raise ValueError("original child-key contract not recognized in the reference adapter")
        changed = sources[key].replace(b"native.child_key(", b"native.some_other_key(", 1)
        assert changed != sources[key]
        probe = legacy.decisions(code, dict(sources, **{key: changed}), "changed child key")
        assert probe["native_child_cast_signature"]["state"] != "matched"
        assert probe["expired_source_joints"]["state"] == "matched"
        lit = legacy.build_sks.lua
        if source_label in ACTOR_SAMPLES.values() and b"ready_mesh_status" in code:
            mesh_key = "ready_mesh_status"
            if after.get(mesh_key, {}).get("state") != "matched":
                raise ValueError("Guard status reader unavailable")
            src = "ShapeKeySystem_Core/Guard.lua"
            inputs = [sources[src], (root / "ShapeKeySystem_Core.Guard.lua").read_bytes()]
            ctrl = dict(sources)
            ctrl[src] = ctrl[src].replace(b"get_MeshReady", b"DifferentField")
            other = legacy.decisions(code, ctrl, "unknown mesh readiness")
            assert other[mesh_key]["state"] != "matched" and other["native_expression_policy"]["state"] == "matched"
            script = "assert(load("+lit((HERE/"TestStatus.lua").read_bytes())+"))("+",".join(map(lit,inputs))+")"
            proc = subprocess.run(["lua","-E","-"],input=script.encode("ascii"),capture_output=True)
            if proc.returncode or b"PASS mesh validation" not in proc.stdout:
                raise ValueError("status reads: "+proc.stderr.decode("utf-8",errors="replace"))
            proofs["TestStatus"] = proc.stdout.decode("ascii").strip()
        if after.get("idle_instance_status",{}).get("state")=="matched":
            na = "ShapeKeySystem_Core/ActorInstances.lua"
            base = sources[na]
            mutated = base.replace(b"label = rig.label, profile", b"extra = true, label = rig.label, profile", 1)
            assert base != mutated
            observed = legacy.decisions(code, dict(sources, **{na: mutated}), "new instance field")
            assert observed["idle_instance_status"]["state"] != "matched"
            view = (root / "ShapeKeySystem_Core.ActorInstances.lua").read_bytes()
            util = sources["ShapeKeySystem_Core/Util.lua"]
            a = util.index(b"function U.copy(")
            b = util.index(b"\nend",a)+4
            snippet = f"""assert(load({lit((HERE/"TestIdleRows.lua").read_bytes())},"=check","t"))({lit(view)},{lit(util[a:b])})"""
            run = subprocess.run(["lua","-E","-"], input=snippet.encode("ascii"), capture_output=True)
            if run.returncode or b"PASS idle" not in run.stdout:
                raise ValueError("TestIdleRows: "+run.stderr.decode("utf-8",errors="replace"))
            proofs["TestIdleRows"]=run.stdout.decode("utf8").strip()
        elif source_label in ACTOR_SAMPLES.values():
            raise ValueError("idle view: "+str(after.get("idle_instance_status")))
        active = f"""
assert(load({lit((HERE / 'TestLiveNativeKeys.lua').read_bytes())}, "=active", "t"))({{
    old={lit(sources[key])},
    current={lit((root / 'ShapeKeySystem_Games.Wilds.Adapter.lua').read_bytes())}
}})"""
        trial = subprocess.run(["lua", "-E", "-"], input=active.encode("ascii"), capture_output=True)
        if trial.returncode:
            raise ValueError("TestLiveNativeKeys: " + trial.stderr.decode("utf-8", errors="replace"))
        proofs["TestLiveNativeKeys"] = trial.stdout.decode("utf-8", errors="replace").strip()
        if after["held_signal_rows"]["state"] != "matched":
            raise ValueError("missing private signal path")
        reads = "ShapeKeySystem_Core/BoneReads.lua"
        altered = sources[reads].replace(b"return p, q, s or", b"return modified, q, s or", 1)
        assert altered != sources[reads]
        probe = legacy.decisions(code, dict(sources, **{reads: altered}), "altered held pose consumer")
        assert probe["held_signal_rows"]["state"] != "matched"
        for name in ("retire_pose_snapshot", "first_pose_reference", "compact_neutral_capture"):
            assert probe[name]["state"] != "matched"
        if before_motion is not None:
            for name in ("retire_pose_snapshot", "first_pose_reference", "compact_neutral_capture",
                         "actor_signature_buffer", "native_facehold_lists", "hold_object_address"):
                assert after[name]["state"] == "matched", name
            replay_split_motion(legacy, sources, upstream, code, before_motion, root, proofs)
        assert probe["expired_source_joints"]["state"] == "matched"
        output = (root / "ShapeKeySystem_Core.BoneReads.lua").read_bytes()
        assert b"__wmp_pose_at" in output and b"__wmp_local_channel = require(" in output
        custom = sources[reads].replace(b"b.rest = compose(b.chain, function(n)", b"b.rest = compose(b.chain, function(n,...)", 1)
        assert custom != sources[reads]
        keep = legacy.decisions(code, dict(sources, **{reads: custom}), "alternate bind callback")
        assert keep["held_signal_rows"]["state"] == "matched"
        signals = f"""
assert(load({lit((HERE/'TestNativeFaceHold.lua').read_bytes())}, "=held-signals", "t"))({{
    original={lit(sources['ShapeKeySystem_Core/FaceHold.lua'])},
    authored={lit(sources[reads])},
    readers={lit((root/'ShapeKeySystem_Core.BoneReads.lua').read_bytes())},
    transformed={lit((root/'ShapeKeySystem_Core.FaceHold.lua').read_bytes())},
    helper={lit((root/'WMPDependencyCompatibility.SksAnimatedPoseBatch.lua').read_bytes())}
}})"""
        result = subprocess.run(["lua", "-E", "-"], input=signals.encode("ascii"), capture_output=True)
        if result.returncode:
            raise ValueError("HeldSignals: " + result.stderr.decode("utf-8", errors="replace"))
        proofs["TestHeldSignals"] = result.stdout.decode("utf-8", errors="replace").strip()
        if before_retirement is not None:
            if after.get("expired_source_joints", {}).get("state") != "matched":
                raise ValueError("missing FaceHold retirement support")
            before = root / "prior"
            before.mkdir()
            write_channel_sources(legacy, before_retirement, upstream, before, with_adapter=False)
            lit = legacy.build_sks.lua
            name = "ShapeKeySystem_Core.FaceHold.lua"
            check = f"""
assert(load({lit((HERE / 'TestExpiredSource.lua').read_bytes())}, "=hold-renew", "t"))({{
    previous={lit((before / name).read_bytes())}, transformed={lit((root / name).read_bytes())},
    helper={lit((root / 'WMPDependencyCompatibility.SksAnimatedPoseBatch.lua').read_bytes())},
    interphase=true
}})"""
            test_run = subprocess.run(["lua", "-E", "-"], input=check.encode("ascii"), capture_output=True)
            if test_run.returncode:
                raise ValueError("TestExpiredSource: " + test_run.stderr.decode("utf-8", errors="replace"))
            proofs["TestExpiredSource"] = test_run.stdout.decode("utf-8", errors="replace").strip()
        for test, author in (("TestNativeRebuild", "API"), ("TestNativeFaceHold", "FaceHold"),
                             ("TestActorPolicy", None),
                             ("TestChannels", "Expression")):
            label = source_label
            if author:
                label = root / f"{author}.original.lua"
                label.write_bytes(sources[f"ShapeKeySystem_Core/{author}.lua"])
            proof = subprocess.run(["lua", "-E", str(HERE / (test + ".lua")), str(root), str(label)],
                                   capture_output=True)
            if proof.returncode:
                raise ValueError(f"{test}: " + proof.stderr.decode("utf-8", errors="replace"))
            proofs[test] = proof.stdout.decode("utf-8", errors="replace").strip()
    results[source_label] = {"candidate": after, "candidate_matched": sum(
        item["state"] == "matched" for item in after.values()), "proofs": proofs}



def split_signals(legacy, source, here):
    """Share existing validation and snapshot logic without altering old replay inputs."""
    head = 'local function watched_bone_reads(get, plan)'
    left = source.index('    local function check_helper(name, pattern)', source.index(head))
    right = source.index('    local pos = find(d, "@holder.pose', left)
    checks = source[left:right].rstrip()
    common = legacy.once(checks, 'name == "qrot" and 3 or 2', 'name == "qrot" and rotations or twists')
    source = legacy.once(source, checks, '    check_signal_math(d, v, 3, 2)')
    source = legacy.once(source, head, 'local function check_signal_math(d, v, rotations, twists)\n' + common + '\nend\n' + head)
    start = 'local function deferred_watched_pose(get, plan)'
    end = '    local require_batch = \'local __wmp_scalar_pose'
    source = legacy.once(source, start, 'local function defer_three_channels(get, plan)')
    source = legacy.once(source, end, 'end\n\n' + start + '\n    defer_three_channels(get, plan)\n' + end)
    marker = '    patch = deferred_watched_pose,\n}'
    source = legacy.once(source, marker, marker + '\n' + (here/'HeldSignals.lua').read_text('ascii').rstrip())
    slot = 'function M.materialize(row)'
    source = legacy.edit_helper(source, 'SksAnimatedPoseBatch', slot, (here/'SignalPose.lua').read_text('ascii').rstrip()+'\n\n'+slot)
    return source


def adjust_motion(legacy, text):
    # Match both forms emitted by SKS and the compatibility roster patch.
    block_start = text.index('    local function hold_inputs(get, plan)')
    start = text.index('        local protected = find(a, [=[', block_start)
    end = text.index('        assert(not a.occurrences.__wmp_inputs', start)
    text = text[:start] + """        local guards = [=[
pcall(function()
    if @cfg.enabled and @cfg.hold_face_bones then @holder.prepare(%s) else @holder.release() end
end)
]=]
        local args = "@ctx.frame, @ctx.rigs"
        local protected = find(a, guards:format(args), u, prepare, true)
        if not protected then
            args = ""
            protected = find(a, guards:format(args), u, prepare)
        end
""" + text[end:]
    text = legacy.once(text, """local function __wmp_prepare_motion()
    if @cfg.enabled and @cfg.hold_face_bones then @holder.prepare(@ctx.frame, @ctx.rigs) else @holder.release() end
end
]=], u)""", """local function __wmp_prepare_motion()
    if @cfg.enabled and @cfg.hold_face_bones then @holder.prepare(%s) else @holder.release() end
end
]=]):format(args), u)""")
    text = legacy.once(text, 'add(plan, names.api, a, "before", prepare.header, [=[', 'add(plan, names.api, a, "before", prepare.header, ([=[')
    # Producer is matched by the required three-channel scalar dispatch in the mechanism itself.
    return legacy.once(text, 'requires={"deferred_watched_pose","expired_source_joints"}', 'requires={"native_facehold_animated_pose_batch","expired_source_joints"}')


def native_rebuild_indices(legacy, source):
    """Keep historical payloads intact. Extend only the final merged reader."""
    once = legacy.once
    original = (HERE / "DynamicIndex37.lua").read_text("ascii").rstrip()
    guard = (HERE / "NativeMeshRemoval.lua").read_text("ascii")
    anchor = "        local function check("
    reader = once(original, anchor, guard + anchor)
    reader = once(reader, 'id="sculpt_scan_indices",requires={"sculpt_single_owner"},',
                  'id="sculpt_scan_indices",')
    source = once(source, original, reader)
    rows = (HERE / "CopyRows39.lua").read_text("ascii").rstrip()
    # Only the legacy owner callback has a third Sculpt.K.targets access.
    first = rows.index("            find(api,[=[")
    end = rows.index('            find(api,"if cfg.enabled', first)
    limit = rows.index("        assert(not api.occurrences.items", end)
    check = rows[first:end].strip().removesuffix(",")
    native = rows[:first] + rows[end:limit] + (
        "        if d.occurrences.__wmp_save_warm then\n"
        "            allowed[#allowed+1]=" + check + "\n        end\n") + rows[limit:]
    return once(source, rows, native)


def actorproof(legacy,sources,before,root,here):
    key="ShapeKeySystem_Core.ActorInstances.lua"
    original=(before/key).read_text("utf-8")
    candidate=(root/key).read_text("utf-8")
    start=candidate.index("local __wmp_actor_signature")
    end=candidate.index("\nend",candidate.index("__wmp_actor_signature = current_signature"))+4
    check=candidate[:start]+candidate[end:].replace("__wmp_actor_signature(","U.signature(")
    if original.split()!=check.split():
        raise ValueError("unrelated actor code changed")
    author=sources["ShapeKeySystem_Core/Util.lua"].decode("utf-8-sig").encode()
    lit=legacy.build_sks.lua
    blob=f"""assert(load({lit((here/'ReplayActorSignature.lua').read_bytes())},'=signature','t'))(
        {lit(author)}, {lit(candidate[start:end].encode())})"""
    replay=subprocess.run(["lua","-E","-"],input=blob.encode("ascii"),capture_output=True)
    if replay.returncode or replay.stdout.split()!=[b"9216"]:
        raise ValueError((replay.stdout,replay.stderr))
    return 9216



def replay_split_motion(legacy, sources, upstream, code, control, root, proofs):
    """Re-run the actor, transient list, capture, resume and rollback proofs for split readers."""
    old = root / "prior_motion"
    old.mkdir()
    write_channel_sources(legacy, control, upstream, old)
    proofs["SplitActorSignatures"] = actorproof(legacy, sources, old, root, HERE)
    hold = "ShapeKeySystem_Core.FaceHold.lua"
    batch = "WMPDependencyCompatibility.SksAnimatedPoseBatch.lua"
    for script, args in [
            ("TestPoseRows", [old/batch,root/batch]),
        ("TestSignalLocal", [root/batch]),
            ("TestSignalMath", [old/"ShapeKeySystem_Core.BoneReads.lua", root/"ShapeKeySystem_Core.BoneReads.lua"]),
            ("TestHoldInputs", [old, root, HERE, "split"]),
            ("ReplayCompactReader", [old/hold, root/hold, root/batch, old/batch, "untrimmed"])]:
        trial = subprocess.run(["lua", "-E", HERE/(script+".lua"), *args], capture_output=True)
        if trial.returncode:
            raise ValueError(script+": "+(trial.stdout+trial.stderr).decode("utf8", "replace"))
        proofs["Split"+script] = trial.stdout.decode("utf8", "replace").strip()

    # An unfamiliar argument list may retain the input. Leave this pair of edits out.
    name = "ShapeKeySystem_Core/API.lua"
    changed = sources[name].replace(b"FaceHold.prepare()", b"FaceHold.prepare(some_inputs)", 1)
    assert changed != sources[name]
    changed = legacy.decisions(code, dict(sources, **{name: changed}), "custom prepare arguments")
    for feature in ("native_facehold_lists", "hold_object_address"):
        assert changed[feature]["state"] != "matched"
    for feature in ("expired_source_joints", "held_signal_rows"):
        assert changed[feature]["state"] == "matched"



def buffered_rows(legacy, source):
    """Only the private numeric producer and its three consumers change."""
    def edit(text, old, new):
        return legacy.edit_helper(text, "SksAnimatedPoseBatch", old, new)
    reader=(HERE/"PoseRows.lua").read_text("ascii").rstrip()
    code=edit(source, "local verified_at, can_defer",
              "local verified_at, can_defer\n"+reader)
    code=edit(code, "local row = read and read(addr, name)",
              "local row = read and read_channels(read(addr, name))")
    code=edit(code, "local row = read and read(binding.face, spec.bone or name)",
              "local row = read and read_channels(read(binding.face, spec.bone or name))")
    code=edit(code, "function M.materialize(row)\n    if row[1] == pending then",
              "function M.materialize(row)\n    if read_channels(row)[1] == pending then")
    code=edit(code, "if saved.revision ~= revision then\n        saved.revision = revision",
              "if saved.revision ~= revision then\n        finish_rows(p)\n        saved.revision = revision")
    block=(HERE/"SksWatchScalar.lua").read_text("ascii").rstrip()
    branch='        if read then\n'
    header=block.split(branch)[0]
    loop='    for i, index in ipairs(saved.watched) do\n'
    changed=legacy.once(header,loop,'    local buffer = read and type(animated) == "userdata"\n'+loop)
    return edit(code,header+branch,changed+"""        if buffer then
            if not prior then prior = {}; p[key] = prior end
            prior[1], prior[2], prior[3], prior[4] = packed_pose, animated, index, read
        elseif read then
""")


def merge_channels(legacy, code, upstream, channels, results, required):
    """Fold source controls into the common payload, keeping author-owned operations native."""
    from SksActorChannels import actors_and_channels
    previous = (HERE / "PolicyBeforeChannels.lua").read_text(encoding="ascii").rstrip()
    current = (HERE / "SksNativePolicyPatch.lua").read_text(encoding="ascii").rstrip()
    source = legacy.once(code.decode("ascii"), previous, current)
    source = actors_and_channels(legacy, source)
    before_retirement = source.encode("ascii")
    # Keep the test43 reconstruction and fingerprints unchanged. Newer SKS
    # owns roster retirement, but an unchanged face can lose all its joints.
    source = legacy.once(source, (HERE / "PolicyBeforeRetirement.lua").read_text(encoding="ascii").rstrip(),
                         (HERE / "SksExpiredSourcePatch.lua").read_text(encoding="ascii").rstrip())
    # The older three-argument list adapter also verifies this cleanup
    # block. Match the protected shape after the retirement patch.
    stale = "        @restore(@e)\n        @reset(@e)\n        @rates(@e, false)"
    guarded = "        if not __wmp_expired(@e) then\n" + stale + "\n        end"
    source = legacy.once(source, stale, guarded)
    # Compact source capture checks each access to the initial sample.
    # The retirement path is an extra writer, never a consumer of its values.
    scope = "        local consumers={initial,restore,done,active,release,verify}"
    source = legacy.once(source, scope, scope + "\n" +
                         '''        local expiry=d:func("local function __wmp_expired(")
        consumers[#consumers+1]=find(d,"@entry.resume=nil",{},expiry)''')
    source = split_signals(legacy, source, HERE)
    before_channels = legacy.once(source, (HERE/"HeldSignals.lua").read_text("ascii").rstrip(),
                                  (HERE/"BaseHeldSignals.lua").read_text("ascii").rstrip())
    before_motion = add_feature(legacy, before_channels.encode("ascii"), "LiveNativeKeys.lua")
    source = adjust_motion(legacy, source)
    source = buffered_rows(legacy, source)
    source = native_rebuild_indices(legacy, source)
    combined = add_feature(legacy, source.encode("ascii"), "LiveNativeKeys.lua")
    for label, summary in replay(legacy, legacy.payload(), combined, upstream, required).items():
        old = results[label]["candidate"]
        missing = [key for key, row in old.items() if row["state"]=="matched"
                   and summary["candidate"].get(key, {}).get("state")!="matched"]
        if missing:
            raise ValueError(f"channel merge lost {missing} on {label}")
        results[label].update(summary)
    check_channels(legacy, combined, channels, results, before_retirement, before_motion)
    return combined


def package(legacy, code, members, results, out, readme, version=VERSION):
    # Preserve the test23 compatibility chain without changing the old setter artifact.
    compatibility = TEST23_VERSION if version in (TEST24_VERSION, TEST25_VERSION, TEST26_VERSION, TEST27_VERSION, TEST30_VERSION, TEST31_VERSION, TEST33_VERSION, TEST34_VERSION, TEST35_VERSION, TEST37_VERSION, TEST38_VERSION, TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION, CURRENT_VERSION) else version
    if compatibility in (TEST13_VERSION, TEST14_VERSION, TEST15_VERSION, TEST16_VERSION, TEST17_VERSION, TEST18_VERSION, TEST19_VERSION, TEST20_VERSION, TEST21_VERSION, TEST22_VERSION, TEST23_VERSION):
        dll = build_frame_companion(legacy, code, out / "native").read_bytes()
    else:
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
    if compatibility in (TEST12_VERSION, TEST13_VERSION, TEST14_VERSION, TEST15_VERSION, TEST16_VERSION, TEST17_VERSION, TEST18_VERSION, TEST19_VERSION, TEST20_VERSION, TEST21_VERSION, TEST22_VERSION, TEST23_VERSION):
        # The Lua-only successor keeps the same native setter and all of its entry points.
        native = TEST37_VERSION if version in (TEST38_VERSION, TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION, CURRENT_VERSION) else version
        members[SETTER] = build_pose_setter(legacy, out / "native", live_pose=native in (TEST34_VERSION, TEST35_VERSION, TEST37_VERSION), direct_children=native in (TEST35_VERSION, TEST37_VERSION), channels=native in (TEST33_VERSION, TEST34_VERSION, TEST35_VERSION, TEST37_VERSION), vectors=native in (TEST26_VERSION, TEST27_VERSION, TEST30_VERSION, TEST31_VERSION, TEST33_VERSION, TEST34_VERSION, TEST35_VERSION, TEST37_VERSION), ordered=native in (TEST24_VERSION, TEST25_VERSION, TEST26_VERSION, TEST27_VERSION, TEST30_VERSION, TEST31_VERSION, TEST33_VERSION, TEST34_VERSION, TEST35_VERSION, TEST37_VERSION), fixed_channels=compatibility in (TEST14_VERSION, TEST15_VERSION, TEST16_VERSION, TEST17_VERSION, TEST18_VERSION, TEST19_VERSION, TEST20_VERSION, TEST21_VERSION, TEST22_VERSION, TEST23_VERSION))
    members["modinfo.ini"] = members["modinfo.ini"].replace(b"1.1.0", version.encode("ascii"))
    if readme:
        members["README.md"] = readme.read_bytes()
    else:
        text = members["README.md"].decode("utf-8")
        text = legacy.once(text, "版本：1.1.0", "版本：" + version)
        text = legacy.once(text, "支持 SKS 1.23 和 1.24", "适配 SKS 1.23、1.24 和 1.26")
        text = legacy.once(text, "WMP 1.1.0 的两个版本均已内置同一补丁。", "")
        text = legacy.once(text, "### 1.1.0", f"""### {version}

- 支持 SKS 1.26 的角色表情、场景清理和同场退场流程。
- 复用形态键原生批写入的临时数组，减少检查角色部件时的字符串分配。保留原有检查频率和写入顺序。

### 1.1.0""")
        if version != TEST4_VERSION:
            text = legacy.once(text, f"### {version}", f"""### {version}

- 在 SKS 1.26 的原生批处理可用时，直接用当前帧的数值计算骨骼表情。其他脚本仍可读取完整姿态对象。

### {TEST4_VERSION}""")
        if compatibility in (TEST23_VERSION, TEST22_VERSION, TEST21_VERSION, TEST20_VERSION, TEST19_VERSION, TEST18_VERSION, TEST17_VERSION, TEST16_VERSION, TEST15_VERSION, TEST14_VERSION, TEST13_VERSION, TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION, TEST8_VERSION, TEST7_VERSION, TEST6_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 在同一次表情检查里复用已读的子节点，保留原有网格检查时机。

### {TEST5_VERSION}""")
        if compatibility in (TEST23_VERSION, TEST22_VERSION, TEST21_VERSION, TEST20_VERSION, TEST19_VERSION, TEST18_VERSION, TEST17_VERSION, TEST16_VERSION, TEST15_VERSION, TEST14_VERSION, TEST13_VERSION, TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION, TEST8_VERSION, TEST7_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 角色离场后，停止向已整体失效的旧脸部关节重复写入。保留现役目标和动画层的恢复逻辑。

### {TEST6_VERSION}""")
        if compatibility in (TEST23_VERSION, TEST22_VERSION, TEST21_VERSION, TEST20_VERSION, TEST19_VERSION, TEST18_VERSION, TEST17_VERSION, TEST16_VERSION, TEST15_VERSION, TEST14_VERSION, TEST13_VERSION, TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION, TEST8_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 大厅中其他猎人切换区域时，确认身份后单独撤销该猎人的旧表情登记，避免无关角色同时重新登记。

### {TEST7_VERSION}""")
        if compatibility in (TEST23_VERSION, TEST22_VERSION, TEST21_VERSION, TEST20_VERSION, TEST19_VERSION, TEST18_VERSION, TEST17_VERSION, TEST16_VERSION, TEST15_VERSION, TEST14_VERSION, TEST13_VERSION, TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 其他猎人离场时，若同一角色的脸部关节已全部失效且原装备网格也已失效，跳过该次表情读取，沿用原有清理和重新登记流程。

### {TEST8_VERSION}""")
        if compatibility in (TEST23_VERSION, TEST22_VERSION, TEST21_VERSION, TEST20_VERSION, TEST19_VERSION, TEST18_VERSION, TEST17_VERSION, TEST16_VERSION, TEST15_VERSION, TEST14_VERSION, TEST13_VERSION, TEST12_VERSION, VERSION, TEST10_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 在单次扫描内复用同一部件的游戏对象，减少接口查询。仍会检查新加入、退场和更换装备的角色。

### {TEST9_VERSION}""")
        if compatibility in (TEST23_VERSION, TEST22_VERSION, TEST21_VERSION, TEST20_VERSION, TEST19_VERSION, TEST18_VERSION, TEST17_VERSION, TEST16_VERSION, TEST15_VERSION, TEST14_VERSION, TEST13_VERSION, TEST12_VERSION, VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 联机猎人的捏脸网格失效时，确认归属后只清理该猎人的登记，保留原有快速重查和预热。

### {TEST10_VERSION}""")
        if compatibility in (TEST23_VERSION, TEST22_VERSION, TEST21_VERSION, TEST20_VERSION, TEST19_VERSION, TEST18_VERSION, TEST17_VERSION, TEST16_VERSION, TEST15_VERSION, TEST14_VERSION, TEST13_VERSION, TEST12_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

合并联机猎人同一网格同一批次的表情通道检查。实际写入仍核对当前角色和权限。NPC、自定义写入和独立调用沿用原流程。扫描角色时复用本次读取的父节点。

- 表情姿态按实际关节数分配。每组只在登记时整理一次关节表，每帧仍读取当前动作。源脸与目标部件各自管理，换脸或离场时释放。

### {VERSION}""")
        if compatibility in (TEST13_VERSION, TEST14_VERSION, TEST15_VERSION, TEST16_VERSION, TEST17_VERSION, TEST18_VERSION, TEST19_VERSION, TEST20_VERSION, TEST21_VERSION, TEST22_VERSION, TEST23_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 复用表情配置模块，减少每帧计时、状态检查和按需录制的临时分配。保留原有统计和表情更新频率。

### {TEST12_VERSION}""")
        if compatibility in (TEST14_VERSION, TEST15_VERSION, TEST16_VERSION, TEST17_VERSION, TEST18_VERSION, TEST19_VERSION, TEST20_VERSION, TEST21_VERSION, TEST22_VERSION, TEST23_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 减少表情骨骼的位置、旋转与缩放逐项检查的开销，保留原有读写顺序和异常处理。

### {TEST13_VERSION}""")
        if compatibility in (TEST15_VERSION, TEST16_VERSION, TEST17_VERSION, TEST18_VERSION, TEST19_VERSION, TEST20_VERSION, TEST21_VERSION, TEST22_VERSION, TEST23_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 扫描表情时复用同一次扫描刚读到的网格与通道数。部件尚未就绪时沿用原流程，下一次扫描仍重新读取。

### {TEST14_VERSION}""")
        if compatibility in (TEST16_VERSION, TEST17_VERSION, TEST18_VERSION, TEST19_VERSION, TEST20_VERSION, TEST21_VERSION, TEST22_VERSION, TEST23_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 后台扫描时，捏脸界面中内容未变的普通条目可省去重复建表。打开界面、编辑或预览时仍重新生成条目。
- 在 SKS 1.26 的同一次多部件扫描中，复用相同的形态键单通道索引和相同顺序的动态索引表，省去重复分配。

### {TEST15_VERSION}""")
        if compatibility in (TEST17_VERSION, TEST18_VERSION, TEST19_VERSION, TEST20_VERSION, TEST21_VERSION, TEST22_VERSION, TEST23_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 表情标定时减少重复的数值计算。保留每个角色的实时采样，以及换装和离场检查。

### {TEST16_VERSION}""")
        if compatibility in (TEST18_VERSION, TEST19_VERSION, TEST20_VERSION, TEST21_VERSION, TEST22_VERSION, TEST23_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 在同一次捏脸重建中复用相邻部件完全相同的只读通道索引。进入可写状态前拆开，保留各部件的权重与写入历史。
- 场景扫描时复用通道名称处理函数，继续按原时机读取全部部件。

### {TEST17_VERSION}""")
        if compatibility in (TEST19_VERSION, TEST20_VERSION, TEST21_VERSION, TEST22_VERSION, TEST23_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 多人场景扫描时在同一次刷新内复用计算表情参数的临时表，每个角色仍单独计算。
- 重建捏脸时，核对名称、索引和部件后再复用匹配的只读数据。各部件的权重、预设和写入历史保持独立。

### {TEST18_VERSION}""")
        if compatibility in (TEST20_VERSION, TEST21_VERSION, TEST22_VERSION, TEST23_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 检查装备变化时复用引擎的查询方法，仍按原顺序读取当前角色和部件。
- 在本次扫描内直接计算通道顺序和名称摘要，减少临时字符串。保留原有排序和通道匹配规则。

### {TEST19_VERSION}""")
        if compatibility in (TEST21_VERSION, TEST22_VERSION, TEST23_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 扫描到可沿用旧权重记录的目标时，省去先分配再替换临时数组的步骤。新目标仍按原规则初始化。
- 重建捏脸时，同一次调用中共用同一索引表的目标可以共用只读标记。各部件的实际权重和写入记录仍相互独立。

### {TEST20_VERSION}""")
        if compatibility in (TEST22_VERSION, TEST23_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 优化额外角色调试信息的通道增益复制。每次更新保留独立副本，仍按原来的频率驱动表情。

### {TEST21_VERSION}""")
        if compatibility == TEST23_VERSION:
            text = legacy.once(text, f"### {version}", f"""### {version}

- 减少检查 NPC 形态键部件时反复创建的调用对象。仍按原顺序检查全部子节点、网格和通道。

### {TEST22_VERSION}""")
        if version in (TEST24_VERSION, TEST25_VERSION, TEST26_VERSION, TEST27_VERSION, TEST30_VERSION, TEST31_VERSION, TEST33_VERSION, TEST34_VERSION, TEST35_VERSION, TEST37_VERSION, TEST38_VERSION, TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 合并读取已登记角色的部件顺序。外观变化、接口缺失和缓存更新时仍走原有完整检查。

### {TEST23_VERSION}""")
        if version in (TEST25_VERSION, TEST26_VERSION, TEST27_VERSION, TEST30_VERSION, TEST31_VERSION, TEST33_VERSION, TEST34_VERSION, TEST35_VERSION, TEST37_VERSION, TEST38_VERSION, TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 原生表情处理接管后释放重复的 Lua 姿态副本，保留当前动画、归还和调试读数。

### {TEST24_VERSION}""")
        if version in (TEST26_VERSION, TEST27_VERSION, TEST30_VERSION, TEST31_VERSION, TEST33_VERSION, TEST34_VERSION, TEST35_VERSION, TEST37_VERSION, TEST38_VERSION, TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 初次绑定表情时直接从关节分量生成校验数据，减少临时字符串。保留原来的关节读取与独立校验。

### {TEST25_VERSION}""")
        if version in (TEST27_VERSION, TEST30_VERSION, TEST31_VERSION, TEST33_VERSION, TEST34_VERSION, TEST35_VERSION, TEST37_VERSION, TEST38_VERSION, TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 表情第一次接管时，直接核对同帧读到的三个通道，保留源脸与目标的写入顺序。下次使用前复核当前关节。

### {TEST26_VERSION}""")
        if version in (TEST30_VERSION, TEST31_VERSION, TEST33_VERSION, TEST34_VERSION, TEST35_VERSION, TEST37_VERSION, TEST38_VERSION, TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 读取没有附加目标的中性表情时，复用同一份数据进行比较和首次写入，减少反复创建的位置、旋转和缩放对象。保留原来的诊断和恢复路径。

### {TEST27_VERSION}""")
        if version in (TEST31_VERSION, TEST33_VERSION, TEST34_VERSION, TEST35_VERSION, TEST37_VERSION, TEST38_VERSION, TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 因单个角色换装需要重新检查表情时，保留内容没有变化的通道列表。打开面板、预览和手动刷新仍读取全部当前值。

### {TEST30_VERSION}""")
        if version in (TEST33_VERSION, TEST34_VERSION, TEST35_VERSION, TEST37_VERSION, TEST38_VERSION, TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 同时开启极致性能模式和画外暂停时，已确认在画外的联机猎人减少重复的面部姿态写入。转回画内时复核当前帧，保留动画和表情权重。
- 对支持的关节接口减少重复读取当前姿态的开销。缺少接口时沿用常规读取。

### {TEST31_VERSION}""")
        if version in (TEST35_VERSION, TEST37_VERSION, TEST38_VERSION, TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 减少重复检查猎人外观部件的开销。部件增减、替换或顺序变化时仍按原流程刷新。

### {TEST34_VERSION}""")
        if version in (TEST37_VERSION, TEST38_VERSION, TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 多人场景复用表情配置比较所需的临时数组。配置和表情修改仍在原来的检查时机生效。

### {TEST35_VERSION}""")
        if version in (TEST38_VERSION, TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 同一个角色的表情绑定未变化时，重建只复用清空后的计算数组。新的权重仍按当前动作从头计算。

### {TEST37_VERSION}""")
        if version in (TEST39_VERSION, TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 已有同款外观的联机猎人换装完毕时，只重新连接该角色的表情。首次出现的外观、换人、换场景和同时发生多项变化时沿用全场检查。

### {TEST38_VERSION}""")
        if version in (TEST40_VERSION, TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 刷新捏脸后没有基础权重的部件可以复用一张空表，其他部件仍保留自己的权重。

### {TEST39_VERSION}""")
        if version in (TEST41_VERSION, TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 批量读取表情配置时，已确认不存在的预设可跳过打开文件。保留原作者的缓存期限和主动刷新。

### {TEST40_VERSION}""")
        if version in (TEST42_VERSION, TEST43_VERSION):
            text = legacy.once(text, f"### {version}", f"""### {version}

- 同一角色批量更新多个形态键时，减少重复的写入权限检查。开始和提交时仍分别确认，其他角色的控制互不影响。

### {TEST41_VERSION}""")
        if version == TEST43_VERSION:
            text = legacy.once(text, f"### {version}", f"""### {version}

- 处理面部动作和写入形态键时，减少重复查询方法产生的临时对象。换装后仍会读取当前部件。

- 初次读档时等待场景角色就绪，避免重复登记表情。在场角色复用本轮记录，仍逐次核对部件并保留定期完整检查。

### {TEST42_VERSION}""")
        members["README.md"] = text.encode("utf-8")
    archive = out / f"WMPSKSCompatibility_v{version}.zip"
    raw = legacy.build_sks.zip_members(members)
    if archive.exists() and archive.read_bytes() != raw:
        raise ValueError(f"refusing to replace a different existing candidate: {archive}")
    archive.write_bytes(raw)
    report = {
        "archive": archive.name,
        "sha256": digest(raw),
        "companion_sha256": digest(dll),
        "setter_sha256": digest(members[SETTER]),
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
    parser.add_argument("--out", type=Path, help="destination for the compatibility candidate")
    parser.add_argument("--readme", type=Path, help="README for the candidate")
    parser.add_argument("--actors", type=Path, help="optional actor-scoped archive for replay with --channels")
    parser.add_argument("--channels", type=Path, help="include the split-source compatibility and replay official modules")
    parser.add_argument("--match", action="store_true", help="replay without compiling or writing output")
    parser.add_argument("--expect-126", action="append", default=[], metavar="MECHANISM",
                        help="require this mechanism to match official 1.26.0")
    parser.add_argument("--transformed-out", type=Path, help="local destination for the actual preloaded test modules")
    controls = parser.add_mutually_exclusive_group()
    controls.add_argument("--test33", action="store_true", help="limit unseen remote face writes during stable gameplay")
    controls.add_argument("--test37", action="store_true", help="reuse work arrays for actor configuration signatures")
    controls.add_argument("--test38", action="store_true", help="reuse cleared weight storage on matching receivers")
    controls.add_argument("--test43", action="store_true", help="reuse object methods and retain active cast entries during scene checks")
    controls.add_argument("--test42", action="store_true", help="group known NPC permissions in the native weight batch")
    controls.add_argument("--test41", action="store_true", help="restore confirmed preset miss checks on batch-selected caches")
    controls.add_argument("--test40", action="store_true", help="reuse discarded, empty private base-weight storage")
    controls.add_argument("--test39", action="store_true", help="refresh a settled remote actor using a verified scene layout")
    controls.add_argument("--test35", action="store_true", help="check direct child signatures with supported SDK interfaces")
    controls.add_argument("--test34", action="store_true", help="use supported live joint channels with standard fallback")
    controls.add_argument("--test31", action="store_true", help="reuse unchanged expression view rows during lifecycle scans")
    controls.add_argument("--test30", action="store_true", help="preserve the exact resume and neutral samples in packed channel buffers")
    controls.add_argument("--test27", action="store_true", help="reuse the first independent current-pose reference")
    controls.add_argument("--test26", action="store_true", help="pack verified face vectors directly into native rows")
    controls.add_argument("--test25", action="store_true", help="retire a redundant FaceHold snapshot after native adoption")
    controls.add_argument("--test24", action="store_true", help="read ordered current parts via the shared SDK")
    controls.add_argument("--test23", action="store_true", help="dispatch NPC signature reads via the managed interface")
    controls.add_argument("--test22", action="store_true", help="copy flat actor gains into independent debug snapshots")
    controls.add_argument("--test21", action="store_true", help="defer target history initialization and share read-only sculpt masks")
    controls.add_argument("--test20", action="store_true", help="reuse native traversal methods and stream channel digests")
    controls.add_argument("--test19", action="store_true", help="reuse verified sculpt indices and per-refresh traversal state")
    controls.add_argument("--test18", action="store_true", help="share immutable copy rows and avoid scene closures")
    controls.add_argument("--test17", action="store_true", help="simplify buffered calibration calculations")
    controls.add_argument("--test16", action="store_true", help="reuse unchanged Sculpt rows and per-scan indices")
    controls.add_argument("--test15", action="store_true", help="share a typed scan within a single part read")
    controls.add_argument("--test14", action="store_true", help="use fixed-size FaceHold channels with the test13 Lua payload")
    controls.add_argument("--test13", action="store_true", help="reduce recurring allocations in the SKS tick")
    controls.add_argument("--test12", action="store_true", help="test player queues, scan reuse and per-joint pose storage")
    controls.add_argument("--test10", action="store_true", help="rebuild the unmodified 1.1.1-test10 control")
    controls.add_argument("--test9", action="store_true", help="rebuild the unmodified 1.1.1-test9 control")
    controls.add_argument("--test8", action="store_true", help="rebuild the unmodified 1.1.1-test8 control")
    controls.add_argument("--test7", action="store_true", help="rebuild the unmodified 1.1.1-test7 control")
    controls.add_argument("--test6", action="store_true", help="rebuild the unmodified 1.1.1-test6 control")
    controls.add_argument("--test5", action="store_true", help="rebuild the unmodified 1.1.1-test5 control")
    controls.add_argument("--test4", action="store_true", help="rebuild the unmodified 1.1.1-test4 control")
    args = parser.parse_args()
    if args.actors and not args.channels:
        parser.error("--actors requires --channels")
    if args.channels:
        args.test43 = True
    if args.test43:
        args.test42 = True
    if args.test42:
        args.test41 = True
    if args.test41:
        args.test40 = True
    if args.test40:
        args.test39 = True
    if args.test39:
        args.test38 = True
    if args.test38:
        args.test37 = True
    if args.test37:
        args.test35 = True
    if args.test35:
        args.test34 = True
    if args.test34:
        args.test33 = True
    if args.test33:
        args.test31 = True
    if args.test31:
        args.test30 = True
    if args.test30:
        args.test27 = True
    if args.test27:
        args.test26 = True
    if args.test26:
        args.test25 = True
    if args.test25:
        args.test24 = True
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
    dispatch = args.test20 or args.test21 or args.test22 or (args.test23 or args.test24)
    refresh = args.test19 or dispatch
    inventory = args.test18 or refresh
    signals = args.test17 or inventory
    reuse_indices = args.test16 or signals
    walk_parts = args.test15 or reuse_indices
    frame_work = args.test13 or args.test14 or walk_parts
    version = (TEST4_VERSION if args.test4 else TEST5_VERSION if args.test5 else TEST6_VERSION if args.test6
               else TEST7_VERSION if args.test7 else TEST8_VERSION if args.test8 else TEST9_VERSION if args.test9 else TEST10_VERSION if args.test10 else TEST12_VERSION if args.test12 or frame_work else VERSION)
    previous = test4_candidate(legacy, baseline, control=version not in (TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION, TEST8_VERSION))
    code = previous if args.test4 else defer_watched_pose(legacy, previous)
    if version in (TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION, TEST8_VERSION, TEST7_VERSION, TEST6_VERSION):
        code = ordered_walk(legacy, code)
    if version in (TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION, TEST8_VERSION, TEST7_VERSION):
        control = code
        code = expired_sources(legacy, control)
    if version in (TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION, TEST8_VERSION):
        subprocess.run(["lua", "-E", str(HERE / "TestStage.lua"),
                        str(HERE / "SksActorRetirement.lua")], check=True, stdout=subprocess.DEVNULL)
    if version in (TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION):
        test8 = code
        code = early_expiry(legacy, test8)
    if version in (TEST12_VERSION, VERSION, TEST10_VERSION):
        code = typed_signature(legacy, code)
    if version in (TEST12_VERSION, VERSION):
        control10 = code
        code = sculpt_retirement(legacy, control10)
    if version == TEST12_VERSION:
        control11 = code
        code = reuse_reference(legacy, player_weights(legacy, control11))
    if frame_work:
        control12 = code
        code = frame_improvements(legacy, code)
    if walk_parts:
        control14 = code
        code = part_walk(legacy, code)
    if reuse_indices:
        control15 = code
        code = add_feature(legacy, code, "ViewRows.lua")
        code = add_feature(legacy, code, "DynamicIndex37.lua")
        control16 = code
        if signals:
            code = add_feature(legacy, code, "SignalRules.lua")
            control17 = code
            if inventory:
                code = add_feature(legacy, code, "CopyRows39.lua")
                with_copies = code
                code = add_feature(legacy, code, "SceneChannelKeys.lua")
                control18 = code
                if refresh:
                    code = add_feature(legacy, code, "Scalar40.lua")
                    scalar = code
                    code = add_feature(legacy, code, "RigRefreshStrict.lua")
                    control19 = code
                    if dispatch:
                        code = add_feature(legacy, code, "SignatureDispatch.lua")
                        code = add_feature(legacy, code, "SceneStreamDigest.lua")
                        control20 = code
                        if args.test21 or args.test22 or (args.test23 or args.test24):
                            code = add_feature(legacy, code, "LateTargetWeights.lua")
                            weights21 = code
                            code = add_feature(legacy, code, "OwnerMasks.lua")
                            if digest(code) != "d3da4991111c3ceee397e2c1017fff90f5be1e86abefc32a17e17417ad41c18b":
                                raise ValueError("unexpected test21 payload digest")
                            control21 = code
                            if args.test22 or (args.test23 or args.test24):
                                code = add_feature(legacy, code, "Snapshot.lua")
                                if digest(code) != "b491a14120cadc390459cf4f224e02f2627acdb97c1a39ca24e7d5fed41723e2":
                                    raise ValueError("unexpected test22 payload digest")
                                control22 = code
                                if (args.test23 or args.test24):
                                    code = add_feature(legacy, code, "OwnerParts.lua")
                                    if digest(code) != "806c8d73fc3a3269788466ded9ece63e8eee7b587e5790b817efff3029514a99":
                                        raise ValueError("unexpected test23 payload digest")
                                    control23 = code
                                    if args.test24:
                                        code = add_feature(legacy, code, "Ordered.lua")
                                        if digest(code) != "4e8774f48055737f9499a1ba2d4c7deb34d5040e723bf690f6da12d386ff4ce3":
                                            raise ValueError("unexpected ordered signature payload digest")
    frame_candidate = code
    if args.test25:
        code = add_feature(legacy, code, "TrimPose.lua")
        if digest(code) != "65551e6e285e392aed092d7589a75aaa3b46e79a7bc830f173e6fbdf8e709c01":
            raise ValueError("unexpected snapshot source")
    if args.test26:
        code = vector_inputs(legacy, code)
    snapshot_control = code
    if args.test27:
        code = first_pose_reference(legacy, code)
    first_control = code
    if args.test30:
        code = compact_neutral(legacy, code)
    neutral_control = code
    if args.test31:
        code = add_feature(legacy, code, "RosterView.lua")
    if args.test33:
        from replay_remote import remote_pose
        remote_control = code
        code = remote_pose(legacy, code, add_feature)
    remote_candidate = code
    if args.test35:
        code = add_feature(legacy, code, "DirectChildren.lua")
    actor_control = code
    if args.test37:
        code = add_feature(legacy, code, "ActorSignature.lua")
    workspace_before = code
    if args.test38:
        code = add_feature(legacy, code, "RebuildWorkspace.lua")
    remote_before = code
    if args.test39:
        from replay_remote_refresh import owner_hint
        code = add_feature(legacy, owner_hint(code, legacy), "RemoteRefresh.lua")
    base_control = code
    if args.test40:
        code = add_feature(legacy, code, "BaseStorage.lua")
    # Historical transitions check individual increments up to test40. Replay
    # the full supplied expectation list again after the independent reader change.
    # 上一阶段的回放不包含稍后才添加的五项。成品仍须核对命令行指定的全部机制。
    until42 = args.expect_126
    if args.test43:
        late = {"writer_object_address", "hold_object_address", "active_cast_signature", "initial_roster", "live_part_methods"}
        until42 = [name for name in until42 if name not in late]
    required = until42
    if args.test41:
        required = [name for name in required if name != "binding_file_absence"]
    results = replay(legacy, baseline, code, upstream, required)
    if version in (TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION, TEST8_VERSION, TEST7_VERSION):
        results["1.26.0"]["expiry"] = replay_expiry(
            legacy, control, code, upstream, results, include_early=version in (TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION))
    if not args.test4:
        results["1.26.0"]["deferred_pose"] = replay_deferred_pose(
            legacy, previous, code, upstream, results,
            num_buffers=3 if version == TEST12_VERSION else 4,
            include_expiry=version in (TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION, TEST8_VERSION, TEST7_VERSION), include_early=version in (TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION))
    if version in (TEST12_VERSION, VERSION, TEST10_VERSION, TEST9_VERSION):
        results["1.26.0"]["early_expiry"] = replay_early_expiry(legacy, test8, code, upstream, results)
    if version in (TEST12_VERSION, VERSION):
        replay_sculpt(legacy, control10, code, upstream, results)
    if version == TEST12_VERSION:
        replay_player_weights(legacy, control11, control12 if frame_work else code, upstream, results)
    if frame_work:
        replay_frames(legacy, control12, frame_candidate, upstream, results)
        version = TEST14_VERSION if args.test14 else TEST13_VERSION
        if walk_parts:
            from replay_parts import run
            for label, inputs in (("1.26.0", official_sources(upstream)), ("1.24.0", legacy.official_sources()),
                                  ("1.23.0", legacy.older_sources())):
                old = legacy.decisions(control14, inputs, "prior " + label)
                new = legacy.decisions(control15 if reuse_indices else code, inputs, "test15 " + label)
                if set(new) != set(old) | {"current_part_walk"} or any(
                        new[k]["state"] != row["state"] for k, row in old.items()):
                    raise ValueError("changed an existing SKS mechanism on " + label)
                if label == "1.26.0" and new["current_part_walk"]["state"] != "matched":
                    raise ValueError("missing part walk on reference input")
            results["1.26.0"]["parts"] = run(
                legacy, control14, code, official_sources(upstream), require_hit=True)
            version = TEST15_VERSION
        if reuse_indices:
            from replay_sculpt_scans import replay_scans
            results["1.26.0"]["sculpt_scans"] = replay_scans(
                legacy, control15, control16, official_sources(upstream), SCULPT_SCANS)
            version = TEST16_VERSION
            if signals:
                for label, inputs in (("1.26.0", official_sources(upstream)), ("1.24.0", legacy.official_sources()),
                                      ("1.23.0", legacy.older_sources())):
                    before = legacy.decisions(control16, inputs, "test16 " + label)
                    after = legacy.decisions(control17, inputs, "test17 " + label)
                    capability = "buffered_signal_rules"
                    if set(after) != set(before) | {capability} or any(
                            after[k]["state"] != row["state"] for k, row in before.items()):
                        raise ValueError("unrelated SKS mechanism changed on " + label)
                    if after[capability]["state"] != ("matched" if label == "1.26.0" else "original"):
                        raise ValueError("unexpected decision for reference calibration source " + label)
                version = TEST17_VERSION
                if inventory:
                    from replay_copy_rows import replay_copies
                    from replay_parts import run as replay_scope
                    official = official_sources(upstream)
                    results["1.26.0"]["copy_rows"] = replay_copies(legacy, control17, with_copies, official)
                    results["1.26.0"]["channel_scope"] = replay_scope(legacy, with_copies, control18, official)
                    variants = [("1.26", official, True), ("1.24", legacy.official_sources(), False),
                                ("1.23", legacy.older_sources(), False)]
                    for mod, old, new in (("Names", b"if last ~= first", b"if last and last ~= first"),
                                          ("Scene", b'return ok and n or "?"', b'return ok and n or "+"')):
                        path = "ShapeKeySystem_Core/" + mod + ".lua"
                        if old not in official[path]:
                            raise ValueError("missing negative fixture " + mod)
                        variants.append((mod, official | {path: official[path].replace(old, new)}, False))
                    for label, inputs, active in variants:
                        before = legacy.decisions(with_copies, inputs, "copy " + label)
                        after = legacy.decisions(control18, inputs, "combined " + label)
                        if (after.pop("scene_channel_keys")["state"] != ("matched" if active else "original")
                                or set(before) != set(after)
                                or any(after[k]["state"] != x["state"] for k, x in before.items())):
                            raise ValueError("unexpected scene decision " + label)
                    version = TEST18_VERSION
                    if refresh:
                        from replay_scalars import replay_scalars
                        from replay_rigs import replay_rigs
                        results["1.26.0"]["scalar_inventory"] = replay_scalars(legacy, control18, scalar, official)
                        results["1.26.0"]["rig_refresh"] = replay_rigs(legacy, control18, control19, official)
                        version = TEST19_VERSION
                        if dispatch:
                            from replay_signature import verify_walk
                            results["1.26.0"]["signature_dispatch"] = verify_walk(legacy, control19, control20, official)
                            version = TEST20_VERSION
                            if args.test21 or args.test22 or (args.test23 or args.test24):
                                from replay_late_weights import replay_late_weights
                                report21 = results["1.26.0"]
                                history21 = replay_late_weights(legacy, control20, weights21, official)
                                if "TOTAL\t19\t712" not in history21["log"]:
                                    raise ValueError("incomplete target history replay")
                                report21["late_target_weights"] = history21
                                from replay_owner_masks import verify_masks
                                report21["sculpt_owner_masks"] = verify_masks(legacy, weights21, control21, official)
                                report21["scope21"] = replay_scope(legacy, control20, frame_candidate, official)
                                if "TOTAL\t36\t" not in report21["scope21"]["log"] or "\tdrift\t0" not in report21["scope21"]["log"]:
                                    raise ValueError("test21 public scan drift")
                                version = TEST21_VERSION
                                if args.test22 or (args.test23 or args.test24):
                                    from replay_actor_rows import verify_rows
                                    report21["actor_debug_rows"] = verify_rows(legacy, control21, control22, official)
                                    version = TEST22_VERSION
                                    if (args.test23 or args.test24):
                                        from replay_owner_parts import verify_owner
                                        report21["npc_part_dispatch"] = verify_owner(legacy, control22, control23, official)
                                        version = TEST23_VERSION
                                        if args.test24:
                                            from replay_ordered import verify_order
                                            report21["ordered_signature"] = verify_order(legacy, control23, frame_candidate, official)
                                            version = TEST24_VERSION
    if args.test25:
        from replay_trim import verify_trim
        results["1.26.0"]["retire_pose_snapshot"] = verify_trim(
            legacy, vector_inputs(legacy, frame_candidate) if args.test26 else frame_candidate,
            snapshot_control, upstream, official_sources(upstream), write_transformed)
        version = TEST26_VERSION if args.test26 else TEST25_VERSION
    if args.test27:
        from replay_trim import verify_first
        results["1.26.0"]["first_pose_reference"] = verify_first(
            legacy, snapshot_control, first_control, upstream, official_sources(upstream), write_transformed)
        version = TEST27_VERSION
    if args.test30:
        from replay_capture import verify_capture
        results["1.26.0"]["compact_neutral_capture"] = verify_capture(
            legacy, first_control, neutral_control, upstream, official_sources(upstream), write_transformed)
        version = TEST30_VERSION
    if args.test31:
        from replay_refresh import verify_refresh
        results["1.26.0"]["actor_expression_view_reuse"] = verify_refresh(
            legacy, neutral_control, remote_control if args.test33 else code, upstream, official_sources(upstream), write_transformed)
        version = TEST31_VERSION
    if args.test33:
        from replay_remote import verify_remote
        results["1.26.0"]["remote_pose_visibility"] = verify_remote(
            legacy, remote_control, remote_candidate, upstream, official_sources(upstream), write_transformed)
        version = TEST34_VERSION if args.test34 else TEST33_VERSION
    if args.test35:
        from replay_direct import verify_direct
        results["1.26.0"]["direct_children"] = verify_direct(
            legacy, remote_candidate, actor_control, upstream, official_sources(upstream), write_transformed)
        version = TEST35_VERSION
    if args.test37:
        from replay_actor_signature import verify_actor_signature
        results["1.26.0"]["actor_signature_buffer"] = verify_actor_signature(
            legacy, actor_control, workspace_before, upstream, official_sources(upstream), write_transformed)
        version = TEST37_VERSION
    if args.test38:
        from replay_rebuild_workspace import verify_rebuild_workspace
        results["1.26.0"]["rebuild_workspace"] = verify_rebuild_workspace(
            legacy, workspace_before, remote_before, upstream, official_sources(upstream), write_transformed)
        version = TEST38_VERSION
    if args.test39:
        from replay_remote_refresh import verify_remote_refresh
        results["1.26.0"]["remote_refresh_scope"] = verify_remote_refresh(
            legacy, remote_before, base_control, upstream, official_sources(upstream), write_transformed)
        version = TEST39_VERSION
    if args.test40:
        from replay_base_storage import verify_base_storage
        results["1.26.0"]["private_base_storage"] = verify_base_storage(
            legacy, base_control, code, upstream, official_sources(upstream), write_transformed)
        version = TEST40_VERSION
    if args.test41:
        from replay_preset_cache import bind_batch, verify_preset_cache
        prior = code
        code = bind_batch(legacy, prior)
        checks = verify_preset_cache(legacy, prior, code, official_sources(upstream))
        for tag, outcome in replay(legacy, baseline, code, upstream, until42).items():
            results[tag].update(outcome)
        results["1.26.0"]["preset_cache_selection"] = checks
        version = TEST41_VERSION
    if args.test42:
        code = npc_weight_queue(legacy, code)
        for tag, outcome in replay(legacy, baseline, code, upstream, until42).items():
            results[tag].update(outcome)
        replay_player_weights(legacy, control11, npc_weight_queue(legacy, control12), upstream, results)
        version = TEST42_VERSION
    if args.test43:
        code = public_getters(legacy, code, upstream, results)
        code = live_cast(legacy, code, upstream, results)
        code = live_method_reads(legacy, code, upstream, results)
        for tag, outcome in replay(legacy, baseline, code, upstream, args.expect_126).items():
            results[tag].update(outcome)
        version = TEST43_VERSION
    if args.channels:
        channels = pinned(args.channels, CHANNELS_SHA256)
        code = merge_channels(legacy, code, upstream, channels, results, args.expect_126)
        from replay_sculpt_native import replay as replay_native_sculpt
        results["1.28.0"]["proofs"]["NativeSculpt"] = replay_native_sculpt(legacy, code, official_sources(channels))
        from DetachedFace import detached_faces, verify_detached, verify_contracts
        previous = code
        code = detached_faces(legacy, code)
        from SksActorScopes import support_scoped_expressions, preserve_segment_cleanup, verify_actor_contracts
        source = support_scoped_expressions(legacy, code.decode("ascii"))
        code = preserve_segment_cleanup(legacy, source).encode("ascii")
        code = add_feature(legacy, code, "IdleRows.lua")
        code = add_feature(legacy, code, "StableReads.lua")
        code = add_feature(legacy, code, "IdleQuestStop.lua")
        code = legacy.edit_helper(code.decode("ascii"), "SksCompanion", '    return not b or (native_admission(b) or b.allow_sks)(face) ~= false', '    if not b then return true end\n    local native = native_admission(b)\n    if native then return native(face, "scan_face") ~= false end\n    return b.allow_sks(face) ~= false').encode("ascii")
        code = add_feature(legacy, code, "LiveEmpty.lua")
        # Retain the historical payloads for reproducible comparison. Only extend
        # the current reader for the verified optional adapter producer.
        provider = (HERE / "HoldProvider.lua").read_text(encoding="ascii").rstrip()
        code = legacy.once(code.decode("ascii"), "        count(h, update, v.list, 1)", provider).encode("ascii")
        legacy.build_sks.check_syntax(code)
        # Register the optional mesh status reader only after the usual API entry.
        late = b"""
        -- Optional readers are not loader triggers. Leave preloaded modules
        -- untouched, including older recovery-only variants of Guard.
        for key, name in pairs(Mechanisms.status_readers or {}) do
            local row = receipt.features[key]
            local mod = compiled[name]
            if mod and row and row.state=="matched" and pkg.preload[name]==nil and pkg.loaded[name]==nil then
                pkg.preload[name] = function()
                    receipt.loaded[name] = true
                    return mod.chunk(name, mod.path)
                end
            end
        end
"""
        mark = b"        published = compiled\n"
        code = legacy.once(code,mark,late+mark)
        from DisplayNames import links
        control = (HERE / "ViewRows.lua").read_text(encoding="ascii").strip()
        enhanced = (HERE / "ViewRowsWithNames.lua").read_text(encoding="ascii").strip()
        code = links(legacy, legacy.once(code.decode("ascii"),control,enhanced)).encode("ascii")
        legacy.build_sks.check_syntax(code)
        sources = legacy.official_sources()
        results["1.28.0"]["face_contract"] = verify_contracts(legacy, code, previous, {
            "1.24": sources, "1.26": official_sources(upstream), "1.28": official_sources(channels)})
        old_api = legacy.decisions(code, sources, "1.24.0")
        results["1.24.0"]["candidate"] = old_api
        results["1.24.0"]["candidate_matched"] = sum(x["state"] == "matched" for x in old_api.values())
        for label, raw, emit in (("1.26.0", upstream, write_transformed),
                                  ("1.28.0", channels, write_channel_sources)):
            probe = legacy.decisions(code, official_sources(raw), label)
            old = results[label]["candidate"]
            if any(probe[name]["state"] != row["state"] for name, row in old.items()):
                raise ValueError("unexpected feature change on " + label)
            results[label]["candidate"] = probe
            results[label]["candidate_matched"] = sum(x["state"] == "matched" for x in probe.values())
            verify_detached(legacy, code, raw, emit, results[label].setdefault("proofs", {}))
        from SourceSnapshot127 import apply as apply_snapshot127
        control127 = code
        code = apply_snapshot127(legacy, control127)
        # 只扩展已有的可选文件检查和键名生成，通道、解绑定和场景交接沿用原流程。
        from BindingIndex131 import apply as apply_binding_reader
        from ReaderScope68 import apply as guard_reader_scope
        from NamesKeys65 import apply as apply_key_builder
        code = apply_binding_reader(legacy, code)
        code = guard_reader_scope(legacy, code)
        code = apply_key_builder(legacy, code)
        for label, data in (("1.24.0", sources), ("1.26.0", official_sources(upstream)),
                            ("1.28.0", official_sources(channels))):
            old = results[label]["candidate"]
            probe = legacy.decisions(code, data, label)
            active = label == "1.28.0"
            for name, row in old.items():
                expected = "matched" if name == "outfit_profile_module" and active else row["state"]
                if probe[name]["state"] != expected:
                    raise ValueError(f"{label} changed unrelated feature {name}")
            if probe["actor_source_snapshot"]["state"] != ("matched" if active else "original"):
                raise ValueError("unexpected source snapshot scope on " + label)
            results[label]["candidate"] = probe
            results[label]["candidate_matched"] = sum(x["state"]=="matched" for x in probe.values())
        control_proofs = results["1.28.0"]["proofs"]
        checks127 = {}
        check_channels(legacy, code, channels, checks127, control127=control127)
        control_proofs.update(checks127["1.28.0"]["proofs"])
        if args.actors:
            actors = args.actors.read_bytes()
            actor_label = ACTOR_SAMPLES.get(digest(actors))
            if not actor_label:
                raise ValueError(f"unrecognized replay archive: {args.actors}")
            check_channels(legacy, code, actors, results, source_label=actor_label, control127=control127)
            row = results[actor_label]
            for name in ("native_facehold_lists", "hold_object_address"):
                if row["candidate"][name]["state"] != "matched":
                    raise ValueError(f"actor sample lost a FaceHold optimization: {name}")
            verify_detached(legacy, code, actors, write_channel_sources, row["proofs"])
            row["scope_contracts"] = verify_actor_contracts(legacy, code, official_sources(actors), row["candidate"])
        version = CURRENT_VERSION
        if not args.readme:
            args.readme = HERE / "README.md"
    if args.match:
        report = results
    else:
        report = package(legacy, code, members, results, args.out.resolve(), args.readme, version)
    if args.transformed_out:
        if args.channels:
            report["transformed_source"] = write_channel_sources(
                legacy, code, actors if args.actors else channels, args.transformed_out.resolve())
        else:
            report["transformed_source"] = write_transformed(legacy, code, upstream, args.transformed_out.resolve())
    encoded = json.dumps(report, indent=2)
    if not args.match:
        (args.out.resolve() / "build.json").write_text(encoded + "\n", encoding="utf-8")
    print(encoded)


if __name__ == "__main__":
    main()

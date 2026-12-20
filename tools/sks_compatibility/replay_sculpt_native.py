"""Exercise scan-local reuse with the author's own mesh retirement path."""
from pathlib import Path
from replay_copy_rows import run_lua, materialize, API, SCULPT
from replay_owner_masks import check_sources
from replay_rigs import _materialize

HERE = Path(__file__).resolve().parent
WORK = ("sculpt_scan_indices", "sculpt_copy_rows", "sculpt_scalar_inventory", "sculpt_owner_masks")


def replay(legacy, code, sources):
    after, src = materialize(code, sources, "native actor removal")
    if not all(after.get(k) == "matched" for k in WORK):
        raise ValueError("expected scan-local readers on author-managed retirement")
    if any(after.get(k) != "original" for k in ("same_scene_actor_retirement", "sculpt_single_owner")):
        raise ValueError("native retirement must stay authoritative")
    if b"__wmp_save_warm" in src or b"function S.forget_meshes(" not in src:
        raise ValueError("expected original retirement callback")
    lit = legacy.build_sks.lua
    helpers = {k: sources["ShapeKeySystem_Core/"+k+".lua"]
               for k in ("Names", "Util", "NameHash", "Labels", "External")}
    args = ",".join(map(lit, (sources[SCULPT], src, helpers)))
    cases = (HERE/"Replay39.lua").read_text("ascii")
    for marker in ("not previous[t.dyn_by_norm] and ", "not previous[v.idx] and "):
        cases = legacy.once(cases, marker, "")
    where = "local function bench(name,n,mode,k)"
    cases = legacy.once(cases, where, (HERE/"Checks.lua").read_text("ascii") + "\n" + where)
    rows = run_lua(f"assert(load({lit(cases.encode('ascii'))},'=NativeSculpt','t'))({args})\n")
    if (not any(x.startswith("LIFETIME\t") for x in rows)
            or not any(x.startswith("PASS\t82\t292\t") for x in rows)):
        raise ValueError("incomplete rebuild comparisons")
    _, candidate = _materialize(code, sources, "native ownership")
    checks = check_sources(legacy, sources[API], candidate["API"])
    denied = {}
    for part, marker, text, blocks in (
            (API, b"Sculpt.forget_meshes(meshes)", b"Sculpt.forget_later(meshes)", WORK),
            (SCULPT, b"if meshes[K.targets[i].mesh] then table.remove(K.targets, i) end",
             b"if meshes[K.targets[i].mesh] then K.targets[i].dead = true end", WORK),
            (API, b"if cfg.enabled and #Sculpt.K.targets > 0 then",
             b"if cfg.enabled and #Sculpt.K.targets > 0 then K.items = Sculpt.K.targets[1].items", WORK[1:]),
            (SCULPT, b"local last, writes = t.last, 0", b"local last, writes = t.last, 0; retain(t.items)", WORK[1:])):
        alt = sources | {part: legacy.once(sources[part], marker, text)}
        state = legacy.decisions(code, alt, "new dependency on sculpt records")
        for key in blocks:
            if state[key]["state"] != "original":
                raise ValueError("unexpected sharing after contract changed: " + key)
        denied[str(marker, "ascii")] = list(blocks)
    return dict(rows=rows, ownership=checks, fallback=denied)

"""Verify optional preset acceleration on the actual transformed lazy read."""
import subprocess

FEATURE = 'binding_file_absence'
PATH = 'ShapeKeySystem_Core/Presets.lua'


def bind_batch(legacy, code):
    # Preserve the stock choice of cache, including a disabled or forgotten one.
    original = "    assert(body.first == read.first and body.last == read.last, \"unexpected preset JSON caching\")"
    accepts = '''    -- A batch may choose its cache at read time. Preserve the author's
    -- decision and lifetime. A nil cache still performs the stock read.
    if body.first ~= read.first then
        local batch=find(presets, "local @cache = @using and @table_for_batch or nil",p,read)
        assert(batch.first==read.first and batch.last+1==body.first,"unknown preset cache selection")
    end
    assert(body.last==read.last,"unknown preset cache tail")'''
    source = legacy.once(code.decode("utf-8"), original, accepts)
    # The digest recognizer sees earlier source edits. It also needs the
    # require prefix attached at compilation, before those source lines.
    source = legacy.once(source, "edits, {chunk = chunk, path = input.path}",
                         "edits, {chunk = chunk, path = input.path, prefix = prefix}")
    render = "document = Edit.document(Edit.render(document.source, applied[name]))"
    source = legacy.once(source, render,
                         render + "\n                    document.compiled_prefix = compiled[name].prefix")
    source = legacy.once(source, 'local prefix=u.source:sub(1,u.tokens[token].lo-1):gsub',
                         'local prefix=((u.compiled_prefix or "")..u.source:sub(1,u.tokens[token].lo-1)):gsub')
    return source.encode("utf-8")


def read_chunk(legacy, code, sources, name="ShapeKeySystem_Core.Presets"):
    from sks_motion_face_readers import source_replay
    tail = """
local key="ShapeKeySystem_Core.Presets"
assert(pkg.preload[key])(key)
local bytes=assert(delivered[key])
print("preset", (bytes:gsub(".", function(ch) return string.format("%02x", ch:byte()) end)))
"""
    tail = tail.replace("ShapeKeySystem_Core.Presets",name)
    scenario = {"name":"preset cache selection", "features":{FEATURE:"matched"}}
    script = source_replay(code, sources, scenario, tail)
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
    rows = [s.split(b"\t")[1] for s in run.stdout.splitlines() if s.startswith(b"preset\t")]
    if len(rows) != 1:
        raise ValueError(name)
    return bytes.fromhex(rows[0].decode('ascii')).decode("utf-8")


def verify_line_numbers(util, scene):
    import re
    spans = re.findall(r"info\.linedefined~=(\d+) or info\.lastlinedefined~=(\d+)", scene)
    if len(spans) != 1:
        raise ValueError("missing digest check")
    # Use the compiled code with all original whitespace, including leading blank lines.
    if "]========]" in util:
        raise ValueError("long bracket collision")
    script = ("""
local env=setmetatable({require=function()return {register=function()end}end},{__index=_G})
local u=assert(load([========[\n""" + util + """]========],"@util","t",env))()
local info=debug.getinfo(u.fnv,"S")
assert(info.source==debug.getinfo(u.path,"S").source and u.fnv("test")=="afd071e5")
print(info.linedefined,info.lastlinedefined)
""")
    data = subprocess.run(["lua","-E","-"],input=script.encode("utf-8"),capture_output=True)
    if data.returncode:
        raise ValueError(data.stderr.decode("utf-8",errors="replace"))
    actual = list(map(int,data.stdout.split()))
    if actual != list(map(int,spans[0])):
        raise ValueError(("digest skipped",actual,spans))
    return actual


def verify_preset_cache(legacy, before, after, official):
    from pathlib import Path
    prior = legacy.official_sources()

    def variant(x):
        new = dict(official)
        source = new[PATH]
        new[PATH] = source.replace(b"local cache = in_batch and json_cache or nil", x)
        assert new[PATH] != source
        return new

    def cut(raw):
        text = raw.replace("\r\n","\n")
        start = text.index("local U = require(")
        end = text.index("P.adapter = {}")
        return text[start:end] + "\nreturn P,live_json\n"

    def literal(s):
        if "]========]" in s:
            raise ValueError("unexpected closing delimiter")
        return "[========[" + s + "]========]"

    checks = {}
    for key, sources in (("current",official), ("prior",prior),
                         ("other",variant(b"local cache = in_batch and custom() or nil")),
                         ("extra",variant(b"local cache = in_batch and json_cache or nil; notify()"))):
        old = legacy.decisions(before, sources, "original " + key)
        new = legacy.decisions(after, sources, "trial " + key)
        delta = sorted(k for k in old if old[k]["state"] != new[k]["state"])
        if set(old)!=set(new) or delta != ([FEATURE] if key=="current" else []):
            raise ValueError("another feature changed")
        enabled = key in ("prior","current")
        if new[FEATURE]["state"] != ("matched" if enabled else "original"):
            raise ValueError("read contract " + key)
        check = checks[key] = {"state":new[FEATURE]["state"]}
        if enabled:
            stock = cut(sources[PATH].decode("utf-8"))
            changed = cut(read_chunk(legacy, after, sources))
            runner = Path(__file__).with_name("ReplayPresetCache.lua").read_text("utf-8")
            script = "local run=assert(load("+literal(runner)+",nil,'t'))\nrun("+literal(stock)+","+literal(changed)+")"
            run = subprocess.run(["lua","-E","-"],input=script.encode("utf-8"),capture_output=True)
            if run.returncode:
                raise ValueError(run.stderr.decode("utf-8",errors="replace"))
            cases, skipped, hits = map(int,run.stdout.split())
            if cases < 4000 or skipped < 50 or hits < 100:
                raise ValueError("insufficient tests")
            check.update(cases=cases, missed=skipped, hits=hits)
            if key == "current":
                util = read_chunk(legacy, after, sources, "ShapeKeySystem_Core.Util")
                scene = read_chunk(legacy, after, sources, "ShapeKeySystem_Core.Scene")
                check["digest"] = verify_line_numbers(util, scene)
    return checks

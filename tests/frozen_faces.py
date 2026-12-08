"""Exercise frozen face selection and shipped donor graphs (Python + lupa.lua54)."""
import json
import re
from pathlib import Path

from lupa.lua54 import LuaRuntime, lua_type

lua = LuaRuntime(unpack_returned_tuples=True)


def table(value):
    if isinstance(value, dict):
        return lua.table_from({key: table(item) for key, item in value.items()})
    if isinstance(value, list):
        return lua.table_from([table(item) for item in value])
    return value


def plain(value):
    if lua_type(value) != "table":
        return value
    keys = list(value.keys())
    if all(isinstance(key, int) for key in keys):
        return [plain(value[i]) for i in range(1, len(keys) + 1)]
    return {key: plain(value[key]) for key in keys}


lua.globals().json_load = lambda raw: table(json.loads(raw))
lua.globals().json_dump = lambda value: json.dumps(plain(value), separators=(",", ":"))

def graph(header, index):
    raw = Path("src/native/session/generated", header).read_text(encoding="utf-8")
    body = re.search(rf"inline constexpr char graph_{index}\[\] =\s*(.*?);", raw, re.S)[1]
    return "".join(re.findall(r'R"WMPFace\((.*?)\)WMPFace"', body, re.S))


lua.globals().fixed_graph = graph("EarlyFaceSources.generated.hpp", 12)
lua.globals().other_graph = graph("EarlyFaceSources.generated.hpp", 14)
lua.globals().complete_graph = graph("AgeStockDonors.generated.hpp", 13)
lua.execute('''
json = {load_string=function(raw) return json_load(raw) end,
    dump_string=function(value) return json_dump(value) end}
table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/" .. path:gsub("%.", "/") .. ".lua")) end
end)
local mode, seed = "static", 123
local stored = {}
local api = {peek=function() return {stage="frozen"} end,
    face=function(actor, candidate)
        stored[actor] = stored[actor] or candidate
        return stored[actor], not stored[actor] and "face_not_frozen" or nil
    end,
    early_face_source=function(id, kind)
        if kind == "appearance" then return complete_graph end
        return id == "preset:19" and other_graph or fixed_graph, nil, 1557655680
    end}
local Faces = require("WildsMakeoverProject.StaticFaces")
local Codec = require("WildsMakeoverProject.StaticFaceCodec")
local assembly = {mode=mode, seed=seed, api=api, json=json,
    plan={schema="wmp.static-plan.v1", seed=seed, face_sources={"preset:17"}, states={}}}
local faces = assert(Faces.prepare_faces(assembly))
local first = assert(faces:freeze("NPC101_00_004", false))
assert(first.source == "preset:17" and Codec.validate_donor(first.graph))
local frozen = api.face("NPC101_00_004")
local restored = assert(Faces.prepare_faces(assembly))
assert(restored:freeze("NPC101_00_004").source == first.source)
assert(api.face("NPC101_00_004") == frozen)
local donor = json.load_string((api.early_face_source("preset:17")))
local complete = json.load_string((api.early_face_source("preset:17", "appearance")))
local merged = Codec.merge(first.graph, complete, first.gender_identity)
assert(#Codec.encode(merged) > 48)

-- A personal source is captured from the process-start cache; a newer cache
-- graph must not change the session's first receipt when the source service is rebuilt.
assembly.plan.face_sources = {"local"}
assembly.previous_personal_faces = {}
assembly.previous_personal_faces["local"] = {state="female", graph=donor, observed_at=1796742000,
    gender_identity=first.gender_identity}
local personal = assert(Faces.prepare_faces(assembly))
assert(personal:freeze("NPC102_00_001", true).source == "local")
local captured = api.face("NPC102_00_001")
assembly.previous_personal_faces["local"].graph = json.load_string((api.early_face_source("preset:19")))
assert(Faces.prepare_faces(assembly)):freeze("NPC102_00_001", true)
assert(api.face("NPC102_00_001") == captured)
print("PASS frozen fixed/personal face selection and shipped donor graph merge/encoding")
''')

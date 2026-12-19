-- Called by BuildSKS126 with prior modules, candidate modules and the compatible helper project.
local here = assert(arg[0]:match("^(.*[\\/])") or "./")
local base, candidate, dependency = assert(arg[1]) .. "/", assert(arg[2]) .. "/", assert(arg[3]) .. "/"
local function read(path)
    local file = assert(io.open(path, "rb"))
    local data = assert(file:read("a"))
    file:close()
    return data
end
local function replace(s, from, to)
    local i, j = s:find(from, 1, true)
    assert(i, from)
    assert(not s:find(from, j+1, true), "ambiguous " .. from)
    return s:sub(1, i-1) .. to .. s:sub(j+1)
end
local E = assert(loadfile(dependency .. "src/SksLuaEdit.lua"))()
local mechanism = read(dependency .. "src/SksMechanisms.lua")
local patch = read(here .. "ScanNamesPatch.lua")
local M = assert(load(replace(mechanism, "\nreturn M", "\n"..patch.."\nreturn M"), "mechanisms"))()
local feature = M.features[#M.features]
local key = "ShapeKeySystem_Games.Wilds.Adapter"
assert(feature.id == "wilds_scan_names" and feature.after_patches and
       feature.requires[1] == "wilds_registered_actor_faces" and feature.modules[1] == key)
local function render(source, expected)
    local doc, plan = E.document(source), {}
    local function get(module) assert(module == key);return doc end
    local ok, reason = pcall(feature.patch, get, plan)
    assert(ok == expected, reason or "custom adapter matched")
    if not ok then
        assert(not next(plan), "partial edit on mismatch")
        return source
    end
    assert(#plan[key] == 3)
    local result = E.render(source, plan[key])
    assert(load(result, key, "t", {}))
    return result
end
local original = read(base .. key .. ".lua")
local changed = render(original, true)
-- Render the independent, post-preload storage change against the same adapter.
local pool = read(here .. "SignatureWorkspacePatch.lua")
local store = assert(load(replace(mechanism, "\nreturn M", "\n"..pool.."\nreturn M"), "storage"))()
local storage = store.features[#store.features]
assert(storage.id == "wilds_signature_workspace" and storage.requires[1] == "wilds_signature_addresses")
local function apply_storage(input, expect)
    local doc, plan = E.document(input), {}
    local ok, err = pcall(storage.patch, function(k) assert(k == key); return doc end, plan)
    assert(ok == expect, err or "unexpected storage change")
    if not ok then assert(not next(plan)); return input end
    return E.render(input, plan[key])
end
local complete = apply_storage(changed, true)
assert(apply_storage(complete, false) == complete)
for _, change in ipairs({
    {"if n >= 16", "if n > 16"},
    {"local sig = table.concat(parts,", "retain(parts); local sig = table.concat(parts,"},
    {"key = e.key", "key = e.key; observe(key)"},
    {"return e.sig", "return e.extra"},
    {"local e = root_addr and sig_cache[root_addr]", "local e = root_addr and sig_cache[root_addr]; retain(e)"},
}) do
    local custom = replace(changed, change[1], change[2])
    assert(apply_storage(custom, false) == custom)
end
assert(complete:gsub("%s+$", "") == read(candidate .. key .. ".lua"):gsub("%s+$", ""),
       "full build does not contain the independently checked scan patch")
assert(render(changed, false) == changed)
for _, change in ipairs({
    {'return ok and n or "?"', 'return ok and n or "changed"'},
    {'if root then actor, __wmp_owner', 'if root then on_rebuild(face); actor, __wmp_owner'},
    {'local parent = face:call("get_Parent")', 'local parent = custom_parent(face)'},
    {'return not npc_actor(face)', 'return not npc_actor(face, injected)'},
    {'return npc_actor(face) or "hunter"', 'local custom = npc_actor; return custom(face) or "hunter"'},
    {'local __wmp_actor, __wmp_root = __wmp_wilds.identify', 'local __wmp_actor, __wmp_root = other.identify'},
    {'function A.face_root(face)', 'local function npc_actor(face) return "custom" end; function A.face_root(face)'},
    {'root = __wmp_owner or root', 'root = root or __wmp_owner'},
}) do
    local custom = replace(original, change[1], change[2])
    assert(load(custom, key, "t", {}))
    assert(render(custom, false) == custom)
end
local format = replace(original, "local function npc_actor(face)", "local function npc_actor ( face ) -- unchanged")
render(format, true)
print("mechanism OK: rendered adapter, formatting, 8 custom fallbacks, idempotent refusal")
local function fixture(source)
    local parent_reads, object_reads, name_reads, next_address = 0,0,0,0
    local function address(self) return self.addr end
    local function call(self, k, t)
        if k == "get_Parent" then
            parent_reads = parent_reads + 1
            if self.bad_parent then error("stale parent") end
            return self.parent
        elseif k == "get_GameObject" then
            object_reads = object_reads + 1
            if self.bad_object then error("stale object") end
            if self.nested then
                local nested = self.nested
                self.nested = nil
                nested()
            end
            return self
        elseif k == "get_Name" then
            name_reads = name_reads + 1
            if self.bad_name then error("stale name") end
            return self.name
        elseif k == "getComponent(System.Type)" then
            if t == "app.CharacterEditRegionRoot" then return self.edit end
            if t == "app.CharacterEditRegion" then return self.part end
            if t == "via.render.Mesh" then return self.mesh end
            return nil
        elseif k == "get_Transform" or k == "getMesh" then return self
        elseif k == "get_ResourcePath" then return self.path
        elseif k == "get_Valid" then return true
        elseif k == "getPartsObject(System.UInt32)" then assert(t==935285574);return self.registered
        elseif k == "getRoot" then return self.owner
        elseif k == "get_Child" then return self.child
        elseif k == "get_Next" then return self.next
        elseif k == "get_BlendShapeChannelNum" then return self.channels
        end
        error(k)
    end
    local function node(name, parent)
        next_address = next_address + 1
        return {name=name, parent=parent, addr=next_address, call=call, get_address=address}
    end
    local env = setmetatable({sdk={typeof=function(n) return n end,
        find_type_definition=function(t)
            if t == "via.Transform" then
                return {get_method=function() return {call=function() return true end} end}
            end
        end,
        get_managed_singleton=function() return nil end}}, {__index=_G})
    env._G = env
    local function nothing() end
    local function empty() return {} end
    local function yes() return true end
    local actor = assert(loadfile(dependency .. "artifacts/sks-1.24-upstream/SksWildsActorParts.lua", "t", env))()
    local modules = {
        SksWildsActorParts=actor, FaceMirror={new=empty}, MotionScan={new=empty},
        Perf={reporter=nothing, clock=os.clock}, Guard={hold=nothing},
        SksCompanion={feature=nothing,register=nothing,park=nothing,allow_face=yes},
        SksMeshLayouts={begin=empty,group=nothing}, SksTargetChannelLayouts={register=nothing,plan=nothing},
        Names={match_part=function() return {1,2,3} end}, Util={fnv=function(s) return s end},
        Writer={MESH_TYPE="via.render.Mesh",M_CN={call=function(_,m) return m.channels end},
            M_CNAME={call=function(_,m,i) return m.name .. i end}}
    }
    env.require=function(n) return modules[n:match("([%w_]+)$")] or {} end
    local A = assert(load(source, key, "t", env))()
    local Scene = assert(loadfile(base .. "ShapeKeySystem_Core.Scene.lua", "t", env))()
    Scene.adapter=A
    local function stage(kind)
        for i=1,20 do
            local name=debug.getupvalue(A.gate,i)
            if name=="actor_scene_kind" then debug.setupvalue(A.gate,i,kind);return end
        end
        error("stage upvalue missing")
    end
    stage("stable")
    local root=node("Player_Replica_02")
    local face=node("Player_Face",root)
    local function measure(n)
        assert(A.primary_scene_face(face) and A.face_root(face)==root)
        parent_reads,object_reads,name_reads=0,0,0
        collectgarbage("collect")
        collectgarbage("stop")
        local before=collectgarbage("count")
        for i=1,n do
            assert(A.primary_scene_face(face))
            assert(A.face_root(face)==root)
        end
        local delta=collectgarbage("count")-before
        collectgarbage("restart")
        return {parents=parent_reads, objects=object_reads, names=name_reads, kb=delta}
    end
    local small,large=measure(100),measure(1000)
    local named=node("NPC101_00_003")
    local child=node("f",named)
    assert(not A.primary_scene_face(child) and A.face_root(child)==named and A.actor_of(child)=="nata")
    local private=node("private")
    local edited=node("Player_Face",root)
    private.edit,private.registered,edited.part,edited.owner=private,edited,edited,private
    assert(actor.registered_face(private,"erik")==edited)
    assert(not A.primary_scene_face(edited) and A.face_root(edited)==private and A.actor_of(edited)=="erik")
    private.registered=nil
    assert(A.primary_scene_face(edited) and A.face_root(edited)==root)
    local donor=node("ch00_500_0000",node("other"))
    donor.mesh=node("mesh")
    donor.mesh.path="Art/ch00_500_0000.mesh"
    assert(not A.primary_scene_face(donor) and A.face_root(donor)==donor.parent and A.actor_of(donor)=="alma")
    stage("playing")
    donor.name,donor.mesh.path="x","Art/ch00_505_0000.mesh"
    assert(not A.primary_scene_face(donor) and A.actor_of(donor)=="gemma")
    stage("stable")
    assert(A.primary_scene_face(donor))
    assert(A.face_root(node("missing"))==nil)
    local lost=node("Player_Face",root)
    lost.bad_parent=true
    assert(not pcall(A.face_root,lost))
    lost.bad_parent=nil
    assert(A.face_root(lost)==root)
    local broken=node("ch00_500_0000",node("NPC101_00_003"))
    broken.bad_name,broken.parent.bad_object=true,true
    assert(A.primary_scene_face(broken) and A.face_root(broken)==broken.parent)
    broken.parent.bad_object=nil
    assert(not A.primary_scene_face(broken))
    local reassigned=node("Player_Face",root)
    assert(A.primary_scene_face(reassigned))
    reassigned.parent=named
    assert(A.face_root(reassigned)==named)
    local inner
    root.nested=function() inner=A.face_root(child) end
    assert(A.face_root(face)==root and inner==named)

    -- Real transformed Scene.scan: missing channels, replaced child, parent
    -- change, stale read, then a live mesh. Never bypass the author's retry.
    local function equipment(parent,channels)
        local part=node("ch03_012_0002",parent)
        part.mesh=node("channel")
        part.mesh.channels=channels
        parent.child=part
        return part.mesh
    end
    local opts={faces={face},index={}}
    local function scan(parent, mesh)
        local r=Scene.scan(opts)
        assert(#r.rigs==1 and r.rigs[1].parent==parent and r.rigs[1].face==face)
        assert(#r.rigs[1].targets==1 and r.rigs[1].targets[1].mesh==mesh)
        assert(r.rigs[1].targets[1].count==3 and r.skipped==0)
    end
    equipment(root,0)
    assert(#Scene.scan(opts).rigs==0)
    assert(Scene.scan(opts).skipped==1)
    scan(root,equipment(root,3))
    local rebuilt=node("Player_Replica_02")
    face.parent=rebuilt
    local fresh=equipment(rebuilt,3)
    face.bad_parent=true
    assert(not pcall(Scene.scan,opts))
    face.bad_parent=nil
    scan(rebuilt,fresh)
    scan(rebuilt,equipment(rebuilt,3))
    return small,large
end
local a,b=fixture(original)
local c,d=fixture(changed)
local function compare(n,old,new)
    assert(old.parents==3*n and new.parents==2*n)
    assert(old.names==4*n and old.objects==4*n and new.names==old.names and new.objects==old.objects)
    assert(old.kb>new.kb and (old.kb-new.kb)>n*0.2)
    print(("samples=%d parent=%d->%d object=%d name=%d stopped_gc_KiB=%.3f->%.3f")
        :format(n,old.parents,new.parents,old.objects,old.names,old.kb,new.kb))
end
compare(100,a,c)
compare(1000,b,d)
print("actor identity, registration/withdrawal, cinematic, error propagation, nesting and Scene.scan rebuild OK")

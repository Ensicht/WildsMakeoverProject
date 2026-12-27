-- ShapeKeySystem consumes ownership flags only during its synchronous rebuild.
-- Sharing is local to this call and never indexes a table using an actor address.
do
    local function masks(get,plan)
        local k,m=names.api,names.sculpt
        local a,s=get(k),get(m)
        local f=assert(a:func("local function rebuild_sculpt("))
        local r=assert(s:func("function S.rebuild("))
        assert(not s.occurrences.__wmp_mask_reader and not a.occurrences.__wmp_mask_reader)
        find(a,'local Sculpt = require("ShapeKeySystem_Core.Sculpt")',{})
        find(a,'Sculpt.rebuild(C.instances or C.parts, owned, function(part_id) return sculpt_presets_of(part_id, manual) end)',{},f)
        find(s,'function S.rebuild(parts, owned, presets_of)',{})
        -- Check the two local declarations and each use including the
        -- copy-parts helper. Fall back on any unrecognized access.
        local tokens=s.tokens
        local function word(i) return tokens[i] and tokens[i].value end
        local n,rows,readers=0,0,0
        for _,i in ipairs(s.occurrences.own or {}) do
            if word(i-1)=="local" and word(i+1)=="=" and word(i+2)=="owned" then n=n+1
            elseif word(i+1)=="[" then
                local j=i+2
                while j<=i+6 and word(j)~="]" do j=j+1 end
                assert(word(j)=="]" and word(j+1)~="=")
                readers=readers+1
            elseif word(i-1)=="(" and word(i+1)==")" and
                (word(i-2)=="type" or word(i-2)=="getmetatable") then
            else
                assert((word(i-1)=="," and word(i+1)=="," and word(i+2)=="by_name"))
            end
        end
        for _,i in ipairs(s.occurrences.owned or {}) do
            if word(i-1)=="=" and word(i-2)=="own" then
                assert(word(i+1)=="[" and word(i+2)=="part" and word(i+3)=="." and word(i+4)=="mesh" and word(i+5)=="]" and word(i+6)=="or")
                rows=rows+1
            elseif word(i-1)~="." and word(i+1)~="=" then
                assert(word(i-1)=="," and word(i+1)=="," and word(i+2)=="presets_of")
            end
        end
        assert(n==2 and rows==2 and readers>=2)
        local body=find(a,[=[
    local owned = {}
    for _, r in ipairs(C.rigs) do
        for _, t in ipairs(r.targets) do
            local o = owned[t.mesh] or {}
            for k = 1, t.count do o[t.idxs[k]] = true end
            owned[t.mesh] = o
        end
    end
]=],{},f)
        add(plan,k,a,"replace",body,[=[
    local owned = {}
    -- A target layout already shares its dense index vector within this
    -- scan. Share only its read-only mask, never an actor, mesh or weight.
    local masks = C.rigs[2] and Sculpt.__wmp_mask_reader
        and Sculpt.rebuild == Sculpt.__wmp_mask_reader and {}
    for _, r in ipairs(C.rigs) do
        for _, t in ipairs(r.targets) do
            local prior = owned[t.mesh]
            local indices, n = t.idxs, t.count
            local share = masks and not prior and type(indices)=="table"
                and rawlen(indices)==n and getmetatable(indices)==nil
            local dst = share and masks[indices]
            if not dst then
                dst = {}
                -- Multiple targets can address the same mesh. Detach and
                -- take the union without affecting any of the other meshes.
                if prior then for i in pairs(prior) do dst[i]=true end end
                for k=1,n do dst[indices[k]]=true end
                if share then masks[indices]=dst end
            end
            owned[t.mesh]=dst
        end
    end
]=],{})
        local next_fn=assert(s:func("function S.zero_all("))
        assert(r.last<next_fn.first)
        add(plan,m,s,"before",next_fn.header,"S.__wmp_mask_reader=S.rebuild",{})
    end
    M.features[#M.features+1]={id="sculpt_owner_masks",after_patches=true,
        requires={"rig_refresh_scratch","sculpt_copy_rows"},modules={names.sculpt,names.api},patch=masks}
end

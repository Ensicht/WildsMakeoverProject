-- Reuse capacity, never pose values, after a scene scan resets a private outfit rig.
do
    local function apply(get, plan)
        local key, v = names.api, {}
        local doc = get(key)
        local scene = get(names.scene)
        local run = doc:func("local function refresh_rig_params(")
        assert(not doc.occurrences.__wmp_recycle_work)
        find(scene, "W = {}, V = {}", {})
        find(scene, "__wmp_sks_pose = __wmp_sks_outfit_plan and {} or nil", {})
        local accepted=find(doc,[=[
            if @old and @old.params_key == @params and @old.psig == @rig.psig and @old.primary == @rig.primary then
                @rig.params, @rig.dict_params, @rig.n_bound = @old.params, @old.dict_params, @old.n_bound
            else
        ]=],v,run)
        local assigned=find(doc,"@rig.params, @rig.dict_params, @rig.n_bound = @old.params, @old.dict_params, @old.n_bound",v,accepted)
        add(plan,key,doc,"before",run.header,[=[
local __wmp_recycle_work
do
    local function ordinary(row)
        return type(row)=="table" and getmetatable(row)==nil
    end
    local function empty(row)
        for k in next,row do row[k]=nil end
    end
    __wmp_recycle_work=function(r,o)
        -- This runs only after the existing lookup accepted the previous parameter binding.
        if r==o or r.primary~=false or o.primary~=false or not rawequal(r.parent,o.parent)
            or not rawequal(r.face,o.face) or not r.__wmp_actor_root
            or r.__wmp_actor_root~=o.__wmp_actor_root then return end
        local w,v,p=o.W,o.V,o.__wmp_sks_pose
        local nw,nv,np=r.W,r.V,r.__wmp_sks_pose
        if not ordinary(w) or not ordinary(v) or not ordinary(nw) or not ordinary(nv)
            or next(nw) or next(nv) or w==v or w==p or v==p then return end
        if (p~=nil or np~=nil) and (not ordinary(p) or not ordinary(np) or next(np)) then return end
        local count=rawlen(w)
        if count==0 or rawlen(v)~=count then return end
        for i=count,1,-1 do w[i],v[i]=nil,nil end
        if next(w) then empty(w) end
        if next(v) then empty(v) end
        if p then empty(p) end
        o.W,o.V,o.__wmp_sks_pose=nw,nv,np
        r.W,r.V,r.__wmp_sks_pose=w,v,p
    end
end
]=],v)
        add(plan,key,doc,"after",assigned,"__wmp_recycle_work(@rig, @old)",v)
    end
    M.features[#M.features+1]={id="rebuild_workspace",modules={names.api},after_patches=true,
        requires={"actor_signature_buffer","same_scene_actor_retirement"},patch=apply}
end
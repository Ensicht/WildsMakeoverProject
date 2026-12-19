do
    local function patch(get,plan)
        local name=names.api
        local a=get(name)
        local hold=names.hold
        local h=get(hold)
        local update=member(h,"update",{})
        find(h,'local __wmp_bound = setmetatable({}, {__mode="kv"})',{})
        find(h,'__wmp_bound[e]=face',{})
        find(h,'local faces = {}',{})
        find(h,'if not __wmp_pose_batch.reapply(e) then',{})
        local wr=a:func("local function update_hold(")
        local call=find(a,"consume(SKS.adapter, faces, targets)",{},wr)
        local last=find(a,"local ok,err=pcall(FaceHold.reapply)",{})
        find(a,'ActorView.distance, ActorView.offscreen = cfg.npc_distance, cfg.npc_offscreen_pause',{})
        find(a,'if __wmp_sks.allow_rig(rig) and __wmp_sks_view.allow_hold(rig) then',{},wr)
        find(a,'local actor_now = 0',{})
        add(plan,hold,h,"before",update.header,[=[
do
-- Only remote faces in stable gameplay. Keep animation, signals, morph weights,
-- neutral capture, retirement and ownership live. Never park an NPC or preview.
local function make_window(sdk, pairs_by_address, anchors)
    local coeff,marked = {},{}
    local function finite(x) return type(x)=="number" and math.abs(x)<math.huge end
    local function side(out,a,b,c,d,sign)
        local x,y,z,w=a.w+sign*a.x,b.w+sign*b.x,c.w+sign*c.x,d.w+sign*d.x
        local norm=math.sqrt(x*x+y*y+z*z)
        if not (finite(norm) and norm>0 and finite(w)) then return false end
        out[1],out[2],out[3],out[4]=x/norm,y/norm,z/norm,w/norm
        return true
    end
    local left,right={},{}
    local function prepare()
        local cam=sdk.get_primary_camera()
        if not cam then return end
        local view=cam:call("get_ViewMatrix()")
        local proj=cam:call("get_ProjectionMatrix()")
        if not view or not proj then return end
        local matrix=proj*view
        local a,b,c,d=matrix[0],matrix[1],matrix[2],matrix[3]
        local norm=math.sqrt(a.w*a.w+b.w*b.w+c.w*c.w)
        if not finite(norm) or norm<1e-6 or not finite(d.w) then return end
        if not side(left,a,b,c,d,-1) or not side(right,a,b,c,d,1) then return end
        coeff[1],coeff[2],coeff[3],coeff[4]=a.w/norm,b.w/norm,c.w/norm,d.w/norm
        return true
    end
    local function distance(p,x,y,z)
        return p[1]*x+p[2]*y+p[3]*z+p[4]
    end
    local camera_ready
    local function outside(item)
        -- Avoid matrix calls when only NPCs and the local hunter are active.
        if camera_ready == nil then camera_ready = prepare() or false end
        if not camera_ready then return end
        -- Current facial joint at the motion or final pose. No cached camera,
        -- projected position, saved actor pointer, distance or facing heuristic.
        local point=item.joint:call("get_Position")
        if not point then return end
        local x,y,z=point.x,point.y,point.z
        if not (finite(x) and finite(y) and finite(z)) then return end
        -- Keep a two-head-radius border around the original WMP head volume.
        local pad=0.90
        local depth=distance(coeff,x,y,z)
        if not finite(depth) then return end
        if depth < -pad then return true end
        if depth <= pad then return end
        local a,b=distance(left,x,y,z),distance(right,x,y,z)
        return finite(a) and finite(b) and (a < -pad or b < -pad)
    end
    local function considers(e,rig,key,check)
        if not e or not e.__wmp_wilds or e.phase~="hold" or e.target_sig~=""
            or e.targets or e.tpose or e.layers or e.rates or e.resume
            or not rawequal(anchors[e],rig.face) then return end
        local snapshot=e.__wmp_animated_pose_batch
        local src=snapshot and snapshot.source
        if not src or snapshot.target or src.joints~=e.joints or not src.animated
            or not e.joints or not e.joints[1] or e.__wmp_witness~=e.joints
            or not rawequal(e.__wmp_first,e.joints[1].joint) then return end
        if rig.primary~=false or rig.actor or rig.__wmp_sks_retired or (rig.__wmp_actor_root and
            (not rig.parent or rig.parent:get_address()~=rig.__wmp_actor_root)) then return end
        if type(rig.label)~="string" or not rig.label:match("^Player_Replica_%d+$")
            or check(rig)~=true or key<=0 then return end
        return outside(e.joints[1])
    end
    local frame=0
    local function due(e,late)
        if late then return e.__wmp_deferred end
        return e.__wmp_previous or not e.__wmp_after or frame>=e.__wmp_after
    end
    local function possibly_due(late)
        for _,e in pairs(pairs_by_address) do
            if due(e,late) then return true end
        end
    end
    local function scan(rigs,check,late)
        camera_ready=nil
        for i=1,#rigs do
            local rig=rigs[i]
            local key=rig.face and rig.face:get_address()
            if key and pairs_by_address[key] then
                local entry=pairs_by_address[key]
                if marked[entry]~=nil then
                    marked[entry]=false
                elseif not rig.primary and due(entry,late) then
                    marked[entry]=considers(entry,rig,key,check) or false
                else
                    marked[entry]=false
                end
            end
        end
        return true
    end
    return function(rigs,stable,check,late)
        for entry in pairs(marked) do marked[entry]=nil end
        local ok,valid
        if not late then frame=frame+1 end
        if stable and type(check)=="function" and possibly_due(late) then ok,valid=pcall(scan,rigs,check,late) end
        for _,e in pairs(pairs_by_address) do
            local key=ok and valid and marked[e]==true or false
            if late then
                -- Reopen on this very frame if the camera turned after UpdateMotion.
                e.__wmp_late=key and e.__wmp_deferred or nil
                e.__wmp_outside=nil
                if not stable then e.__wmp_previous,e.__wmp_after=nil,nil end
            else
                -- Only slow admission to the saving. A deferred face always gets
                -- two fresh checks before a write can be skipped, even on turns.
                if key or not stable then e.__wmp_after=nil
                elseif due(e,false) then e.__wmp_after=frame+4 end
                e.__wmp_outside=key and e.__wmp_previous or nil
                e.__wmp_previous=key or nil
                e.__wmp_deferred,e.__wmp_late=nil,nil
            end
        end
        for entry in pairs(marked) do marked[entry]=nil end
    end
end

    local watch = make_window(sdk, faces, __wmp_bound)
    local active
    function H.__wmp_defer(rigs,stable,late)
        if not (stable or active) then return end
        local gate = rawget(_G,"__WMP_SksCompatibility_v1")
        local check = gate and type(gate)=="table" and gate.can_queue_player_weights
        watch(rigs,stable,check,late)
        active = stable or nil
    end
end
]=],{})
        local function call_at(place,last)
            add(plan,name,a,"before",place,[=[
if FaceHold.__wmp_defer then
    local permitted=cfg.performance_mode and cfg.npc_offscreen_pause and C.last_gate=="stable"
        and not (C.menu or C.menu_event or C.preview_open or C.preview_profile or C.edit_mode
            or C.cs_scene_search or Scene.override or state.debug.hold_audit)
        and SKS.adapter and SKS.adapter.id=="mhwilds" and __wmp_sks.feature("streaming_cleanup")
    FaceHold.__wmp_defer(C.rigs,permitted,]=]..tostring(last)..")\nend\n",{})
        end
        call_at(call,false)
        call_at(last,true)
    end
    M.features[#M.features+1]={id="remote_pose_visibility",after_patches=true,
       modules={names.api,names.hold},requires={"compact_neutral_capture","same_scene_actor_retirement","native_expression_policy"},patch=patch}
end

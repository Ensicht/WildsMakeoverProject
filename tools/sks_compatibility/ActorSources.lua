-- Only the actor tick owns this copy. The setup, outfit and gain paths need fresh tables.
do
    local function snapshot(get,plan)
        local api=get(names.api)
        local actors=get(names.actors)
        local expr=get(core.."Expression")
        assert(not api.occurrences.__wmp_actor_source_snapshot)
        local make=api:func("local function source_switches()")
        local source=find(api,[[
return { bones=Profile.signals.has_bone==true, shape=cfg.expression_shape_enabled~=false,
         bone=cfg.expression_bone_enabled~=false }
]],{},make)
        assert(source.first==make.first and source.last==make.last,"different source switches")
        find(api,'local ActorInstances=require("ShapeKeySystem_Core.ActorInstances")',{})
        find(api,'local Profile=require("ShapeKeySystem_Core.Profile")',{})
        find(api,'local X=require("ShapeKeySystem_Core.Expression")',{})
        local fn=api:func("local function tick()")
        local opts=find(api,"local actor_opts={tuning=function() return fallback_tuning() end,",{})
        assert(make.finish<opts.first and opts.last<fn.first and #api.occurrences.actor_opts==2)
        local block=find(api,[[
local o=actor_opts
o.enabled,o.cutscene_drive,o.profile=cfg.enabled and actors_ready,cfg.cutscene_drive,cfg.profile
o.expression_enabled,o.expression_interval=cfg.expression_enabled,eff("actor_expression_interval")
o.sources=source_switches()
o.inv_full,o.clamp,o.epsilon=C.inv_full,cfg.clamp,eff("write_epsilon")
ActorView.distance,ActorView.offscreen=cfg.npc_distance,cfg.npc_offscreen_pause
actor_now=clock()
o.paused=(C.last_gate=="stable" and not C.menu and not C.preview_open) and actor_paused or nil
]],{},fn)
        local use=find(api,"o.sources=source_switches()",{},fn)
        local call=find(api,"ActorInstances.tick(f,o,state.runtime)",{},fn,true)
            or find(api,"ActorInstances.tick(f,o)",{},fn)
        assert(block.last+1==call.first and #api.occurrences.sources==1,"unexpected options consumer")
        -- Demand the two read-only consumers. A new source field access belongs to SKS.
        local n=0
        for _,pos in ipairs(actors.occurrences.sources or {}) do
            if actors.tokens[pos-1].value=="." then n=n+1 end
        end
        assert(n==2,"changed actor sources")
        find(actors,"X.channel_gains(prog,e,eyes.sets,options.sources or {},gains,scales)",{})
        find(actors,"sel=sel,sources=options.sources})",{})
        local gains=expr:func("function X.channel_gains(prog,e,sets,sw,gains,scales)")
        local split=expr:func("function X.source_gains(e,sw,out,scales)")
        find(expr,"X.source_gains(e,sw,group_out,scales)",{},gains)
        find(expr,"if not sw.bones then",{},split)
        find(expr,"if sw.shape==false then shape=0 end",{},split)
        find(expr,"local bone=sw.bone==false and 0 or",{},split)
        local function uses(f,want)
            local count=0
            for _,pos in ipairs(expr.occurrences.sw) do
                if pos>=f.first and pos<=f.last then count=count+1 end
            end
            assert(count==want,"source consumer changed")
        end
        uses(gains,1)
        uses(split,3)
        add(plan,names.api,api,"before",fn.header,[=[
local __wmp_actor_source_snapshot
do
    local dispatch, gains, split = ActorInstances.tick, X.channel_gains, X.source_gains
    local last
    __wmp_actor_source_snapshot = function(current)
        if not dispatch or dispatch ~= ActorInstances.tick or not gains or gains ~= X.channel_gains
                or not split or split ~= X.source_gains then
            last = nil
            return source_switches()
        end
        local bones, shape, bone = Profile.signals.has_bone == true,
            cfg.expression_shape_enabled ~= false, cfg.expression_bone_enabled ~= false
        if last and rawequal(current,last) and getmetatable(last)==nil and
                last.bones==bones and last.shape==shape and last.bone==bone then
            local n=0
            for _ in next,last do n=n+1 end
            if n==3 then return last end
        end
        last={bones=bones,shape=shape,bone=bone}
        return last
    end
end
]=],{})
        add(plan,names.api,api,"replace",use,"o.sources=__wmp_actor_source_snapshot(o.sources)",{})
    end
    M.features[#M.features+1]={id="actor_source_snapshot",modules={names.api},
        after_patches=true,patch=snapshot}
end

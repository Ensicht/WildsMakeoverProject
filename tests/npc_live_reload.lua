-- Run from the repository root: lua54 tests/npc_live_reload.lua
table.insert(package.searchers,1,function(name)
    local path=name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/"..path:gsub("%.","/")..".lua")) end
end)
local Reload = arg[1] and assert(loadfile(arg[1]))() or require("WildsMakeoverProject.NpcLiveReload")
local nata, early, alma = "NPC101_00_004", "NPC101_00_003", "NPC102_00_001"
local function count(value)
    local result = 0
    for _ in pairs(value) do result = result + 1 end
    return result
end
local function fixture(ids)
    local env = {time=0, available=true, requests={}, checks={}, invalidations={}, wakes=0}
    local driver = {assembly={mode="static"},service={policy={}},native={}}
    function driver.service.policy:invalidate_npcs(targets)
        env.invalidations[#env.invalidations+1] = targets
    end
    function driver:reload(id)
        env.requests[#env.requests+1] = id
        if env.request then return env.request(id) end
        return true, {id=id, serial=#env.requests}
    end
    function driver.native:reload_status(id, token)
        env.checks[#env.checks+1] = {id=id,token=token}
        if env.check then return env.check(id,token) end
        return true
    end
    local reload = Reload.new({driver=driver,reader={ordered_ids=ids or {early,nata,alma}},
        now=function() return env.time end, ready=function()
            if env.ready then return env.ready() end
            return env.available
        end,
        complete=function(...)
            env.completions=(env.completions or 0)+1
            if env.complete then return env.complete(...) end
            return "ready"
        end,
        wake=function() env.wakes=env.wakes+1 end})
    env.reload = reload
    return env, reload
end

do
    local env, reload = fixture({nata,alma})
    local outfit = "ch03_035_0012"
    reload.variant_outfits = function(id) if id==alma then return {[outfit]={Color="White"}} end end
    reload.driver.native.variant_target = function(_,id,outfits)
        assert(id==alma and outfits[outfit])
        return true,{actor="actor",input="original",outfit=outfit,variant_only=true}
    end
    env.complete=function(id,token,revision)
        assert(id==alma and token.variant_only and token.input=="original")
        if revision==1 then
            reload:configure({variants={[alma]={[outfit]=true}}})
            return "pending","older selection"
        end
        return "ready"
    end
    assert(reload:configure({variants={[alma]={[outfit]=true}}}))
    assert(reload:work() and reload.variant_rows[alma].status=="queued" and reload.variant_rows[alma].revision==2)
    assert(not reload:work() and reload.variant_rows[alma].status=="applied")
    assert(#env.requests==0 and #env.invalidations==0 and not reload:owns(alma))
    reload.driver.generation=1
    local adopted={info={npc_id=alma,context=true,input_event=true,accept_field="_VisualSetting",key="owner",
        actor_key="actor",generation=1},root_key="original",outfit=outfit,hide_native_face=true}
    reload:observe(adopted)
    local job=assert(reload.variant_jobs[alma],"newly adopted outfit did not queue its saved AVM choice")
    reload:observe(adopted)
    assert(reload.variant_jobs[alma]==job,"the same native appearance queued its variant twice")
    reload:scene()
    assert(not reload:work() and reload.variant_rows[alma].status=="scene_changed")
    reload:configure({variants={[nata]={[outfit]=true}}})
    assert(reload.variant_jobs[early] and reload.variant_jobs[nata],"variant changes skipped the early Nata identity")
end

do
    local env, reload = fixture({alma})
    local outfit = "ch03_035_0012"
    local resolved = 0
    reload.driver.native.variant_target = function()
        resolved = resolved+1
        return true,{actor="actor",input="same-input",outfit=outfit,variant_only=true}
    end
    env.complete=function(id,token,revision,submitted)
        assert(id==alma and token.variant_only)
        if revision==1 then
            if submitted then return "failed","scene_changed" end
            return "pending","queued"
        end
        assert(revision==2 and not submitted and token.input=="same-input")
        return "ready"
    end
    reload:configure({variants={[alma]={[outfit]=true}}})
    assert(reload:work())
    env.time=0.2
    assert(reload:work() and reload.variant_jobs[alma].revision==2,
        "backend scene invalidation cancelled a still-current natural appearance")
    env.time=0.4
    assert(not reload:work() and resolved==2 and reload.variant_rows[alma].status=="applied")
    assert(#env.requests==0 and #env.invalidations==0)
end

-- Input acceptance is not proof that the displayed model has finished rebuilding.
do
    local env, reload = fixture({nata})
    local pending = true
    env.check = function() return not pending, "reload_pending" end
    assert(reload:configure({outfits={[nata]=true}}))
    assert(reload.rows[nata].status == "queued" and #env.requests == 0)
    assert(reload:work() and reload.rows[nata].status == "accepted")
    assert(#env.requests == 1 and #env.checks == 0)
    env.time = 0.1
    assert(reload:work() and reload.rows[nata].status == "accepted")
    pending,env.time = false,0.2
    assert(not reload:work() and reload.rows[nata].status == "applied")
    assert(#env.requests == 1 and #env.checks == 2,"accepted input was submitted again")
end

-- A personal rule queues its two Nata identities, leaving Alma unchanged.
do
    local ids={"NPC111_00_001","NPC111_00_002","NPC111_00_003",alma}
    local env,reload=fixture(ids)
    env.request=function(id)
        if id~=alma then return false,nil,"npc_not_loaded" end
        return true,{id=id}
    end
    reload:configure({outfits=true})
    setmetatable(reload.jobs,{__pairs=function(t)
        local index=0
        return function()
            repeat index=index+1 until not ids[index] or rawget(t,ids[index])
            if ids[index] then return ids[index],rawget(t,ids[index]) end
        end
    end})
    reload:work()
    assert(#env.requests==4 and reload.rows[alma].status=="accepted",
        "unloaded NPCs delayed the loaded actor across update frames")
end

do
    local env,reload=fixture({nata})
    env.request=function() return true,{id=nata,unchanged=true} end
    env.check=function() return false,"model_pending" end
    reload:configure({outfits=true});reload:work();env.time=0.1;reload:work()
    assert(not env.completions and reload.rows[nata].status=="accepted")
    env.check=function() return true end
    env.time=0.2;reload:work()
    assert(not env.completions and reload.rows[nata].status=="applied" and reload.rows[nata].reason=="native_unmodified")
end

do
    local env,reload=fixture({nata})
    env.request=function() return true,{id=nata,unchanged=true,needs_restore=true} end
    env.complete=function() return "failed","restore_baseline_unavailable" end
    reload:configure({outfits=true});reload:work();env.time=0.1;reload:work()
    assert(reload.rows[nata].status=="failed" and env.completions==1,
        "previously modified actor bypassed its skeleton restoration")
end

do
    local env, reload = fixture()
    assert(reload:configure({outfits={[nata]=true}}))
    assert(count(reload.jobs) == 2 and reload.jobs[early] and reload.jobs[nata] and not reload.jobs[alma])
    assert(reload:owns(early) and reload:owns(nata) and not reload:owns(alma))
    assert(#env.invalidations == 1 and count(env.invalidations[1]) == 1 and env.invalidations[1][nata])
    local first = reload.jobs[nata]
    env.time = 2
    reload:configure({faces={[nata]=true}})
    assert(reload.jobs[nata] ~= first and reload.jobs[nata].revision == 2)
    assert(reload.jobs[nata].deadline == nil and reload.jobs[early].revision == 2)
    assert(reload.overrides[nata].outfit and reload.overrides[nata].face)
    assert(#env.invalidations == 1,"face-only save invalidated outfit choices")
    reload:configure({faces={[alma]=true}})
    assert(count(reload.jobs) == 3 and reload.jobs[nata].revision == 2 and reload.jobs[alma].revision == 3)
    assert(reload.overrides[alma].face and not reload:outfit_changed(alma))
    assert(env.wakes == 3)
end

-- No-op and face-only edits do not call the outfit invalidation API.
do
    local env, reload = fixture({alma})
    assert(not reload:configure({}) and reload.revision == 0 and env.wakes == 0)
    reload:configure({faces={[alma]=true}})
    assert(#env.invalidations == 0,"face-only save invalidated outfit choices")
    assert(reload:work() and reload.rows[alma].status == "accepted")
end

-- The leg controller belongs to the normal actor lifetime. Once the backend
-- hands it back, neither a second equipment change nor a cancellation is due.
do
    local e,r=fixture({alma})
    local cancelled=0
    r.cancel=function() cancelled=cancelled+1 end
    e.complete=function(_,_,_,started)
        if not started then return "pending","waiting_for_bone_stage" end
        return "deferred","native_motion_root_only"
    end
    r:configure({outfits=true})
    r:work(); e.time=0.1; assert(r:work())
    e.time=0.25; assert(not r:work())
    assert(r.rows[alma].status=="deferred" and r.rows[alma].model_ready)
    assert(r.rows[alma].reason=="native_motion_root_only" and cancelled==0)
    e.time=17; assert(not r:work() and e.completions==2 and #e.requests==1)
end

-- A cold login can wait for the catalogue, a fade, and another actor in sequence.
-- Time spent waiting for the first usable query does not count as a busy backend.
for _, kind in ipairs({"source", "published", "prepared", "observed", "variant"}) do
    local env, reload = fixture({alma})
    local info = {npc_id=alma, context=true, input_event=true, accept_field="_VisualSetting",
        key="owner", actor_key="actor", generation=7}
    local body = "ch03_007_0002"
    env.available = false
    if kind == "source" then reload:configure({outfits=true})
    elseif kind == "published" then reload:queue_publication({[alma]=true})
    elseif kind == "prepared" then reload:queue_prepared(info, "input", false, "baseline_pending")
    elseif kind == "observed" then
        reload.driver.generation=7
        assert(reload:observe({info=info,root_key="input",outfit=body}))
    else
        reload:queue_variant(alma,{[body]=true})
        function reload.driver.native:variant_target(id, bodies)
            assert(id == alma and bodies[body])
            return true, {variant_only=true, outfit=body, input="input"}
        end
    end
    local job = assert(reload.jobs[alma] or reload.variant_jobs[alma])
    for _, seconds in ipairs({0, 1, 15, 19}) do
        env.time = seconds
        assert(reload:work() and not job.deadline and #env.checks == 0 and #env.requests == 0, kind)
    end
    env.time, env.available = 20, true
    reload:work()
    assert(job.deadline == 35)
    env.time = 20.2
    assert(not reload:work())
    assert((reload.rows[alma] or reload.variant_rows[alma]).status == "applied", kind)
    assert(#env.requests == ((kind == "observed" or kind == "variant") and 0 or 1))
    assert(env.completions == 1 and #env.checks == 1)
end

do
    local env, reload = fixture({alma})
    env.ready = function() return false, "driver_faulted" end
    reload:configure({outfits=true, variants={[alma]={ch03_007_0002=true}}})
    assert(not reload:work() and #env.requests == 0)
    assert(reload.rows[alma].reason == "driver_faulted" and reload.variant_rows[alma].reason == "driver_faulted")
end

do
    local env, reload = fixture({alma})
    env.available = false
    reload:configure({outfits=true, variants={[alma]={ch03_007_0002=true}}})
    assert(reload:work())
    env.time = 20
    reload:scene()
    env.available = true
    assert(not reload:work() and #env.requests == 0)
    assert(reload.rows[alma].status == "scene_changed" and reload.variant_rows[alma].status == "scene_changed")
end

do
    local env, reload = fixture({alma})
    env.available = false
    reload:configure({outfits=true})
    reload:work()
    env.time = 24
    reload:configure({faces=true})
    env.available = true
    assert(reload:work() and #env.requests == 1 and reload.jobs[alma].deadline == 39)
    env.time = 24.2
    assert(not reload:work() and reload.rows[alma].revision == 2 and env.completions == 1)
end

-- Start the budget on the first busy response. Later retries never renew it.
do
    local env, reload = fixture({nata})
    env.available = false
    reload:configure({outfits=true})
    assert(reload:work() and #env.requests == 0)
    reload:work()
    assert(#env.requests == 0)
    env.time,env.available = 0.1,true
    env.request = function() return false,nil,"npc_busy" end
    assert(reload:work() and #env.requests == 1)
    reload:work()
    assert(#env.requests == 1,"busy target retried before its due time")
    env.time = 15
    assert(reload:work() and #env.requests == 2)
    env.time = 15.1
    assert(not reload:work() and reload.rows[nata].status == "deferred")
    assert(reload.rows[nata].reason == "npc_busy")
end
do
    local env, reload = fixture({alma})
    env.check = function() return false,"mesh_pending" end
    reload:configure({faces=true})
    reload:work()
    env.time = 0.1
    assert(reload:work())
    env.time = 15
    assert(not reload:work() and reload.rows[alma].status == "deferred")
    assert(reload.rows[alma].reason == "mesh_pending" and #env.requests == 1)
end

-- Scene departure cancels instance requests while retaining edited static rules.
do
    local _, reload = fixture()
    reload:configure({outfits={[nata]=true},faces={[alma]=true}})
    reload:work()
    reload:scene()
    assert(not next(reload.jobs) and not reload:work())
    assert(reload:owns(nata) and reload:owns(early) and reload:owns(alma))
    assert(reload:outfit_changed(nata) and not reload:outfit_changed(alma))
    assert(reload.rows[nata].status == "scene_changed" and reload.rows[alma].status == "scene_changed")
    assert(not reload:report().pending and reload:report().static_overrides == reload.overrides)
end

-- New saves replace outstanding tokens, and the latest revision owns completion.
do
    local env, reload = fixture({nata})
    reload:configure({outfits=true})
    reload:work()
    local old = reload.jobs[nata].token
    env.time = 0.02
    reload:configure({outfits=true})
    assert(reload.jobs[nata].revision == 2 and not reload.jobs[nata].token)
    reload:work()
    assert(reload.rows[nata].status == "accepted" and reload.rows[nata].revision == 2)
    assert(reload.jobs[nata].token ~= old and #env.requests == 2)
    env.time = 0.2
    assert(not reload:work() and reload.rows[nata].status == "applied" and reload.rows[nata].revision == 2)
end

-- Native callbacks may re-enter configuration. Old returns must not overwrite it.
do
    local env, reload = fixture({nata})
    local first = true
    env.request = function(id)
        if first then first=false; reload:configure({faces={[id]=true}}) end
        return true,{id=id}
    end
    reload:configure({outfits=true})
    reload:work()
    assert(reload.rows[nata].status == "queued" and reload.rows[nata].revision == 2,
        "old native acceptance overwrote a newer save")
    assert(reload.jobs[nata].revision == 2 and not reload.jobs[nata].token)
    env.time = 0.1
    reload:work()
    assert(reload.rows[nata].status == "accepted" and reload.rows[nata].revision == 2)
    env.check = function(id)
        reload:configure({faces={[id]=true}})
        return true
    end
    env.time = 0.2
    reload:work()
    assert(reload.rows[nata].status == "queued" and reload.rows[nata].revision == 3,
        "old completion overwrote a newer save")
    assert(reload.jobs[nata].revision == 3)
end

-- Readiness itself can pump engine callbacks; do not submit a superseded job.
do
    local env, reload = fixture({alma})
    local first = true
    env.ready = function()
        if first then first=false; reload:configure({faces={[alma]=true}}) end
        return true
    end
    reload:configure({faces=true})
    reload:work()
    assert(#env.requests == 0 and reload.rows[alma].revision == 2 and reload.rows[alma].status == "queued")
end

-- Terminal native outcomes do not keep a work loop alive.
for _, failure in ipairs({"npc_not_loaded","reload_owner_changed","reload_rejected"}) do
    local env, reload = fixture({nata})
    env.request = function() return false,nil,failure end
    reload:configure({outfits=true})
    assert(not reload:work())
    local expected = failure == "npc_not_loaded" and "not_loaded"
        or failure == "reload_owner_changed" and "deferred" or "failed"
    assert(reload.rows[nata].status == expected)
end

-- Mesh readiness alone cannot finish while the private backend is still queued.
do
    local env,reload=fixture({alma})
    local phase=0
    env.complete=function(id,token,revision,submitted)
        assert(id==alma and token.id==alma and revision==1)
        if not submitted then return "pending","queued" end
        return phase==0 and "pending" or "ready","bone_pending"
    end
    reload:configure({outfits=true});reload:work()
    assert(not env.completions,"backend ran before model readiness")
    env.time=0.1;assert(reload:work())
    assert(reload.rows[alma].status=="finishing" and reload.rows[alma].model_ready)
    assert(reload.jobs[alma].backend_started and #env.requests==1)
    env.time=0.2;assert(reload:work() and reload.rows[alma].reason=="bone_pending")
    phase,env.time=1,0.31
    assert(not reload:work() and reload.rows[alma].status=="applied")
    assert(reload.rows[alma].model_ready and #env.requests==1 and env.completions==3)
end

-- A busy bridge has not accepted the job; retry submission rather than status.
do
    local env,reload=fixture({nata})
    local calls={}
    env.complete=function(_,_,_,submitted)
        calls[#calls+1]=submitted
        if #calls==1 then return "retry","skeleton_busy" end
        return submitted and "ready" or "pending","queued"
    end
    reload:configure({faces=true});reload:work()
    for i=1,3 do env.time=i*0.11;reload:work() end
    assert(calls[1]==false and calls[2]==false and calls[3]==true)
    assert(reload.rows[nata].status=="applied" and #env.requests==1)
end

do
    local env,reload=fixture({alma})
    env.complete=function() return "failed","restore_baseline_unavailable" end
    reload:configure({outfits=true});reload:work();env.time=0.1
    assert(not reload:work() and reload.rows[alma].status=="failed")
    assert(reload.rows[alma].model_ready and reload.rows[alma].reason=="restore_baseline_unavailable")
end

do
    local env,reload=fixture({alma})
    env.complete=function()
        reload:configure({faces={[alma]=true}})
        return "ready"
    end
    reload:configure({outfits=true});reload:work();env.time=0.1;reload:work()
    assert(reload.rows[alma].revision==2 and reload.rows[alma].status=="queued")
    assert(not reload.jobs[alma].token,"old backend completion overwrote a new save")
end

do
    local env,reload=fixture({alma})
    env.complete=function() return "pending","restore_pending" end
    reload:configure({outfits=true});reload:work();env.time=0.1;reload:work()
    env.time=15
    assert(not reload:work() and reload.rows[alma].status=="deferred")
    assert(reload.rows[alma].model_ready and reload.rows[alma].reason=="restore_pending")
end

-- The shared app translates the private protocol for both variants.
do
    local App=require("WildsMakeoverProject.App")
    local token={actor="abc",input="def",outfit="ch03_034_0012"}
    local reply={ok=true,npc_reload={status="queued"}}
    local failure,calls=nil,{}
    local app={skeleton={request=function(_,operation,request)
        calls[#calls+1]=operation
        assert(request.npc_id==alma and request.root==token.actor and request.input==token.input)
        assert(request.outfit==token.outfit and request.revision==4)
        return reply,failure
    end}}
    local function complete(submitted) return App.complete_npc_reload(app,alma,token,4,submitted) end
    assert(complete(false)=="pending" and calls[1]=="npc_reload")
    reply.npc_reload.status="bone_pending"
    assert(complete(true)=="pending" and calls[2]=="npc_reload_status")
    for _,status in ipairs({"ready","native_restored","native_unmodified"}) do
        reply.npc_reload.status=status;assert(complete(true)=="ready")
    end
    reply.npc_reload.status="ready"
    local visible,detail,visibility_calls=false,"visibility_pending",0
    local backend_ready=false
    app.visibility={backend_ready=function(_,current)
        assert(current==token and (reply.npc_reload.status=="ready" or reply.npc_reload.status=="motion_deferred"))
        backend_ready=true
        return true
    end, reload_status=function(_,current)
        assert(current==token)
        assert(backend_ready,"visibility completed before the backend-ready boundary")
        visibility_calls=visibility_calls+1
        return visible,detail
    end}
    local phase,why=complete(true)
    assert(phase=="pending" and why=="visibility_pending","bone-ready NPC was completed before visibility drained")
    visible=true
    assert(complete(true)=="ready")
    reply.npc_reload={status="motion_deferred",reason="native_motion_root_only"}
    visible=false
    assert(complete(true)=="pending","root-only motion skipped appearance verification")
    visible=true
    phase,why=complete(true)
    assert(phase=="deferred" and why=="native_motion_root_only" and visibility_calls==4)
    reply.npc_reload={status="ready"}
    visible,detail=nil,"visibility_input_changed"
    phase,why=complete(true)
    assert(phase=="failed" and why==detail)
    local outfit=token.outfit
    token.outfit=nil
    assert(complete(true)=="ready" and visibility_calls==5,"native restore waited for a retired visibility owner")
    token.outfit,app.visibility=outfit,nil
    reply.npc_reload={status="failed",reason="restore_baseline_unavailable"}
    local status,reason=complete(true)
    assert(status=="failed" and reason=="restore_baseline_unavailable")
    reply,failure=nil,"skeleton_busy"
    assert(complete(false)=="retry")
    reply,failure={ok=false,reason="busy"},nil
    assert(complete(false)=="retry")
    reply=nil
    failure="npc_reload_receipt_mismatch"
    status,reason=complete(true)
    assert(status=="failed" and reason==failure)
end

-- Accepted ordinary inputs (including a frozen static USER) need only backend
-- completion; observing them must never recreate the already-built NPC.
do
    local env,reload=fixture({nata})
    reload.driver.generation=3
    local function entry(input, options)
        options=options or {}
        return {key='owner',root_key=input,outfit='ch03_008_0012',
            hide_native_face=options.hide_face or false,hide_native_hair=options.hide_hair or false,
            static_input=options.static_input,
            info={key='owner',actor_key='abc',npc_id=early,generation=3,
                context=not options.no_context and {} or nil,input_event=true,accept_field='_VisualSetting'}}
    end
    local accepted=entry('100',{static_input=true})
    assert(reload:observe(accepted) and reload.jobs[nata].token.input=='100')
    assert(not reload:owns(nata), 'ordinary initialization changed the user rule overrides')
    assert(not reload:observe(accepted), 'same accepted input was queued twice')
    env.check=function() return false,'mesh_pending' end
    assert(reload:work() and not env.completions and #env.requests==0)
    env.time=0.11;env.check=function() return true end
    assert(not reload:work() and env.completions==1 and reload.rows[nata].status=='applied')
    assert(not reload:observe(accepted), 'completed input was queued again')
    local next_input=entry('200')
    assert(reload:observe(next_input) and reload.jobs[nata].token.input=='200')
    reload:retire(accepted)
    assert(reload.jobs[nata], 'old retirement removed a newer input')
    reload:retire(next_input)
    assert(not next(reload.jobs), 'retired accepted input stayed in the completion queue')
    assert(not reload:observe(entry('300',{hide_face=true})))
    assert(not reload:observe(entry('300',{no_context=true})), 'cutscene was submitted to the scene resolver')
    reload.driver.explicit_reload={}
    assert(not reload:observe(entry('300')), 'explicit synchronous acceptance stole the active user job')
    reload.driver.explicit_reload=nil
    assert(not reload:observe(entry('300')), 'explicit accepted input was queued again on reuse')
    reload:configure({outfits={[nata]=true}})
    local user_job=reload.jobs[nata]
    assert(not reload:observe(entry('400')) and reload.jobs[nata]==user_job)
    reload:retire(entry('300'))
    assert(reload.jobs[nata]==user_job, 'retirement cancelled a pending user configuration')
    reload:scene()
    assert(reload:observe(accepted), 'new scene could not observe an input after scene invalidation')
    local before=reload.jobs[nata]
    env.check=function()
        assert(reload:observe(entry('500')))
        return true
    end
    reload:work()
    assert(reload.jobs[nata]~=before and reload.jobs[nata].token.input=='500'
        and not reload.jobs[nata].model_ready, 'stale model return overwrote a newer natural input')
    assert(#env.requests==0)
end

-- The mass toggle must wait for the previous native model, even during
-- the .05 s delay before its first readiness check.
do
    local env,reload=fixture({nata,alma})
    env.check=function() return false,"model_pending" end
    reload:configure({outfits=true}); reload:work()
    env.time=.02; assert(reload:work() and #env.requests==1)
    env.time=.06; assert(reload:work() and #env.requests==1)
    env.check=function() return true end
    env.time=.17; assert(reload:work() and #env.requests==2)
    assert(env.requests[1]~=env.requests[2])
end

-- A private ticket may be acknowledged during the very call that drops the
-- old scene. Cancellation must still use that exact token and revision.
for _, case in ipairs({"superseded","scene","expiry","reentrant_scene","reentrant_save"}) do
    local env,reload=fixture({alma})
    local cancelled={}
    local exact={owner="a",actor="b",input="c",outfit="ch03_035_0012"}
    env.request=function() return true,exact end
    reload.cancel=function(id, token, revision)
        assert(id==alma and token==exact and revision==1)
        cancelled[#cancelled+1]=revision
    end
    env.complete=function()
        if case=="reentrant_scene" then reload:scene() end
        if case=="reentrant_save" then reload:configure({outfits=true}) end
        return "pending","bone_pending"
    end
    reload:configure({outfits=true}); reload:work()
    env.time=.1; reload:work()
    if case=="superseded" then reload:configure({outfits=true}) end
    if case=="scene" then reload:scene() end
    if case=="expiry" then env.time=16; reload:work() end
    assert(#cancelled==1,"private ticket survived "..case)
    if case=="superseded" or case=="reentrant_save" then
        assert(reload.jobs[alma].revision==2 and reload.rows[alma].status=="queued")
    else
        assert(not next(reload.jobs))
    end
end

print("NPC live reload scheduling and backend completion passed")

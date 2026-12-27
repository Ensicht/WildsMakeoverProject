-- Restore only the known split-source companion calls. Old source layouts keep
-- their existing matcher and exact replacement text.
        local split=d.occurrences.source_switches or d.occurrences.refresh_sources
        local checked={}
        if split then
            local function focus(header)
                local f=d:func(header)
                local hit=find(d,expr..".focus(C.rigs,C.primary_parts)",{},f)
                checked[hit.first]=true
            end
            focus("local function build_procedural_state()")
            focus("local function update_live()")
            focus("local function tick()")
            focus("function cmds.calibrate_eye_neutral()")
            local full=d:func("local function scan_full(")
            local make=find(d,expr..".plan(SKS.adapter,C.prog.id,__wmp_sks_expression,__wmp_sks_eyes,source_switches())",{},full)
            checked[make.first]=true
            local setup=d:func("local function recompute_gains()")
            find(d,"local sw=source_switches() BoneReads.off=sw.bones and not sw.bone",{},setup)
            local gain=find(d,"X.channel_gains(prog,cfg.expression,cfg.eyes.sets,sw,C.gains,C.scales)",{},setup)
            local refresh=find(d,expr..".refresh_sources(C.rigs,X.channel_gains,sw)",{},setup)
            assert(gain.last+1==refresh.first,"unrecognized gain refresh")
            checked[refresh.first]=true
        end
        d:find(expr,nil,nil,true,function(hit)
            assert(d.tokens[hit.last+1].value==".")
            local method=d.tokens[hit.last+2].value
            if split then
                assert(checked[hit.first],"unexpected split-source outfit call")
            else
                assert(method=="focus" or method=="plan")
            end
            calls[#calls+1]=hit
            return false
        end)
        assert(#calls>0)
        if split then
            assert(#calls==6)
            -- Resolve lazily at the original first use. Cache the module only.
            -- Changed require, package.loaded or module field stays observable.
            add(plan,names.api,d,"before",at(1),[=[
local __wmp_outfit_module
do
    local key = "WMPDependencyCompatibility.SksOutfitProfiles"
    local initial, cached = require, nil
    __wmp_outfit_module = function()
        if cached and require==initial and type(package)=="table" and type(package.loaded)=="table"
                and rawequal(rawget(package.loaded,key),cached) then return cached end
        local current = require(key)
        cached = require==initial and type(current)=="table" and current or nil
        return current
    end
end
]=],v)
            for _,hit in ipairs(calls) do add(plan,names.api,d,"replace",hit,"__wmp_outfit_module()",v) end
        else
            add(plan,names.api,d,"before",at(1),"local __wmp_outfit_module = "..expr,v)
            for _,hit in ipairs(calls) do add(plan,names.api,d,"replace",hit,"__wmp_outfit_module",v) end
        end

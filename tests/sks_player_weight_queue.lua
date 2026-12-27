-- Check the real WMP policy and bridge using the same owner shape as SKS.
local root = arg[1] or 'src/runtime'
local b = dofile(root..'/Compatibility/Sks.lua')
local policy = dofile(root..'/ExpressionPolicy.lua')
local queries,lookups=0,0
local function create()
    return policy.new({
        actor_subject=function(s) lookups=lookups+1; return s.face end,
        classify=function(s) queries=queries+1; return s.kind,s.root end,
        position=function() end, origin=function() end,
        context=function() return "gameplay",1,1 end,
        settings={npc_expression_distance=20}
    })
end
local p=create()
local a={face={kind='player'}}
b.set_npc_policy(p)
b.install()
assert(not b.can_queue_player_weights(a))
assert(b.allow_native_sks_admission(a))
assert(b.can_queue_player_weights(a) and b.can_queue_batch_weights(a))
assert(queries==1 and lookups==1)
-- 扫描只收集脸部候选，入队和写权重仍然检查实际角色。
do
    local now, recital, scans, enabled, context = 0, nil, 0, true, 'gameplay'
    local function make()
        return policy.new({
            now=function() return now end,
            context=function() return context, 1, 1 end,
            recital_target=function() return recital end,
            classify=function(face)
                scans=scans+1
                return face.kind,face.root,face.id
            end,
            actor_subject=function(f) return f.face or f end,
            position=function() return 99,0,0 end,origin=function() return 0,0,0 end,
            priority_lookup=function(id) return id==2,id==1,false end,
            quest_state=function() return enabled end,
        })
    end
    local test=make()
    b.set_npc_policy(test)
    local selected={}
    local ordinary={kind='npc',id=3,root={}}
    local opts={npc_expression_distance=20,disable_npc_sks=false}
    test:configure(opts,true)
    assert(b.allow_native_sks_admission(ordinary,'scan_face')==true and scans==0)
    assert(not b.can_queue_batch_weights({face=ordinary}))
    assert(b.allow_native_sks_admission({face=ordinary}) and scans==1)
    assert(not b.allow_sks({face=ordinary}))
    local rows={{kind='player'},{kind='cinematic'},{},{kind='npc',id=1,root={}},
        {kind='npc',id=2,root=selected},ordinary}
    for _,mode in ipairs({'gameplay','cinematic','unknown'}) do
        context=mode
        for n=0,31 do
            now=now+1
            local a,l=make(),make()
            enabled=(n&1)==1
            recital=(n&2)~=0 and selected or nil
            local settings={npc_expression_distance=(n&4)~=0 and 20 or 0, disable_npc_sks=(n&8)~=0,
                npc_quest_expression_optimization=true, npc_expression_priority=n%3~=0}
            a:configure(settings,n&16==0)
            l:configure(settings,n&16==0)
            b.set_npc_policy(a)
            for _,face in ipairs(rows) do
                local legacy=l:allow_native_sks_admission(face)
                local fresh=b.allow_native_sks_admission(face,'scan_face')
                assert((legacy==false)==(fresh==false))
                if legacy~=false then
                    local rig={face=face}
                    assert(l:allow_native_sks_admission(rig)==b.allow_native_sks_admission(rig))
                    assert(l:allow_sks(rig)==b.allow_sks(rig))
                    assert(l:native_sks_mode(rig,true)==a:native_sks_mode(rig,true))
                end
            end
        end
    end
    print('PASS 576 scan filter, rig, queue and display comparisons')
end

b.set_npc_policy(p)
p:scene()
assert(not b.can_queue_player_weights(a) and not b.can_queue_batch_weights(a))
for _,kind in ipairs({'npc','cinematic','unknown','player'}) do
    local owner={face={kind=kind}}
    b.allow_native_sks_admission(owner)
    assert(b.can_queue_player_weights(owner)==(kind=="player"))
    assert(b.can_queue_batch_weights(owner)==(kind=="player"))
end
for _,key in ipairs({'allow_native_sks_admission','_allow'}) do
    local provider=create()
    local fn=provider[key]
    provider[key]=function(...)return fn(...)end
    b.set_npc_policy(provider)
    assert(b.allow_native_sks_admission(a))
    assert(not b.can_queue_player_weights(a) and not b.can_queue_batch_weights(a))
end

-- 同一批次已经过正常准入。NPC 可以批写，但不能进入玩家的画外或停用分支。
local npc={face={kind='npc',root={}}}
local tested=create()
b.set_npc_policy(tested)
assert(not b.can_queue_batch_weights(npc))
assert(b.allow_native_sks_admission(npc) and b.can_queue_batch_weights(npc))
assert(not b.can_queue_player_weights(npc))
local remembered=queries
assert(b.can_queue_batch_weights(npc) and remembered==queries)
tested.options.recital_target=function() return npc.face.root end
assert(b.allow_native_sks_admission(npc) and not b.can_queue_batch_weights(npc))
tested.options.recital_target=nil
tested:configure({disable_npc_sks=true},true)
assert(not b.allow_native_sks_admission(npc) and not b.can_queue_batch_weights(npc))
tested:configure({},true)
assert(b.allow_native_sks_admission(npc))
tested:scene()
assert(not b.can_queue_batch_weights(npc))
tested.options.context=function() return "cinematic",2,3 end
assert(b.allow_native_sks_admission(npc) and not b.can_queue_batch_weights(npc))
b.set_npc_policy(nil)
assert(not b.can_queue_player_weights(a) and not b.can_queue_batch_weights(a))
print('PASS','WMP owner, type, scene reset, wrappers, removal')

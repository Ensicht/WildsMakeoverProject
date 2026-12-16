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

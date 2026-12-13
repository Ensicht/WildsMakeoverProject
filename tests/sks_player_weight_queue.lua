-- Check the real WMP policy and bridge using the same owner shape as SKS.
local root = arg[1] or 'src/runtime'
local b = dofile(root..'/Compatibility/Sks.lua')
local policy = dofile(root..'/ExpressionPolicy.lua')
local queries,lookups=0,0
local function create()
    return policy.new({
        actor_subject=function(s) lookups=lookups+1; return s.face end,
        classify=function(s) queries=queries+1; return s.kind end,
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
assert(b.can_queue_player_weights(a))
assert(queries==1 and lookups==1)
p:scene()
assert(not b.can_queue_player_weights(a))
for _,kind in ipairs({'npc','cinematic','unknown','player'}) do
    local owner={face={kind=kind}}
    b.allow_native_sks_admission(owner)
    assert(b.can_queue_player_weights(owner)==(kind=="player"))
end
for _,key in ipairs({'allow_native_sks_admission','_allow'}) do
    local provider=create()
    local fn=provider[key]
    provider[key]=function(...)return fn(...)end
    b.set_npc_policy(provider)
    assert(b.allow_native_sks_admission(a))
    assert(not b.can_queue_player_weights(a))
end
b.set_npc_policy(nil)
assert(not b.can_queue_player_weights(a))
print('PASS','WMP owner, type, scene reset, wrappers, removal')

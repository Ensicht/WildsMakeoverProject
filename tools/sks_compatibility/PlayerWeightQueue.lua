-- Only internal native queues may take this path. Do not reuse an answer across
-- write_target calls. Unregistered meshes, custom policies and NPCs stay on SKS.
local original_mesh, original_rig = C.allow_mesh, C.allow_rig
function C.can_queue_player(mesh)
    local owner = meshes[mesh]
    if not owner or owner.primary ~= false or owner.named_actor
        or C.allow_mesh ~= original_mesh or C.allow_rig ~= original_rig then return false end
    local b = bridge()
    return b and native_admission(b) and type(b.can_queue_player_weights) == "function"
        and b.can_queue_player_weights(owner)
end

-- section --
local supported = find(d, [=[
local @slots, @idxs, @last, @mesh = @target.slots, @target.idxs, @target.last, @target.mesh
local @writes, @skipped = 0, 0
local @batch
for @k = 1, @target.count do
    local @slot = @slots[@k]
    local @weight = @values[@slot] or 0
    if @base then
        local @offset = @base[@k]
        if @offset and @offset > 0 and not (@skip and @skip[@slot]) then @weight = @mix(@offset, @weight) end
    end
    local @active = @api.adapter.rewrite_active_weights and (@weight ~= 0 or @last[@k] ~= 0)
    if @force or @active or @abs(@weight - @last[@k]) > @eps then
        if @api.adapter.batch_weights or @api.adapter.native_write then @batch = @batch or @api.begin_batch(@mesh) end
        if @api.set_weight(@mesh, @idxs[@k], @weight, @target.names and @target.names[@idxs[@k] + 1], @batch) then
            @last[@k] = @weight
            @writes = @writes + 1
        end
    else
        @skipped = @skipped + 1
    end
end
@api.flush(@batch)
return @writes, @skipped
]=], t, write, true)
    supported = supported and supported.last == write.last and set.finish + 1 == flush.header.first

-- section --
__wmp_queue = __wmp_sks_private_batch and not @base and not @force and type(@eps) == "number"
            and getmetatable(@target) == nil and getmetatable(@api) == nil and getmetatable(@api.adapter) == nil
            and getmetatable(@values) == nil and getmetatable(@slots) == nil and getmetatable(@idxs) == nil
            and getmetatable(@last) == nil and getmetatable(@target.names) == nil
            and __wmp_sks and type(__wmp_sks.can_queue_player) == "function" and __wmp_sks.can_queue_player(@mesh)

-- section --
local __wmp_added = false
if __wmp_queue and __wmp_sks_private_batch and @batch.mesh == @mesh
    and not @api.adapter.strict_bounds and type(@weight) == "number" and type(@idxs[@k]) == "number" then
    local n = @batch.n + 1
    @batch.n, @batch.idx[n], @batch.val[n] = n, @idxs[@k], @weight + 0.0
    __wmp_added = true
end

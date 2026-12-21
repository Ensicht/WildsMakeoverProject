-- The initial snapshot stays valid until the native writer has committed.
-- Only the source fallback buffer is redundant then. The neutral face, actual
-- joint holders, live native buffers, target and public watched poses remain.
do
    local function apply(get,plan)
        local key,v=names.hold,{}
        local d=get(key)
        local hold=d:func("local function hold(")
        params(d,hold,v,"owner","address")
        find(d,[=[
__wmp_pose_batch.hold(@owner,@address,@pre,@watched,__wmp_watch_revision,
    @snapshot,@read_target,@epsilon,"scalar")
]=],v,hold)
        local mark=find(d,[=[
if __wmp_held == false then return false end
]=],v,hold)
        find(d,"@owner.animated = @owner.animated_buf",v,hold)
        local audit=member(d,"audit",{})
        local a={}
        local guard=find(d,[=[
if @actor and @actor.phase == "hold" and @actor.animated then
]=],a,audit)
        find(d,"local __wmp_anim = __wmp_pose_batch.animated(@actor)",a,audit)
        -- Do not trim unknown paths which use the Lua animation outside the
        -- initial write, restore and diagnostics handled by the existing batch.
        local allowed={guard,
            find(d,"local @pose = @item.animated or @item.resume",{}),
            find(d,"@item.animated, @item.resume = nil, nil",{}),
            find(d,"return not (@item.animated or @item.resume or @item.tanimated or @item.layers)",{}),
            find(d,[=[
@owner.animated_buf = @owner.animated_buf or { {}, {}, {} }
@snapshot(@owner,@owner.animated_buf)
@owner.animated = @owner.animated_buf
]=],v,hold),
            find(d,"if @owner.verify_on_motion and not @matches(@owner,@owner.animated) then",v,hold),
            find(d,"local @values = @owner.animated",v,hold),
            find(d,"__wmp_pose_batch.animated(@actor)",a,audit)}
        local function known(hit)
            for _,part in ipairs(allowed) do
                if hit.first>=part.first and hit.last<=part.last then return false end
            end
            error("new pose consumer")
        end
        d:find("@item.animated",nil,{},true,known)
        d:find("@item.animated_buf",nil,{},true,known)
        add(plan,key,d,"after",mark,[=[
if __wmp_held and @owner.animated_buf and @owner.__wmp_wilds
    and @owner.animated_buf == @owner.animated then
    local batch=@owner.__wmp_animated_pose_batch
    if batch and batch.source and batch.source.animated and batch.source.joints==@owner.joints then
        @owner.animated_buf,@owner.animated=nil,nil
    end
end
]=],v)
        add(plan,key,d,"replace",guard,[=[
if @actor and @actor.phase=="hold" and (@actor.animated or @actor.__wmp_animated_pose_batch) then
]=],a)
    end
    M.features[#M.features+1]={id="retire_pose_snapshot",after_patches=true,
        modules={names.hold},requires={"deferred_watched_pose","expired_source_joints"},patch=apply}
end

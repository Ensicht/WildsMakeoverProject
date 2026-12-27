-- Use the first complete source and target read only for the reference comparison.
-- Keep the author's complete first write order and first prepare.
do
    local function apply(get,plan)
        local key,v=names.hold,{}
        local d=get(key)
        local hold=d:func("local function hold(")
        params(d,hold,v,"owner","address")
        find(d,[=[
__wmp_pose_batch.hold(@owner,@address,@pre,@watched,__wmp_watch_revision,
    @read,@read_target,@epsilon,"scalar")
]=],v,hold)
        -- Match the complete snapshot and the early return. A different reader,
        -- missing target pass or intervening operation must keep the prior route.
        local ready=find(d,[=[
@read(@owner,@owner.animated_buf)
@owner.animated = @owner.animated_buf
if @owner.verify_on_motion and not @matches(@owner,@owner.animated) then return false end
if @owner.tpose then
    @owner.tanimated_buf = @owner.tanimated_buf or { {}, {}, {} }
    @read_target(@owner.tpose,@owner.tanimated_buf)
    @owner.tanimated = @owner.tanimated_buf
end
@owner.resume = nil
]=],v,hold)
        local writer=find(d,[=[
@write_source(@owner)
if @owner.tpose then @write_targets(@owner.tpose) end
]=],v,hold)
        if writer.first<=ready.last then error("first write order") end
        add(plan,key,d,"replace",writer,[=[
if not (@owner.phase=="await" and @owner.__wmp_wilds and __wmp_pose_batch.submit_initial
        and __wmp_pose_batch.submit_initial(@owner,@write_targets)) then
    @write_source(@owner)
    if @owner.tpose then @write_targets(@owner.tpose) end
end
]=],v)
    end
    M.features[#M.features+1]={id="first_pose_reference",after_patches=true,
        modules={names.hold},requires={"retire_pose_snapshot"},patch=apply}
end

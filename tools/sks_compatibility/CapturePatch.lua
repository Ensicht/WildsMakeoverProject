-- Fold the two source-only neutral samples into the same data layout as the
-- live pose batch. Unknown readers retain the upstream capture implementation.
do
    local function apply(get,plan)
        local key,v=names.hold,{}
        local d=get(key)
        local take=d:func("local function capture(")
        local near=d:func("local function matches_neutral(")
        local target=d:func("local function target_pose(")
        local put=d:func("local function write_pose(")
        local out=d:func("local function write_targets(")
        local audit=member(d,"audit",{})
        params(d,take,v,"actor")
        local sample=find(d,[=[
local @pos, @rot, @scale = @read(@actor)
local @settled = @actor.pos and @same(@actor.pos, @pos) and @same(@actor.rot, @rot, true) and @same(@actor.scale, @scale)
@actor.pos, @actor.rot, @actor.scale = @pos, @rot, @scale
]=],v,take)
        find(d,[=[
if @settled then
   if @actor.targets then @actor.tpose = target_pose(@actor) end
]=],v,take)
        find(d,[=[
@get_scale, @set_scale = @t:get_method("get_LocalScale"), @t:get_method("set_LocalScale")
]=],v)
        local snap=d:func("local function @read(",nil,v)
        params(d,snap,v,"source","into")
        find(d,'@gp, @gq = @t:get_method("get_LocalPosition"), @t:get_method("get_LocalRotation")',v)
        local snapshot_body=find(d,[=[
local @ps,@rs,@ss
if @into then @ps,@rs,@ss=@into[1],@into[2],@into[3] else @ps,@rs,@ss={},{},{} end
for @i,@j in ipairs(@source.joints) do
    @ps[@i],@rs[@i]=@gp:call(@j.joint),@gq:call(@j.joint)
    if @get_scale and @set_scale then @ss[@i]=@get_scale:call(@j.joint) end
end
return @ps,@rs,@ss
]=],v,snap)
        assert(snapshot_body.first==snap.first and snapshot_body.last==snap.last)
        local compare=d:func("local function @same(",nil,v)
        params(d,compare,v,"a","b","rotation")
        local cmp_body=find(d,[=[
for @ii=1,#@a do
    local @p,@q=@a[@ii],@b[@ii]
    if math.abs(@p.x-@q.x)>@eps or math.abs(@p.y-@q.y)>@eps or math.abs(@p.z-@q.z)>@eps
        or (@rotation and math.abs(@p.w-@q.w)>@eps) then return false end
end
return true
]=],v,compare)
        assert(cmp_body.first==compare.first and cmp_body.last==compare.last)
        local v2={same=v.same,eps=v.eps}
        params(d,near,v2,"entry","pose")
        local check=find(d,[=[
return @same(@entry.pos,@pose[1]) and @same(@entry.rot,@pose[2],true) and @same(@entry.scale,@pose[3])
]=],v2,near)
        assert(check.first==near.first and check.last==near.last)
        local v3,v4={},{}
        params(d,put,v3,"entry")
        local audited=find(d,"local __wmp_anim = __wmp_pose_batch.animated(@entry)",v4,audit)
        local readers={sample,check,put,out,audit,target}
        local function known(hit)
            for _,range in ipairs(readers) do
                if hit.first>=range.first and hit.last<=range.last then return false end
            end
            error("new neutral reader")
        end
        for _,field in ipairs({"pos","rot","scale"}) do
            d:find("@any."..field,nil,{},true,known)
        end
        local start=d:func("local function start(")
        local undo=d:func("local function restore_pose(")
        local clean=d:func("local function cleanup(")
        local held=d:func("local function hold(")
        local init={read=v.read,gs=v.get_scale,ss=v.set_scale}
        local r, c, h={}, {}, {}
        params(d,undo,r,"entry","consume")
        params(d,clean,c,"entry")
        params(d,held,h,"entry","addr")
        find(d,'@entry.__wmp_wilds = @adapter.id == "mhwilds"',init,start)
        find(d,'@entry.targets = resolve_targets(@targets, @entry.joints)',init,start)
        local initial=find(d,'@entry.resume = { @read(@entry) }',init,start)
        local restore=find(d,'local @pose = @entry.animated or @entry.resume',r,undo)
        local done=find(d,'if restore_pose(@entry,true) then @entry.animated,@entry.resume=nil,nil end',c,clean)
        local active=find(d,'return not (@entry.animated or @entry.resume or @entry.tanimated or @entry.layers)',c,clean)
        local release=find(d,'@entry.resume=nil',h,held)
        local verify=find(d,'@actor.verify_on_motion=matches_neutral(@actor,@actor.resume)',v,take)
        local consumers={initial,restore,done,active,release,verify}
        d:find("@any.resume",nil,{},true,function(hit)
            for _,range in ipairs(consumers) do
                if hit.first>=range.first and hit.last<=range.last then return false end
            end
            error("new resume reader")
        end)
        add(plan,key,d,"replace",initial,[=[
    local __wmp_initial
    if @entry.__wmp_wilds and not @entry.targets and @gs and @ss then
        __wmp_initial=__wmp_pose_batch.initial_sample(@entry)
    end
    @entry.resume=__wmp_initial or { @read(@entry) }
]=],init)
        add(plan,key,d,"before",restore,[=[
    if not @entry.animated and @entry.resume and @entry.resume.__wmp_initial then
        local restored=__wmp_pose_batch.restore_initial(@entry,@consume)
        if restored~=nil then return restored end
    end
]=],r)
        add(plan,key,d,"replace",sample,[=[
    local @settled
    if not @actor.pos and not @actor.targets and @actor.__wmp_wilds and @get_scale and @set_scale
        and __wmp_pose_batch.capture_neutral then
        @settled=__wmp_pose_batch.capture_neutral(@actor,@eps)
    end
    if @settled==nil then
        if @actor.__wmp_capture then __wmp_pose_batch.expose_neutral(@actor) end
        local @pos,@rot,@scale=@read(@actor)
        @settled=@actor.pos and @same(@actor.pos,@pos) and @same(@actor.rot,@rot,true) and @same(@actor.scale,@scale)
        @actor.pos,@actor.rot,@actor.scale=@pos,@rot,@scale
    end
]=],v)
        add(plan,key,d,"before",check,[=[
    if @entry.__wmp_capture then
        local result=__wmp_pose_batch.near_neutral(@entry,@pose,@eps)
        if result~=nil then return result end
    end
    if @pose.__wmp_initial then __wmp_pose_batch.expand_initial(@pose) end
]=],v2)
        local expose="if @entry.__wmp_capture then __wmp_pose_batch.expose_neutral(@entry) end"
        add(plan,key,d,"after",at(put.args_end),expose,v3)
        add(plan,key,d,"after",audited,expose,v4)
    end
    M.features[#M.features+1]={id="compact_neutral_capture",after_patches=true,
        modules={names.hold},requires={"first_pose_reference"},patch=apply}
end

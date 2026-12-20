--! 仅在 SKS 提供单角色退场接口时连接姿态与驱动。旧接口沿用已匹配的姿态保护。
do
    local function detached(get, plan)
        local hk, ak = names.hold, names.api
        local h, a, v, u = get(hk), get(ak), {}, {}
        local prep = member(h, "prepare", v)
        local tick = a:func("local function tick(")
        local drive = find(a, [[
            while @C.rigs[@i] do
                local @rig = @C.rigs[@i]
                local @ok, @err = pcall(@drive, @rig,
        ]], u, tick)
        import(a, "ShapeKeySystem_Core.FaceHold", "hold", u)
        local remove = find(a, 'if @retire(@i, string.format("%s: %s", @rig.label, tostring(@err))) then', u, tick)
        local step = find(a, "@i = @i + 1 end", u, {first=remove.last+1,last=tick.last})
        local retire = a:func("local function " .. u.retire .. "(")
        local r = {C=u.C,hold=u.hold}
        params(a,retire,r,"index")
        find(a, "local @subject = @C.rigs[@index]", r, retire)
        find(a, "if @index == 1 or not @subject or @subject.primary", r, retire)
        find(a, "if @other.face == @subject.face then return false end", r, retire)
        find(a, "table.remove(@C.rigs, @index)", r, retire)
        local forgotten=find(a, "if @ok and @addr then @hold.forget(@addr) end", r, retire)
        find(a, "@rescan(@guard.SETTLE_FRAMES) return true", r, {first=forgotten.last+1,last=retire.last})
        assert(drive.last < remove.first and remove.last < step.first)

        local start = h:func("local function start(")
        params(h,start,v,"adapter","face")
        local bind = find(h, '@e.__wmp_wilds = @adapter.id == "mhwilds"', v, start)
        local delay = find(h, "__wmp_recheck.retry = @delay",v,start)
        local recheck = find(h, "if not checked or not fresh then return __wmp_recheck end", v, start)
        assert(delay.last < recheck.first)
        local restore = h:func("local function restore_pose(")
        find(h, "local __wmp_result = __wmp_pose_batch.restore(@e, false, @consume)",v,restore)
        find(h, "local @pose = @e.animated or @e.resume",v,restore)
        local value = h:func("local function restore_value(")
        find(h, "if @values[@i] == nil then return true end",{},value)
        local expiry=h:func("local function __wmp_expired(")
        local witness=find(h, "@e.__wmp_witness, @e.__wmp_first = @e.joints, @row.joint",v,expiry)
        local loss=find(h, "if checked and gone then return true end",v,expiry)
        local mark=find(h, '@faces[@addr], @pre[@addr] = {phase="wmp_check_new_joints"}, nil',v,prep)
        local retry=find(h, "if not @restore(@e) or (@e.verify_on_motion and not @restore_targets(@e)) then",v,prep)
        assert(v.restore=="restore_pose" and restore.header.first < expiry.header.first and mark.last < retry.first)
        local fail=find(h,"@fail(@e,",v,{first=retry.last+1,last=prep.last})
        local stop=h:block(retry.first)
        assert(fail.first<stop)
        local update=h:func("local function update_face(")
        local mark2=find(h,'@e = {phase="wmp_check_new_joints"} @faces[@addr], @pre[@addr] = @e, nil',v,update)
        local apply=member(h,"reapply",v)
        local loop=find(h,"for @key, @e in pairs(@faces) do",v,apply)
        local held=find(h,'if @e.phase == "hold" then',v,apply)
        find(h,"if not __wmp_pose_batch.reapply(@e) then",v,apply)
        local release=member(h,"release",v)
        local released=find(h,"@pre = {}",v,release)

        --! 不用角色名或关节数量判断。只有提前证实同一组关节可用后，才允许提前退场。
        add(plan,hk,h,"before",expiry.header,[=[
local __wmp_origin = setmetatable({}, {__mode="kv"})

local function __wmp_mark_lost(old, addr)
    local marker = {phase="wmp_check_new_joints", addr=addr}
    @faces[addr], @pre[addr] = marker, nil
    local owner = __wmp_origin[old]
    if owner and not old.__wmp_partial then
        -- Only a still-current marker and the very same wrapper can retire a rig.
        -- A new face at the same address must never inherit this decision.
        local pending = @api.__wmp_detached or setmetatable({}, {__mode="kv"})
        pending[owner], @api.__wmp_detached = marker, pending
        marker.retry = 2
    end
    return marker
end

function @api.__wmp_detached_source(face)
    local pending = @api.__wmp_detached
    local marker = pending and pending[face]
    if marker and @faces[marker.addr] == marker then return marker end
    if marker then pending[face] = nil end
    if pending and not next(pending) then
        @api.__wmp_detached = nil
    end
end

local function __wmp_missing(rows)
    local missing
    for i = 1, #rows do
        local alive = __wmp_valid:call(rows[i].joint)
        if alive == false then
            missing = missing or {}
            missing[i] = true
        elseif alive ~= true then return end
    end
    return missing
end

-- The native batch may have stopped on a non-leading dead joint. Recover
-- surviving channels once; never infer a departed actor from a partial list.
local function __wmp_recover_live(e)
    if e.phase ~= "hold" or e.layers or e.targets or e.tpose or not e.__wmp_checked
        or e.__wmp_witness ~= e.joints or e.__wmp_first ~= e.joints[1].joint then return false end
    local ok, missing = pcall(__wmp_missing, e.joints)
    if not ok or not missing then return false end
    __wmp_pose_batch.restore(e, false, true)
    local pose = e.animated or e.resume
    if not pose or not (pose[1] and pose[2] and pose[3]) then return false end
    for i in pairs(missing) do
        pose[1][i], pose[2][i], pose[3][i] = nil, nil, nil
    end
    if not @restore(e, true) then return false end
    e.__wmp_partial = true
    return true
end
]=],v)
        add(plan,hk,h,"after",bind,"if @e.__wmp_wilds then __wmp_origin[@e] = @face end",v)
        add(plan,hk,h,"after",witness,"@e.__wmp_checked = true",v)
        add(plan,hk,h,"after",loss,"if checked and not gone then return __wmp_recover_live(@e) end",v)
        add(plan,hk,h,"replace",mark,"__wmp_mark_lost(@e, @addr)",v)
        add(plan,hk,h,"replace",mark2,"@e = __wmp_mark_lost(@e, @addr)",v)
        add(plan,hk,h,"after",retry,"if __wmp_recover_live(@e) then __wmp_mark_lost(@e, @addr) else",v)
        add(plan,hk,h,"before",at(stop),"end",v)
        add(plan,hk,h,"replace",recheck,[=[
if not checked or not fresh then
    __wmp_recheck.retry = @delay
    return __wmp_recheck
end
]=],v)
        add(plan,hk,h,"after",held,"if __wmp_expired(@e) then __wmp_mark_lost(@e, @key) else",v)
        add(plan,hk,h,"before",at(h:block(held.first)),"end",v)
        add(plan,hk,h,"after",released,"@api.__wmp_detached = nil",v)

        --! 在作者现有循环处理失效演员。共用、首位和预览等情况不可安全移除时，
        --! 只跳过这次读取，不能触发整组丢弃。移除后沿用原有索引推进规则。
        local arrival=find(a,"local @ok, @err = pcall(@drive, @rig,",u,tick)
        add(plan,ak,a,"before",at(arrival.first),[=[
local lost = @hold.__wmp_detached and @hold.__wmp_detached_source(@rig.face)
if lost then
    if not lost.notified then
        lost.notified = true
        if @retire(@i, tostring(@rig.label) .. ": detached face source") then
            @hold.__wmp_detached_source(@rig.face)
            @i = @i - 1
        end
    end
else
]=],u)
        add(plan,ak,a,"before",at(step.first),"end",u)
    end
    M.features[#M.features+1]={
        id="detached_face_lifetime",modules={names.hold,names.api},
        requires={"expired_source_joints"},after_patches=true,patch=detached,
    }
end

--! 启用独立表情配置的角色还有单独的驱动列表，不能只撤销普通列表。
do
    local function detached_actor(get,plan)
        local key,v=names.actors,{}
        local d=get(key)
        local tick=member(d,"tick",v)
        import(d,"ShapeKeySystem_Core.Trail","trail",v)
        local dispatch=find(d,"if not @idle then @driven, @alive = pcall(@drive, @r, @options, @i, @cutscene) end",v,tick,true)
            or find(d,"local @driven, @alive = pcall(@drive, @rigs[@i], @options, @i)",v,tick)
        local stop=find(d,"if not @driven or not @alive then",v,tick)
        local drop=find(d,"table.remove(@rigs, @i)",v,{first=stop.last+1,last=tick.last})
        find(d,"@next_scan = math.min(@next_scan, @frame + @guard.SETTLE_FRAMES)",v,{first=drop.last+1,last=tick.last})
        local drive=d:func("local function @drive(",nil,v)
        params(d,drive,v,"rig","options")
        local valid=find(d,"if not @valid(@rig) then return false end",v,drive)
        local read=find(d,"@x.read(@rig, @rig.P, @options.inv_full, false, @rig.eye_settings, @rig.use_eyes)",v,drive)
        find(d,"@rig.params = @adapter.bind(@rig.face, @rig.bind_keys)",v,drive)
        assert(valid.last < read.first and dispatch.last < stop.first)
        local wilds, w = get(names.wilds_adapter), {}
        local bind = member(wilds, "bind", w)
        find(wilds, 'local @j = @n <= 200 and @by_name(@face, string.format("fcParam_%03d", @n))', w, bind)
        find(wilds, "if @j then @out[#@out + 1] = @n; @out[#@out + 1] = @j", w, bind)
        find(wilds, "return @out, #@out // 2", w, bind)

        --! 同一角色的独立配置能比通用 FaceHold 更早绑定，两个入口也可能持有不同包装对象。
        --! 直接检查这一轮将要交给 X.read 的参数组，只有已见证的整组退场才请求单独重建。
        add(plan,key,d,"before",drive.header,[=[
local __wmp_param_valid
local __wmp_known_params = setmetatable({}, {__mode='kv'})
local function __wmp_query_joint()
    local joint = sdk.find_type_definition("via.Joint")
    local m = joint and joint:get_method("get_Valid")
    if m and m:is_static() == false and m:get_num_params() == 0
        and m:get_return_type():get_full_name() == "System.Boolean" then return m end
end
local function __wmp_params_expired(p)
    if __wmp_param_valid == nil then
        local ok, m = pcall(__wmp_query_joint)
        __wmp_param_valid = ok and m or false
    end
    if not __wmp_param_valid then return false end
    local first = p[2]
    local good = __wmp_param_valid:call(first)
    if good == true then
        if __wmp_known_params[p] ~= first then __wmp_known_params[p] = first end
    elseif good == false and __wmp_known_params[p] == first then
        for i = 4, #p, 2 do
            if __wmp_param_valid:call(p[i]) ~= false then return false end
        end
        return true
    end
    return false
end
]=],v)
        add(plan,key,d,"before",at(read.first),[=[
local __wmp_parameters = @rig.params
if @adapter.id == "mhwilds" and __wmp_parameters and __wmp_parameters[2] then
    local checked, gone = pcall(__wmp_params_expired, __wmp_parameters)
    if checked and gone then
        @trail.event("retired actor %s: detached face source (%d params)",
            tostring(@rig.actor or @rig.label), #__wmp_parameters // 2)
        return false
    end
end
]=],v)
    end
    M.features[#M.features+1]={
        id="detached_actor_source",modules={names.actors},after_patches=true,
        requires={"native_expression_policy"},patch=detached_actor,
    }
end

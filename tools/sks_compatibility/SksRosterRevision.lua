
--! 常规模式的定时检查可以跳过未换装备的主角。普通 NPC 换脸后也需要有一次更新机会。
--! 只在 SKS 原有检查点读取 WMP 登记修订号，菜单和预览沿用 SKS 自身的路径。
do
    local function full_revision(get, plan)
        local key = names.api
        local a, v = get(key), {}
        import(a, core .. "Scene", "scene", v)
        local scan = a:func("local function do_scan(")
        local full = a:func("local function scan_full(")
        find(a, 'scene_search = @copies_full or @eff("scene_search_always")', v, full)
        find(a, 'local @adapter = @sks.adapter', v, scan)
        local copies = find(a, 'local @copies = @adapter.inspect_gameplay_only and (@C.menu or @C.preview_open or @C.cs_scene_search)', v, scan)
        local short = find(a, 'if @adapter.inspect_before_scan and not @copies and not @C.scan_force and #@C.rigs > 0 then', v, scan)
        local same = find(a, 'local @same = @addr ~= nil and @addr == @C.scan_root_addr and @scene.children_signature(@root) == @C.sig', v, scan)
        local skip = find(a, 'if @same then @C.next_periodic_at =', v, scan)
        local call = find(a, 'local @ok, @err = pcall(scan_full', v, scan)
        local failed = find(a, 'if not @ok then', v, {first=call.last+1,last=scan.last})
        local fail = find(a, '@C.scan_force = true; error(@err) end', v, {first=failed.last+1,last=scan.last})
        assert(a:block(failed.first) == fail.last)
        assert(copies.last < short.first and short.last < same.first and same.last < skip.first)
        assert(a:block(short.first) < call.first and call.last < fail.first)
        add(plan, key, a, "before", scan.header, [=[
local __wmp_roster_seen
local function __wmp_roster_revision()
    local b = rawget(_G, "__WMP_SksCompatibility_v1")
    if type(b) == "table" and b.schema == "wmp.sks.compatibility.v1"
        and type(b.native_face_revision) == "function" then
        local ok, rev = pcall(b.native_face_revision)
        if ok and type(rev) == "number" then return rev end
    end
end
]=], v)
        add(plan, key, a, "after", copies, [=[
local __wmp_roster
if @adapter.id == "mhwilds" and @adapter.inspect_before_scan and not @copies
    and not @scene.override and @eff("scene_search_always") then
    __wmp_roster = __wmp_roster_revision()
end
]=], v)
        add(plan, key, a, "before", at(skip.first),
            "if __wmp_roster and __wmp_roster ~= __wmp_roster_seen then @same = false end", v)
        add(plan, key, a, "after", fail, "__wmp_roster_seen = __wmp_roster", v)
    end
    M.features[#M.features+1]={
        id="wmp_roster_revision", modules={names.api}, after_patches=true,
        requires={"registered_npc_faces"}, patch=full_revision,
    }
end

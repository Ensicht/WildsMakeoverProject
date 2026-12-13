-- Run from the project root with Lua 5.4. Emulate REF's JSON result without touching disk.
table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/" .. path:gsub("%.", "/") .. ".lua")) end
end)
local Main = require("WildsMakeoverProject.Main")
local invalid = "可读部分" .. string.char(0xd2) .. " suffix " .. string.char(0xf0,0x9f)
local escaped = "可读部分\\xD2 suffix \\xF0\\x9F"
local bad_key, good_key = "键" .. string.char(0xff), "键\\xFF"
local row = {message=invalid,[bad_key]="keep both",[good_key]=false,["表情"]="中文 😀"}
local files = {}
for i=1,10000 do files[i]={key="中"..i, example="plain ASCII"} end
local value = {publication={files=files}, errors={row,row}}
local calls, output, pending = 0
local function write(path, data)
    assert(path:match("^WildsMakeoverProject/"))
    calls, output = calls+1, data
    if not utf8.len(data.errors[1].message) then
        if pending == "throw" then error("invalid UTF-8") end
        return false
    end
    return pending ~= "disk_error"
end
local main=setmetatable({env={json={dump_file=write}}, options={}, errors={},
    snapshot=function() return value end}, Main)
for _,mode in ipairs({"false","throw"}) do
    calls, pending = 0,mode
    main:write_startup_receipt()
    assert(calls==2 and not main.last_error and not rawequal(output,value))
    assert(rawequal(output.publication,value.publication) and rawequal(output.publication.files,files))
    assert(output.errors[1]==output.errors[2] and output.errors[1]~=row)
    local r=output.errors[1]
    assert(r.message==escaped and r["表情"]=="中文 😀")
    assert(r[good_key]==false and r[good_key.."#2"]=="keep both" and r[bad_key]==nil)
    assert(row.message==invalid and row[bad_key]=="keep both" and row[good_key]==false)
    calls=0
    assert(main:report() and calls==2)
end
calls, pending=0,"disk_error"
assert(not main:report() and calls==2, "must not hide failed retry")
calls=0
main:write_startup_receipt()
assert(calls==2 and main.last_error.stage=="startup_receipt")
local clean={errors={{message="正常 ✅"}}, publication=value.publication}
main.snapshot=function() return clean end
calls=0
assert(not main:report() and calls==1 and output==clean, "ordinary disk errors must not retry")
calls, pending=0,nil
local previous = utf8.len
utf8.len = function() error("unexpected scan on healthy write") end
main.env.json.dump_file = function(_, data) calls=calls+1; assert(data==clean); return true end
assert(main:report() and calls==1)
utf8.len=previous
main.skeleton={request=function() error("backend error") end}
local ok, detail=main:report()
assert(not ok and detail:find("backend error",1,true))
main.skeleton, main.hunters=nil,{report=function() error("hunter error") end}
ok, detail=main:report()
assert(not ok and detail:find("hunter error",1,true))
print("PASS report-only UTF-8 retry, Chinese text, escaped key collision, shared branches, no healthy-path scan and write failures")

-- A report failure must never hide the first startup failure.
local App = require("WildsMakeoverProject.App")
local raw = "loadlib: " .. string.char(0xd5, 0xd2, 0xb2, 0xbb)
assert(utf8.len(App.failure_text(raw)))
assert(utf8.len(App.failure_text(string.rep("a",1023) .. "中")))
local function instance(ready)
    return setmetatable({ready=ready, errors={}, options={}, env={json={dump_file=function()return false end}},
        snapshot=function()return {ready=ready} end},Main)
end
local broken=instance(false)
broken:error("startup", "config_unreadable")
broken:write_startup_receipt()
assert(broken.last_error.stage=="startup" and broken.receipt_failure.message=="write_failed")
assert(#broken.errors==2 and broken.errors[2].stage=="startup_receipt")
local ready=instance(true)
ready:write_startup_receipt()
assert(ready.ready and not ready.last_error and ready.receipt_failure.stage=="startup_receipt")
ready.snapshot=function()error("bad optional report")end
ready:write_startup_receipt()
assert(ready.ready and ready.receipt_failure.message:find("bad optional report",1,true))
local Guard = require("WildsMakeoverProject.Compatibility.LifetimeGuard")
local reads, attempts=0,0
local env={package={loadlib=function() attempts=attempts+1; return nil,raw end},
    WMPStaticSession={lifetimeguard_status=function()reads=reads+1;return {loaded=true,available=true}end}}
local g=Guard.new(env)
assert(g:start() and g:snapshot().external_loaded and attempts==0 and reads==1)
for _=1,50 do g:snapshot() end
assert(reads==1)
assert(g:snapshot(true).external_loaded and reads==2 and attempts==0)
assert(g:close())
env.WMPStaticSession=nil
g=Guard.new(env)
assert(not g:start() and g:snapshot().message=="guard_probe_unavailable")
env.WMPStaticSession={lifetimeguard_status=function()return {loaded=true,available=false}end}
assert(g:snapshot(true).external_loaded and g:snapshot().activity_unknown)
print("PASS startup cause, secondary report failures, standalone status and refresh")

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

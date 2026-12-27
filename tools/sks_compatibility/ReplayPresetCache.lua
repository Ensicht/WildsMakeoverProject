-- Replay the source's own batch and cache lifetime. No file access.
local standard,changed=...
local time,files,batch,known,skipped,count=0,{},false,nil,0,0
local function reader(code,b)
    local stats={loads=0,hits=0,checks=0,skips=0}
    local u={
        copy=function(d)return {n=d.n}end,
        load_json=function(name)
            stats.loads=stats.loads+1
            if files[name]~=nil then stats.hits=stats.hits+1 end
            return files[name]
        end,
    }
    local helper={missing=function(util,name)
        assert(util==u and batch and b)
        stats.checks=stats.checks+1
        if not files[name] and known then
            stats.skips=stats.skips+1
            return true
        end
        return false
    end}
    local function require_mod(key)
        if key=="ShapeKeySystem_Core.Util" then return u end
        assert(b and key=="WMPDependencyCompatibility.SksBindingAbsence")
        return helper
    end
    local env={require=require_mod,os={clock=function()return time end}}
    local p,get=assert(load(code,"@source","t",env))()
    return {api=p,get=get,stats=stats}
end
local a,b=reader(standard,false),reader(changed,true)
local function run(name)
    local x,y=a.get(name),b.get(name)
    assert((x==nil)==(y==nil))
    if y then
        assert(x.n==y.n and x~=y and y~=files[name])
        y.n=-1
    end
    assert(a.stats.loads==b.stats.loads+b.stats.skips)
    assert(a.stats.hits==b.stats.hits)
    count=count+1
end
local function action(k)
    if a.api[k] then a.api[k]();b.api[k]() else assert(not b.api[k]) end
end
local function begin()
    batch=true
    action("begin_batch")
end
local function finish()
    action("end_batch")
    batch=false
end
local paths={"mods/m", "user/m", "new", "deleted", "copy"}
files[paths[4]]={deleted=true}
for i=1,200 do
    known=i%3~=0
    files["copy"]={n=i}
    run("new")
    begin()
    for _,k in ipairs(paths) do run(k);run(k) end
    files["new"]={n=i}
    run("new");run("copy")
    time=time+(i%2==0 and 0.01 or 10.0)
    run("new")
    finish()
    run("new");run("copy")
    begin()
    run("copy");run("new")
    files["new"]=nil
    run("new")
    action("forget_files")
    run("new");run("new");run("deleted")
    finish()
    run("new");run("deleted")
end
assert(b.stats.skips>0 and b.stats.checks>b.stats.skips and a.stats.hits>0)
print(count,b.stats.skips,b.stats.hits)

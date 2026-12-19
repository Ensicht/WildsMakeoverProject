local old,new=...
local hits=0
local function read(src,mode,owner,fail)
    local api={call=function()error('unexpected Lua stand-in')end,get_address=function()error('bad address')end}
    if mode==1 then api=nil
    elseif mode==2 then api=setmetatable({},{__index=function()error('unsupported host')end})
    elseif mode==3 then api={call=rawget,get_address=type} end
    local env=setmetatable({debug=mode~=4 and debug or false,REManagedObject=api},{__index=_G})
    local f=assert(load(src.."\nreturn __wmp_sig_read","=reader","t",env))()
    local trace={}
    local function log(k)
        trace[#trace+1]=k
        if #trace==fail then error("failed",0) end
    end
    local function object(id)
        return {id=id,get_address=function(self)log("A"..id) return self.id end,
            call=function(self,key)
                log(key..id)
                if key=="get_Child" then return self.child end
                assert(key=="get_Next")
                return self.next
            end}
    end
    local root=object(27);local last
    for i=1,6 do
        local child=object(51+i)
        child.child=object(99+i)
        if last then last.next=child else root.child=child end
        last=child
    end
    local v,t={},{}
    local ok,addr,key=pcall(f,root,owner and {face=24} or nil,v,owner and nil or t)
    local result={tostring(ok),tostring(addr),key==v and "table" or tostring(key),table.concat(v,","),table.concat(trace,"|")}
    for i,n in ipairs(t)do result[#result+1]=tostring(n.id) end
    return table.concat(result,"/")
end
for mode=0,4 do
    for _,owner in ipairs({true,false})do
        for i=0,42 do
            assert(read(old,mode,owner,i)==read(new,mode,owner,i))
            hits=hits+1
        end
    end
end
assert(hits==430)
print("PASS signature method fallback, owner and child order, reads interrupted at each step",hits)

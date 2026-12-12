-- Run against the adapter that the preload actually produced. No SDK is needed.
local typed_source = raw[adapter]
if not input[adapter]:find("count == 0", 1, true) then
    assert(not typed_source:find("__wmp_try_names", 1, true))
    print("PASS different native signature kept its own reader")
else
    assert(typed_source:find("__wmp_try_names", 1, true))
    local function run(source, mode)
        local typed, resolved, data = 0, 0, {}
        local callbacks, counts, owners = {}, {mesh=0}, {}
        local methods, pending = {}, true
        methods.get_GameObject = function(n) return n end
        methods.get_Name = function(n)
            if pending and n.addr==4 and mode=="nested" then
                pending=false
                assert(callbacks.read(callbacks.other)=="Player_Face")
            end
            return n.name
        end
        methods["getComponent(System.Type)"] = function(n, ty)
            assert(ty=="via.render.Mesh")
            return n.mesh
        end
        methods.get_BlendShapeChannelNum = function(m)
            if pending and mode=="throw" then pending=false; error("component retired") end
            return m.num
        end
        local api = {
            typeof=function(name) return name end,
            find_type_definition=function()
                resolved=resolved+1
                if mode=="missing" then return nil end
                return {get_method=function(_, key)
                    local action=assert(methods[key])
                    return {call=function(_, ...) typed=typed+1; return action(...) end}
                end}
            end,
        }
        local old=sdk
        sdk=api
        local read=signature(source, counts, owners)
        callbacks.read=read
        local function node(id, name)
            return {addr=id, name=name, get_address=function(n) return n.addr end,
                call=function(n,k)
                    if k=="get_Next" then return n.next end
                    if k=="get_Child" then return n.child end
                    assert(k=="get_BlendShapeChannelNum")
                    return n.num
                end}
        end
        local root=node(1,"root")
        callbacks.other=node(800,"other")
        callbacks.other.child=node(801,"Player_Face")
        local first, slot, plain=node(2,"npc_face"),node(4,"ch03_004"),node(5,"unknown")
        root.child=first
        first.next,slot.next,plain.next=slot,plain,node(6,"Player_Face_extra")
        local mesh=node(7,"mesh")
        slot.mesh=mesh
        local function sample() data[#data+1]=read(root) end
        for _,n in ipairs{0,3,0} do
            mesh.num=n
            for i=1,7 do sample() end
        end
        slot.mesh=nil
        for i=1,7 do sample() end
        first.addr,slot.addr=11,13
        sample()
        slot.next=nil
        sample()
        root.child=nil
        sample()
        sdk=old
        return table.concat(data, ";"),typed,resolved
    end
    local stock=run(input[adapter],"stock")
    for _,mode in ipairs{"typed","missing","throw","nested"} do
        local value,calls,lookups=run(typed_source,mode)
        assert(stock==value,mode)
        if mode=="missing" then assert(calls==0 and lookups==1)
        else assert(calls>0 and lookups==4) end
    end
    print("PASS typed and legacy signatures, component removal, channel change, reentry, unavailable method, partial failure")
end

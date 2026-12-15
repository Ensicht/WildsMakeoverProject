-- Reuse per-depth key lists only for the actor scan's plain tables.
do
    local function check_util(get)
        local doc, cap = get("ShapeKeySystem_Core.Util"), {}
        local fn = member(doc, "signature", cap)
        params(doc, fn, cap, "input")
        local body = find(doc, [=[
            local @kind = type(@input)
            if @kind == "table" then
                local @keys = {}
                for @k in pairs(@input) do @keys[#@keys + 1] = tostring(@k) end
                table.sort(@keys)
                local @parts = {}
                for @ignore, @key in ipairs(@keys) do
                    local @x = @input[@key]
                    if @x == nil then @x = @input[tonumber(@key)] end
                    @parts[#@parts + 1] = @key .. "=" .. @api.signature(@x)
                end
                return "{" .. table.concat(@parts, ",") .. "}"
            elseif @kind == "number" then
                return string.format("%.6g", @input)
            end
            return tostring(@input)
        ]=], cap, fn)
        assert(body.first == fn.first and body.last == fn.last, "actor signature changed")
    end

    local function patch(get, plan)
        check_util(get)
        local name = names.actors
        local doc, v = get(name), {}
        local decl = import(doc, "ShapeKeySystem_Core.Util", "util", v)
        assert(not doc.occurrences.__wmp_actor_signature)
        local token = find(doc, "local @token = @raw.psig .. @util.signature({profile = @id, binding = @binding and @binding.data,", v)
        local flags = find(doc, "@util.signature(@options.expression), @util.signature(@options.eyes),", v)
        assert(token.first > decl.last and flags.first > decl.last)
        add(plan, name, doc, "after", decl, [==[
local __wmp_actor_signature
do
    local signature_original = @util.signature
    local concat,sort,format=table.concat,table.sort,string.format
    local kind,as_text,as_number,bare=type,tostring,tonumber,getmetatable
    local buffers,free={},{}
    local active=false
    local function emit(v,d,p)
        local t=kind(v)
        if t=="number" then
            free[p]=format("%.6g",v)
        elseif t=="string" then
            free[p]=v
        elseif t=="table" and bare(v)==nil then
            local keys=buffers[d]
            if not keys then keys={};buffers[d]=keys end
            local n=0
            for k in next,v do
                local kt=kind(k)
                if kt~="string" and kt~="number" then return end
                n=n+1
                keys[n]=kt=="string" and k or as_text(k)
            end
            if n>1 then sort(keys) end
            free[p]="{"
            p=p+1
            for i=1,n do
                local k=keys[i]
                keys[i]=nil
                local x=v[k]
                if x==nil then x=v[as_number(k)] end
                if i>1 then free[p]=",";p=p+1 end
                free[p],free[p+1]=k,"="
                p=emit(x,d+1,p+2)
                if not p then return end
            end
            free[p]="}"
        elseif t=="nil" or t=="boolean" then
            free[p]=as_text(v)
        else return end
        return p+1
    end
    local function assemble(v)
        local n=emit(v,1,1)
        if n then
            local key=concat(free,"",1,n-1)
            for i=1,n-1 do free[i]=nil end
            return key
        end
    end
    local function current_signature(v)
        if active or @util.signature~=signature_original then return @util.signature(v) end
        active=true
        local success,value=pcall(assemble,v)
        active=false
        if success and value then return value end
        buffers,free={},{}
        return @util.signature(v)
    end
    __wmp_actor_signature = current_signature
end
]==], v)
        add(plan, name, doc, "replace", token, [=[
local @token = @raw.psig .. __wmp_actor_signature({profile = @id, binding = @binding and @binding.data,
]=], v)
        add(plan, name, doc, "replace", flags, "__wmp_actor_signature(@options.expression), __wmp_actor_signature(@options.eyes),", v)
    end
    M.features[#M.features+1] = {
        id="actor_signature_buffer", modules={names.actors}, after_patches=true,
        requires={"compact_neutral_capture"}, patch=patch,
    }
end

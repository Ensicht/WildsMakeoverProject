local source, helper=...
local compute=assert(load(source,"=weights","t"))().compute
local fn=assert(load(helper.."\nreturn __wmp_recycle_work","=rebind","t"))()
local function signal(ctx)return ctx.P.sample end
local function zero(x)return not next(x.W)and not next(x.V)and (not x.__wmp_sks_pose or not next(x.__wmp_sks_pose))end
local function init(face,root,p)
 return {face=face,parent=root,primary=false,__wmp_actor_root=333,W={},V={},targets={{count=43,stable=3}},
    __wmp_sks_pose=p and {} or nil,__wmp_sks_outfit_plan=p and {}or nil}
end
local function fill(r,amount,base)
    assert(zero(r))
    for i=1,amount do r.W[i],r.V[i]=i*.5+base,(i%7)-.5 end
    if r.__wmp_sks_pose then for i=1,10 do r.__wmp_sks_pose["key"..i]=base+i end end
end

local face,root={},{}
do
 local n=0
 for amount=1,384 do
    for _,p in ipairs({true,false})do
        for mode=0,11 do
            local a=init(face,root,p)
            local b=init(face,root,p)
            fill(a,amount,mode)
            local old=a.W
            local skip=mode>2
            if mode==1 then a.W[0]=true;a.V.extra=-3
            elseif mode==2 and amount>2 then a.W[2]=nil;a.V[2]=nil
            elseif mode==3 then a.face={}
            elseif mode==4 then b.parent={}
            elseif mode==5 then b.primary=true
            elseif mode==6 then b.W[1]=3
            elseif mode==7 then a.__wmp_actor_root=334
            elseif mode==8 then setmetatable(a.V,{__metatable=false})
            elseif mode==9 then b.V={3}
            elseif mode==10 then b.__wmp_sks_pose={1}
            elseif mode==11 then a.V=a.W end
            fn(b,a)
            if skip then assert(old~=b.W and a.W==old and old[1]==.5+mode)
            else
                assert(b.W==old and zero(b)and zero(a))
                local c=init(face,root,p)
                local prog={channels={},order={},n=amount}
                local gains,forced={},{}
                for j=1,amount do
                    prog.channels[j]={fn=signal};prog.order[j]=amount+1-j
                    gains[j]=j*.001;forced[j]=(j%7==0)
                end
                local function write(what,number)
                    local values=what.__wmp_sks_pose or {}
                    values.sample=number
                    compute(prog,what,values,gains,forced,true,.15,17,20)
                end
                for sample=1,2 do
                    write(b,sample);write(c,sample)
                    for k=1,amount do
                        assert(b.W[k]==c.W[k] and b.V[k]==c.V[k])
                    end
                end
                assert(zero(a))
            end
            n=n+1
        end
    end
 end
 assert(n==9216)
end
print(9216)

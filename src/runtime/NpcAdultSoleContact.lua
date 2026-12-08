-- Property lookup belongs to completed equipment assembly, never to the frame loop.
local Contact = {}

local names = {"Foot","Instep","Toe"}
local function box_vertical_range(pose, bounds, scale)
    local q=pose.q
    local x=2*(q.x*q.y+q.z*q.w)
    local y=1-2*(q.x*q.x+q.z*q.z)
    local z=2*(q.y*q.z-q.x*q.w)
    local lo,hi=bounds.lo,bounds.hi
    local ax,bx=x*lo.x,x*hi.x
    local ay,by=y*lo.y,y*hi.y
    local az,bz=z*lo.z,z*hi.z
    local low=math.min(ax,bx)+math.min(ay,by)+math.min(az,bz)
    local high=math.max(ax,bx)+math.max(ay,by)+math.max(az,bz)
    return pose.p.y+scale*low,pose.p.y+scale*high
end

function Contact.measure(args)
    local scale = args.read(args.transform,"get_Scale")
    local height = scale and scale.y
    if not (height and height>0 and height<math.huge) then return end
    local catalog = args.catalog[args.body]
    local match = catalog and catalog.rig==args.rig_key
    local bounds, packed_paths, known = {}, nil, false
    local function add_support(support)
        if support and (next(support.L or {}) or next(support.R or {})) then
            bounds[#bounds+1]=support
            return true
        end
    end
    for _,part in ipairs(args.parts) do
        local uri=args.path(part.mesh,"getMesh")
        local name=uri and uri:gsub("%.241111606$","")
        if name and name~="" then
            local _,_,_,_,support,loose=args.palette(name,true)
            if add_support(support) then
                if catalog and catalog.sources[name] then known=true else match=false end
            elseif not loose and part.adult_sole and args.packed_palette then
                packed_paths = packed_paths or {}
                packed_paths[#packed_paths+1] = name
            end
        end
    end
    if match and known then return catalog.metres,"measured_vertices" end
    local from_pak = false
    if #bounds == 0 and packed_paths then
        local pending
        -- 仅补没有散装覆盖、且参与鞋底映射的网格。外观包的实测结果优先。
        for _, path in ipairs(packed_paths) do
            local support, status = args.packed_palette(path)
            if status == "pending" then pending = true end
            add_support(support)
        end
        if pending then return nil,"packed_sole_pending" end
        from_pak = #bounds > 0
    end
    if #bounds==0 then return end

    -- For a newly installed shoe, project its actual skin bounds into the
    -- same Hunter reference pose. A subsequent library bake uses its vertices.
    local function joint(name)
        return args.read(args.transform,"getJointByName(System.String)",name)
    end
    local function scaled(v)
        return {x=v.x*height,y=v.y*height,z=v.z*height}
    end

    local floor=args.read(args.transform,"get_Position")
    if not (floor and floor.y) then return end
    local lift, shoe_span
    for _,side in ipairs({"L","R"}) do
        local ankle=joint(side.."_Foot")
        local p,q=args.read(ankle,"get_Position"),args.read(ankle,"get_Rotation")
        local instep=args.read(joint("WMP_"..side.."_SoleFront"),"get_BaseLocalPosition")
        local toe=args.read(joint("WMP_"..side.."_SoleToe"),"get_BaseLocalPosition")
        if not (p and q and instep and toe) then return end
        local reference=args.sole.reference(args.reference[side],scaled(instep),scaled(toe))
        local poses=args.sole.fit(reference,{p=p,q=q})
        if not poses then return end
        local lowest, highest
        for _,row in ipairs(bounds) do
            local foot=row[side] or {}
            for i,name in ipairs(names) do
                if foot[name] then
                    local low,high=box_vertical_range(poses[i],foot[name],height)
                    if low==low and math.abs(low)<math.huge and high==high and math.abs(high)<math.huge then
                        lowest=math.min(lowest or low,low)
                        highest=math.max(highest or high,high)
                    end
                end
            end
        end
        if lowest then
            local side_lift=floor.y-lowest
            if not lift or side_lift>lift then
                lift=side_lift
                shoe_span=math.max(highest,p.y)-math.min(lowest,p.y)
            end
        end
    end
    if not lift then return end
    -- 装备就绪仍可能采到悬空的脚踝。修鞋底接触面时，以当前套装的
    -- 鞋形和脚踝包络为依据，超出整只鞋的校正量交回装配队列重采。
    if math.abs(lift)>shoe_span then return nil,"skin_bounds_off_ground" end
    return lift/height,from_pak and "packed_skin_bounds" or "skin_bounds"
end

return Contact

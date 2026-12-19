#pragma once
// 组合已有的批读、双腿求解和批写。中间只保留数值。髋位仍由原 Lua 在同一时点发起。
// 角色、关节和构建代次仍由现役绑定管理，换装后不跨对象复用输出。
#include "JointWrite.hpp"
#include "LinkedNumeric.hpp"

namespace wmp::linked_drive {
using namespace joint_batch;
namespace math = leg_math;
namespace io = linked_numeric;
namespace write = proxy_write;
// 每个驱动读取当前位置和旋转，只有髋再多取一个局部位置。
inline constexpr unsigned drivers=11, width=2*drivers+1;
using Sample=ReadBatch<width>;
struct Work {
    math::Rig rig{};
    write::MethodsForWrite methods{};
    math::Pair pose{};
    // 仍由 Lua 的髋、两侧与代理绑定持有关节。这里只在同一绑定内复用读取次序。
    std::array<Object,width> source{};
    std::array<unsigned,width> fields{};
    std::array<Object,write::total> targets{};
    bool has_hip{}, ready{}, can_lift{};
};

inline bool collect(lua_State* l,int index,Sample& b,bool hip) {
    if (!plain(l,index) || lua_rawlen(l,index)!=drivers) return false;
    for (unsigned i=1;i<=drivers;++i) {
        lua_rawgeti(l,index,i);
        auto target=static_cast<Object>(pointer(l,-1));
        lua_pop(l,1);
        if (!target) return false;
        const int n=(i==1 && hip) ? 3 : 2;
        for (int slot=0;slot<n;++slot) {
            b.joints[b.count]=target;
            b.slots[b.count++]=slot;
        }
    }
    return true;
}
inline Work* work(lua_State* l) {
    const int value=lua_upvalueindex(io::Data);
    if (lua_type(l,value)!=LUA_TUSERDATA || lua_rawlen(l,value)!=sizeof(Work)) return nullptr;
    return static_cast<Work*>(lua_touserdata(l,value));
}

// 与 Lua 的 write_lift 同序。代次仍由本帧所有权检查确认，骨架退役后不复用任何关节。
// 返回空值时尚未写入。提交出错即结束，不得再从另一条路径写一次。
inline int raise_hip(lua_State* l) {
    auto w=work(l);
    const auto a=sdk;
    math::Vec base{};
    double amount{};
    if (!w || !w->ready || !w->can_lift || !available(a) || lua_gettop(l)!=4
        || !io::number(l,1,base.x) || !io::number(l,2,base.y) || !io::number(l,3,base.z)
        || !io::number(l,4,amount) || amount<=0.) return 0;
    w->can_lift=false;
    const auto root=static_cast<Object>(pointer(l,lua_upvalueindex(2)));
    const auto parent=static_cast<Object>(pointer(l,lua_upvalueindex(3)));
    const auto m=w->methods;
    if (!root || !parent || root==parent) return 0;
    ReadBatch<1> b{};
    b.db=m.db;
    b.count=1;
    b.joints[0]=parent;
    b.slots[0]=1;
    bool valid{};
    try {
        const auto check=[&]{return b.run(a,false) && !invalid(a,root,m.joint);};
        if (!visibility::memory_guard(check,&valid) || !valid) return 0;
    } catch (...) {return 0;}
    const auto& q=b.values[0];
    const auto out=base+math::rotate({-double(q[0]),-double(q[1]),-double(q[2]),double(q[3])},{0.,amount,0.});
    if (!math::finite(out)) return 0;
    alignas(16) float xyz[4]{float(out.x),float(out.y),float(out.z),0.f};
    for (float x:xyz) if (!std::isfinite(x)) return 0;
    bool ok{};
    try {
        const auto apply=[&]{return write::set_value(a,root,m.position,xyz);};
        if (!visibility::memory_guard(apply,&ok)) ok=false;
    } catch (...) {ok=false;}
    if (!ok) {
        w->ready=false;
        return luaL_error(l,"Invoke threw an exception");
    }
    // 保留与 Lua 相同的双精度记忆值。下帧按原误差判定是否仍是上次的抬升。
    lua_pushnumber(l,out.x);lua_pushnumber(l,out.y);lua_pushnumber(l,out.z);
    return 3;
}

inline int calculate(lua_State* l) {
    auto w=work(l);
    if (!w) return 0;
    w->ready=false;
    const auto a=sdk;
    Sample inputs{};
    inputs.db=w->methods.db;
    math::Frame f{};
    f.lift=w->has_hip;
    if (lua_gettop(l)!=4 || !available(a) || !io::number(l,2,f.scale) || f.scale<=0) return 0;
    if (lua_isboolean(l,1) && lua_toboolean(l,1)) {
        inputs.joints=w->source;
        inputs.slots=w->fields;
        inputs.count=2*drivers+unsigned(f.lift);
    } else if (!collect(l,1,inputs,f.lift)) return 0;
    bool done{};
    try {
        const auto sample=[&]{return inputs.run(a,false);};
        if (!visibility::memory_guard(sample,&done)||!done) return 0;
    } catch (...) {return 0;}
    const auto v=[&](int i)->math::Vec {
        const auto& p=inputs.values[i];
        return {p[0],p[1],p[2]};
    };
    const auto pose=[&](int i)->math::Transform {
        const auto& q=inputs.values[i+1];
        return {v(i),{q[0],q[1],q[2],q[3]}};
    };
    f.hip=pose(0);
    int i=f.lift?3:2;
    for (auto& side:f.drivers.leg) for (int slot:{0,1,2,3,5}) {
        side[slot]=pose(i);
        i+=2;
    }
    math::Vec current{};
    if (f.lift) {
        current=v(2);
        if (!lua_isnil(l,3)) {
            math::Vec written{};
            lua_pushvalue(l,3);
            if (!plain(l,-1) || !io::get(l,io::Kx,written.x)
                || !io::get(l,io::Ky,written.y) || !io::get(l,io::Kz,written.z)) return 0;
            lua_pop(l,1);
            if (math::length(current-written)<1e-5 && !io::number(l,4,f.offset)) return 0;
        }
    }
    double lift{};
    if (!math::walk(w->rig,f,w->pose,lift)) return 0;
    w->ready=true;
    w->can_lift=f.lift;
    lua_pushnumber(l,lift);
    if (!f.lift) return 1;
    lua_pushnumber(l,current.x);lua_pushnumber(l,current.y);lua_pushnumber(l,current.z);
    return 4;
}
inline bool convert(const math::Pair& source,write::Frame& frame) {
    const auto assign=[](float& slot,double value) {
        if (!std::isfinite(value) || std::abs(value)>FLT_MAX) return false;
        slot=static_cast<float>(value);
        return true;
    };
    unsigned at=0;
    for (const auto& side:source.leg) for (const auto& pose:side) {
        auto& result=frame.values[at++];
        auto& p=result.position;
        auto& q=result.rotation;
        if (!assign(p[0],pose.p.x)||!assign(p[1],pose.p.y)||!assign(p[2],pose.p.z)
            ||!assign(q[0],pose.q.x)||!assign(q[1],pose.q.y)||!assign(q[2],pose.q.z)
            ||!assign(q[3],pose.q.w)) return false;
    }
    return true;
}
inline int submit(lua_State* l) {
    auto w=work(l);
    if (!w || !w->ready || lua_gettop(l)!=2) return luaL_error(l,"Missing current linked pose");
    w->ready=false;
    write::Frame frame{};
    const auto a=sdk;
    const auto m=w->methods;
    bool ready{};
    const bool bound=lua_isboolean(l,1) && lua_toboolean(l,1);
    if (bound) frame.objects=w->targets;
    if (available(a) && (bound || write::collect_joints(l,frame)) && convert(w->pose,frame)) {
        try {
            const auto check=[&]{return write::current(a,frame,m);};
            if (!visibility::memory_guard(check,&ready)) ready=false;
        } catch (...) {ready=false;}
    }
    // 只有尚未提交任何代理时，才能把这份数值还原为旧格式，转给原有写入路径。
    if (!ready) {
        if (!io::store(l,2,w->pose)) return luaL_error(l,"Invalid linked pose buffer");
        lua_pushboolean(l,0);
        return 1;
    }
    bool complete{};
    try {
        const auto commit=[&]{return write::commit(a,frame,m);};
        if (!visibility::memory_guard(commit,&complete)) complete=false;
    } catch (...) {complete=false;}
    if (!complete) return luaL_error(l,"Invoke threw an exception");
    lua_pushboolean(l,1);
    return 1;
}
inline int bind(lua_State* l) {
    const auto a=sdk;
    const bool extra=lua_gettop(l)==7;
    if ((!extra && lua_gettop(l)!=6) || !available(a) || !plain(l,4)
        || !lua_isboolean(l,5) || !lua_isboolean(l,6)) return 0;
    const auto owner=static_cast<Object>(pointer(l,2));
    Work d{};
    d.rig.ankle=lua_toboolean(l,5)!=0;
    d.has_hip=lua_toboolean(l,6)!=0;
    io::Numbers values{l,4};
    Sample b{};
    b.owner=owner;
    write::Frame frame{};
    if (!owner || (d.has_hip && !d.rig.ankle) || !values.leg(d.rig.side[0])
        || !values.leg(d.rig.side[1]) || lua_rawlen(l,4)!=static_cast<size_t>(values.next)
        || !write::collect_joints(l,frame) || !collect(l,3,b,d.has_hip)) return 0;
    bool ready{};
    try {
        const auto check=[&]{
            return b.run(a,true) && write::prepare(a,frame,owner,d.methods) && b.db==d.methods.db;
        };
        if (!visibility::memory_guard(check,&ready)||!ready) return 0;
    } catch (...) {return 0;}
    const auto parent=extra && d.has_hip ? static_cast<Object>(pointer(l,7)) : nullptr;
    bool paired{};
    if (parent && parent!=b.joints[0]) {
        ReadBatch<1> check{};
        check.count=1;
        check.joints[0]=parent;
        check.owner=owner;
        try {
            const auto inspect=[&]{return check.run(a,true) && check.db==b.db;};
            if (!visibility::memory_guard(inspect,&paired)) paired=false;
        } catch (...) {paired=false;}
    }
    d.source=b.joints;
    d.fields=b.slots;
    d.targets=frame.objects;
    new (lua_newuserdatauv(l,sizeof(Work),0)) Work(d);
    const int data=lua_gettop(l);
    for (auto entry:{&calculate,&submit}) {
        lua_pushvalue(l,data);
        lua_pushliteral(l,"p");lua_pushliteral(l,"q");lua_pushliteral(l,"x");
        lua_pushliteral(l,"y");lua_pushliteral(l,"z");lua_pushliteral(l,"w");
        lua_pushcclosure(l,entry,io::Kw);
    }
    if (paired) {
        lua_pushvalue(l,data);
        lua_pushlightuserdata(l,b.joints[0]);
        lua_pushlightuserdata(l,parent);
        lua_pushcclosure(l,raise_hip,3);
    } else lua_pushnil(l);
    // 只有两端都支持时，调用方才用 true 选用这次核对过的关节排列。
    lua_pushboolean(l,1);
    return 4;
}
}
extern "C" __declspec(dllexport) int wmp_linked_drive(lua_State* l) {
    return wmp::linked_drive::bind(l);
}

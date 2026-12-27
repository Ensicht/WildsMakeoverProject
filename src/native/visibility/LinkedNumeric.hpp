#pragma once
#include "LowerBodyMath.hpp"
#include <new>

namespace wmp::linked_numeric {
using namespace leg_math;
using joint_batch::plain;

// 绑定时从固定顺序的标量表读入两条腿。表内不含关节、组件、地址或角色标识。
struct Numbers {
    lua_State* l;
    int index;
    int next{};
    bool any_error{};
    double scalar() {
        const bool good=lua_rawgeti(l,index,++next)==LUA_TNUMBER;
        const double v=good?lua_tonumber(l,-1):0;
        lua_pop(l,1);
        if (!good||!std::isfinite(v)) any_error=true;
        return v;
    }
    Vec vector() { return {scalar(),scalar(),scalar()}; }
    Quat rotation() { return {scalar(),scalar(),scalar(),scalar()}; }
    bool leg(Leg& s) {
        s.socket=vector();s.basis=rotation();
        for (auto& t:s.bind) t={vector(),rotation()};
        for (auto& v:s.lateral) v=vector();
        for (auto& v:s.axis) v=vector();
        s.lower=vector(); s.distal=vector(); s.foot=rotation();
        s.height=scalar();s.a=scalar();s.b=scalar();s.c=scalar();
        return !any_error&&s.a>0&&s.b>0&&s.c>0;
    }
};
enum Key { Data=1,Kp,Kq,Kx,Ky,Kz,Kw };
inline bool get(lua_State* l, int key,double& v) {
    lua_pushvalue(l,lua_upvalueindex(key));
    const bool valid=lua_rawget(l,-2)==LUA_TNUMBER;
    if (valid) v=lua_tonumber(l,-1);
    lua_pop(l,1);
    return valid&&std::isfinite(v);
}
inline bool vector(lua_State* l,int index,int slot,Vec& p) {
    lua_rawgeti(l,index,slot);
    const bool good=plain(l,-1)&&get(l,Kx,p.x)&&get(l,Ky,p.y)&&get(l,Kz,p.z);
    lua_pop(l,1);
    return good;
}
inline bool rotation(lua_State* l,int index,int slot,Quat& q) {
    lua_rawgeti(l,index,slot);
    const bool good=plain(l,-1)&&get(l,Kx,q.x)&&get(l,Ky,q.y)&&get(l,Kz,q.z)&&get(l,Kw,q.w);
    lua_pop(l,1);
    return good;
}
inline bool read_frame(lua_State* l,int index,Frame& f) {
    // 输入只来自这次完整的关节批读。可选的局部髋位仍交给 Lua 处理抬升的归属。
    if (!plain(l,index)) return false;
    const auto n=lua_rawlen(l,index);
    if (n!=22&&n!=23) return false;
    f.lift=n==23;
    if (!vector(l,index,1,f.hip.p)||!rotation(l,index,2,f.hip.q)) return false;
    int at=f.lift?4:3;
    for (auto& leg:f.drivers.leg) for (int k:{0,1,2,3,5}) {
        if (!vector(l,index,at,leg[k].p)||!rotation(l,index,at+1,leg[k].q)) return false;
        at+=2;
    }
    return true;
}
inline void put(lua_State* l,int key,double v) {
    lua_pushvalue(l,lua_upvalueindex(key));lua_pushnumber(l,v);lua_rawset(l,-3);
}
inline bool transform(lua_State* l,const Transform& t) {
    if (!plain(l,-1)) return false;
    lua_pushvalue(l,lua_upvalueindex(Kp));lua_rawget(l,-2);
    if (!plain(l,-1)) return false;
    put(l,Kx,t.p.x);put(l,Ky,t.p.y);put(l,Kz,t.p.z);
    lua_pop(l,1);
    lua_pushvalue(l,lua_upvalueindex(Kq));lua_rawget(l,-2);
    if (!plain(l,-1)) return false;
    put(l,Kx,t.q.x);put(l,Ky,t.q.y);put(l,Kz,t.q.z);put(l,Kw,t.q.w);
    lua_pop(l,1);
    return true;
}
inline bool store(lua_State* l,int index,const Pair& out) {
    if (!plain(l,index)) return false;
    for (int i=0;i<2;++i) {
        lua_rawgeti(l,index,i+1);
        if (!plain(l,-1)) return false;
        for (int j=0;j<6;++j) {
            lua_rawgeti(l,-1,j+1);
            if (!transform(l,out.leg[i][j])) return false;
            lua_pop(l,1);
        }
        lua_pop(l,1);
    }
    return true;
}
inline bool number(lua_State* l,int i,double& v) {
    if (lua_type(l,i)!=LUA_TNUMBER) return false;
    v=lua_tonumber(l,i);
    return std::isfinite(v);
}
inline int solve(lua_State* l) {
    if (lua_gettop(l)!=4||lua_type(l,lua_upvalueindex(Data))!=LUA_TUSERDATA
        ||lua_rawlen(l,lua_upvalueindex(Data))!=sizeof(Rig)) return 0;
    const auto* rig=static_cast<const Rig*>(lua_touserdata(l,lua_upvalueindex(Data)));
    Frame frame{};
    if (!rig||!number(l,2,frame.scale)||!(frame.scale>0)||!number(l,3,frame.offset)
        ||!read_frame(l,1,frame)||(frame.lift&&!rig->ankle)) return 0;
    Pair out{};
    double lift{};
    if (!walk(*rig,frame,out,lift)||!store(l,4,out)) return 0;
    lua_pushnumber(l,lift);
    return 1;
}
inline int bind(lua_State* l) {
    if (lua_gettop(l)!=2||!plain(l,1)||lua_type(l,2)!=LUA_TBOOLEAN) return 0;
    Rig rig{};
    rig.ankle=lua_toboolean(l,2)!=0;
    Numbers data{l,1};
    if (!data.leg(rig.side[0])||!data.leg(rig.side[1])||lua_rawlen(l,1)!=static_cast<size_t>(data.next)) return 0;
    new (lua_newuserdatauv(l,sizeof(Rig),0)) Rig(rig);
    lua_pushliteral(l,"p");lua_pushliteral(l,"q");lua_pushliteral(l,"x");
    lua_pushliteral(l,"y");lua_pushliteral(l,"z");lua_pushliteral(l,"w");
    lua_pushcclosure(l,solve,Kw);
    return 1;
}
}
extern "C" __declspec(dllexport) int wmp_linked_walk(lua_State* l) {
    return wmp::linked_numeric::bind(l);
}

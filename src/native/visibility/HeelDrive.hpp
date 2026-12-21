#pragma once
// 保持 NpcAdultSolePose 的乘加顺序。只给本次样本有效、两只鞋都能提交的绑定使用。
#include "JointRotation.hpp"
#include "PoseOwner.hpp"
#include "LowerBodyMath.hpp"
namespace wmp::heel_drive {
using namespace joint_batch;
using Q=leg_math::Quat;
using Shoes=ReadBatch<2>;
struct Axis { double x{},z{}; };
inline bool heading(Q q,Axis& out) {
    double x=1.-2.*(q.y*q.y+q.z*q.z);
    double z=2.*(q.x*q.z-q.y*q.w);
    double len=std::sqrt(x*x+z*z);
    if (len<=1e-8) {
        x=1.-2.*(q.x*q.x+q.y*q.y);
        z=-2.*(q.x*q.z+q.y*q.w);
        len=std::sqrt(x*x+z*z);
    }
    if (!(len>0. && std::isfinite(len))) return false;
    out={x/len,z/len};
    return true;
}
inline Q multiply(Q a,Q b) {
    return {a.w*b.x+a.x*b.w+a.y*b.z-a.z*b.y,
            a.w*b.y+a.y*b.w+a.z*b.x-a.x*b.z,
            a.w*b.z+a.z*b.w+a.x*b.y-a.y*b.x,
            a.w*b.w-a.x*b.x-a.y*b.y-a.z*b.z};
}
inline bool calculate(const std::array<float,4>& values,Q ref,body_rotation::Quaternion& out) {
    const Q q{values[0],values[1],values[2],values[3]};
    if (!(q.x*q.x+q.y*q.y+q.z*q.z+q.w*q.w>0.)) return false;
    Axis a,b;
    if (!heading(ref,a)||!heading(q,b)) return false;
    const double half=std::atan2(a.z*b.x-a.x*b.z,a.x*b.x+a.z*b.z)*.5;
    const auto turn=multiply({0.,std::sin(half),0.,std::cos(half)},ref);
    const auto v=multiply(leg_math::inv(q),turn);
    if (!leg_math::finite(v) || std::abs(v.x)>FLT_MAX || std::abs(v.y)>FLT_MAX
        || std::abs(v.z)>FLT_MAX || std::abs(v.w)>FLT_MAX) return false;
    out={{static_cast<float>(v.x),static_cast<float>(v.y),static_cast<float>(v.z),static_cast<float>(v.w)}};
    return true;
}
inline bool ankles(lua_State* l,int index,Shoes& b) {
    if (!plain(l,index)||lua_rawlen(l,index)!=2) return false;
    b.count=2;
    for (int i=0;i<2;++i) {
        lua_rawgeti(l,index,i+1);
        b.joints[i]=static_cast<Object>(pointer(l,-1));
        lua_pop(l,1);
        if (!b.joints[i]) return false;
        b.slots[i]=1;
    }
    return true;
}
enum Field { Db=1,Joint,Setter,X,Y,Z,W,Root,Motion,Epoch, LFoot,RFoot,LHeel,RHeel };
// 绑定时只保留 SDK 确认过的四个槽位。Lua 原有闭包持有角色、动作和关节。
// 每次提交仍检查当前根和骨架代次，两只脚的参考值和姿态均读取本帧数据。
inline bool read_owner(lua_State* l,int root,int motion,int epoch,pose_owner::Sample& actor) {
    if (!lua_isinteger(l,epoch)) return false;
    const auto n=lua_tointeger(l,epoch);
    if (n<0 || static_cast<unsigned long long>(n)>UINT32_MAX) return false;
    actor.root=static_cast<Object>(pointer(l,root));
    actor.motion=static_cast<Object>(pointer(l,motion));
    actor.expected=static_cast<std::uint32_t>(n);
    return actor.root && actor.motion;
}
inline bool reference(lua_State* l,int index,Q& q) {
    if (!plain(l,index)) return false;
    double* fields[]{&q.x,&q.y,&q.z,&q.w};
    for (int i=0;i<4;++i) {
        lua_pushvalue(l,lua_upvalueindex(X+i));
        // 整数乘零的符号由 Lua 决定，保留原解算路径。
        if (lua_rawget(l,index)!=LUA_TNUMBER || lua_isinteger(l,-1)) return false;
        *fields[i]=lua_tonumber(l,-1);
        lua_pop(l,1);
    }
    return leg_math::finite(q);
}
template<bool owned>
inline int run(lua_State* l) {
    const auto a=sdk;
    Q refs[2]{};
    Shoes b{};
    body_rotation::Frame f{};
    pose_owner::Sample actor{};
    using pose_owner::Outcome;
    Outcome state{Outcome::Ready};
    if (lua_gettop(l)!=(owned?2:4) || !available(a)
        || !reference(l,owned?1:3,refs[0]) || !reference(l,owned?2:4,refs[1])) return 0;
    if constexpr (owned) {
        if (!read_owner(l,lua_upvalueindex(Root),lua_upvalueindex(Motion),lua_upvalueindex(Epoch),actor)) return 0;
        b.count=f.count=2;
        for (int i=0;i<2;++i) {
            b.joints[i]=static_cast<Object>(pointer(l,lua_upvalueindex(LFoot+i)));
            b.slots[i]=1;
            f.joints[i]=static_cast<Object>(pointer(l,lua_upvalueindex(LHeel+i)));
        }
    } else if (!ankles(l,2,b) || !body_rotation::collect_joints(l,f) || f.count!=2) return 0;
    b.db=static_cast<Database>(pointer(l,lua_upvalueindex(Db)));
    const body_rotation::Metadata m{b.db,static_cast<Type>(pointer(l,lua_upvalueindex(Joint))),
        static_cast<Method>(pointer(l,lua_upvalueindex(Setter)))};
    unsigned missing{};
    bool ready{};
    try {
        const auto check=[&]{
            if constexpr (owned) {
                state=actor.check(a);
                if (state!=Outcome::Ready) return false;
            }
            if (!b.run(a,false)) {
                if (b.reason && (std::string_view(b.reason)=="invoke" || std::string_view(b.reason)=="nonfinite")) missing=b.at;
                return false;
            }
            for (unsigned i=0;i<2;++i) {
                if (!calculate(b.values[i],refs[i],f.rotations[i])) {missing=i+1;return false;}
            }
            return body_rotation::current(a,f,m);
        };
        if (!visibility::memory_guard(check,&ready)) return 0;
    } catch (...) {return 0;}
    if (!ready) {
        if (state==Outcome::Retired || state==Outcome::Rebuild) {
            lua_pushboolean(l,0);
            if (state==Outcome::Retired) lua_pushliteral(l,"retired");
            else lua_pushliteral(l,"rebind");
            return 2;
        }
        if (!missing) return 0;
        lua_pushboolean(l,0);lua_pushinteger(l,missing);return 2;
    }
    bool complete{};
    try {
        const auto apply=[&]{
            proxy_write::JointCommands pair(a,nullptr,m.rotation);
            return pair.send<true>(f.joints[0],m.rotation,f.rotations[0].xyzw)
                && pair.send<true>(f.joints[1],m.rotation,f.rotations[1].xyzw);
        };
        if (!visibility::memory_guard(apply,&complete)) complete=false;
    } catch (...) {complete=false;}
    if (!complete) return luaL_error(l,"Invoke threw an exception");
    lua_pushboolean(l,1);return 1;
}
inline int bind(lua_State* l) {
    const auto a=sdk;
    Shoes b{};
    body_rotation::Frame targets{};
    const bool owned=lua_gettop(l)==6;
    pose_owner::Sample actor{};
    if (owned && !read_owner(l,4,5,6,actor)) return 0;
    if ((!owned && lua_gettop(l)!=3) || !available(a) || !body_rotation::collect_joints(l,targets)
        || targets.count!=2 || !ankles(l,3,b)) return 0;
    b.owner=static_cast<Object>(pointer(l,2));
    if (!b.owner) return 0;
    body_rotation::Metadata m{};
    bool ready{};
    try {
        const auto check=[&]{
            return b.run(a,true) && body_rotation::prepare(a,targets,b.owner,m) && b.db==m.db;
        };
        if (!visibility::memory_guard(check,&ready)||!ready) return 0;
    } catch (...) {return 0;}
    lua_pushlightuserdata(l,m.db);lua_pushlightuserdata(l,m.joint);lua_pushlightuserdata(l,m.rotation);
    lua_pushliteral(l,"x");lua_pushliteral(l,"y");lua_pushliteral(l,"z");lua_pushliteral(l,"w");
    if (owned) {
        for (int i=4;i<=6;++i) lua_pushvalue(l,i);
        for (auto ankle:b.joints) lua_pushlightuserdata(l,ankle);
        for (unsigned i=0;i<2;++i) lua_pushlightuserdata(l,targets.joints[i]);
        lua_pushcclosure(l,run<true>,RHeel);
        lua_pushboolean(l,1);
        return 2;
    }
    lua_pushcclosure(l,run<false>,W);
    return 1;
}
}
extern "C" __declspec(dllexport) int wmp_heel_drive(lua_State* l) {
    return wmp::heel_drive::bind(l);
}

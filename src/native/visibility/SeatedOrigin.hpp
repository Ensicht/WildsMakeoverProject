#pragma once
#include <cmath>
#include "PoseOwner.hpp"

// 只读地坐演员当前的根位置和朝向，返回标量给原来的动作解算。
// 角色、骨架代次和根所有权由同一帧的 frame_owner 核对，不持有 Transform。
namespace wmp::seated_origin {
using namespace joint_batch;

struct Access {
    Database db{};
    Type transform{};
    Method position{}, rotation{};
    bool load(const Api* a, Database now) {
        if (!now) return false;
        if (db==now) return true;
        const auto v=exact(a,now,"via.vec3"), q=exact(a,now,"via.Quaternion");
        const auto td=a->type_definition;
        if (!v || !q || !td->is_valuetype(v) || !td->is_valuetype(q)
            || td->get_valuetype_size(q)!=16) return false;
        const auto bytes=td->get_valuetype_size(v);
        if (bytes!=12 && bytes!=16) return false;
        const auto tr=exact(a,now,"via.Transform");
        if (!tr) return false;
        const auto p=pose_owner::getter(a,tr,"get_Position",v);
        const auto r=pose_owner::getter(a,tr,"get_Rotation",q);
        if (!p || !r || now!=a->functions->get_tdb()) return false;
        *this={now,tr,p,r};
        return true;
    }
};

inline int read_pair(lua_State* l,const Api* a) {
    if (lua_gettop(l)!=1 || !available(a)) return 0;
    auto tr=static_cast<Object>(pointer(l,1));
    if (!tr) return 0;
    std::array<float,3> p{};
    std::array<float,4> q{};
    bool complete{};
    try {
        const auto read=[&] {
            static thread_local Access methods;
            if (!methods.load(a,a->functions->get_tdb())) return false;
            const auto m=methods;
            return !invalid(a,tr,m.transform)
                && pose_owner::read(a,m.position,tr,p)
                && pose_owner::read(a,m.rotation,tr,q)
                && m.db==a->functions->get_tdb();
        };
        if (!visibility::memory_guard(read,&complete) || !complete) return 0;
    } catch (...) { return 0; }
    for (float v:p) if (!std::isfinite(v)) return 0;
    for (float v:q) if (!std::isfinite(v)) return 0;
    for (float v:p) lua_pushnumber(l,v);
    for (float v:q) lua_pushnumber(l,v);
    return 7;
}
}
extern "C" __declspec(dllexport) int wmp_seated_origin(lua_State* l) {
    return wmp::seated_origin::read_pair(l,sdk);
}

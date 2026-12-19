#pragma once
// 表情距离检查只需要根的当前世界位置。一次取完三个分量，不跨帧保留 Transform。
#include "PoseOwner.hpp"

namespace wmp::expression_point {
using namespace joint_batch;
struct Access {
    Database db{};
    Type object{}, transform{};
    Method valid{}, current{}, world{};
    bool load(const Api* a, Database now) {
        if (!now) return false;
        if (db==now) return true;
        Access next{};
        next.db=now;
        next.object=exact(a,now,"via.GameObject");
        next.transform=exact(a,now,"via.Transform");
        const auto flag=exact(a,now,"System.Boolean");
        const auto vector=exact(a,now,"via.vec3");
        if (!flag || !vector || !next.object || !next.transform || !a->type_definition->is_valuetype(vector)) return false;
        const auto size=a->type_definition->get_valuetype_size(vector);
        if (size!=12 && size!=16) return false;
        next.valid=pose_owner::getter(a,next.object,"get_Valid",flag);
        next.current=pose_owner::getter(a,next.object,"get_Transform",next.transform);
        next.world=pose_owner::getter(a,next.transform,"get_Position",vector);
        if (!next.valid || !next.current || !next.world || a->functions->get_tdb()!=now) return false;
        *this=next;
        return true;
    }
};
struct Point {
    Object root{}, pinned{};
    std::array<float,3> value{};
    bool check(const Api* a) {
        static thread_local Access cached;
        if (!cached.load(a,a->functions->get_tdb())) return false;
        const auto meta=cached;
        std::uint8_t valid{};
        Object tr{};
        if (invalid(a,root,meta.object) || !pose_owner::read(a,meta.valid,root,valid) || !valid ||
            !pose_owner::read(a,meta.current,root,tr) || invalid(a,tr,meta.transform)) return false;
        a->managed_object->add_ref(tr);
        pinned=tr;
        return pose_owner::read(a,meta.world,tr,value) && a->functions->get_tdb()==meta.db;
    }
    bool run(const Api* a) noexcept {
        bool ok{};
        try {
            const auto call=[&]{return check(a);};
            if (!visibility::memory_guard(call,&ok)) ok=false;
        } catch (...) {ok=false;}
        if (pinned) {
            try {
                bool released{};
                const auto done=[&]{a->managed_object->release(pinned);return true;};
                if (!visibility::memory_guard(done,&released) || !released) ok=false;
            } catch (...) {ok=false;}
        }
        return ok;
    }
};
inline int inspect(lua_State* l, const Api* a) {
    if (lua_gettop(l)!=1 || !available(a) || !a->managed_object->add_ref || !a->managed_object->release) return 0;
    Point p{};
    p.root=static_cast<Object>(pointer(l,1));
    if (!p.root || !p.run(a)) return 0;
    for (const auto f:p.value) lua_pushnumber(l,f);
    return 3;
}
}
extern "C" __declspec(dllexport) int wmp_expression_position(lua_State* l) {
    return wmp::expression_point::inspect(l,sdk);
}

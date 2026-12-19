#pragma once
// 只比较本次读取的组件和 Motion 的生成次数。缺项、迟到和替换仍由 Lua 逐项判断。
#include "ComponentRead.hpp"

namespace wmp::rig_review {
using namespace joint_batch;

struct Access {
    Database db{};
    Type root{};
    std::array<Type,4> components{};
    Method get{},epoch{};
    bool load(const Api* a,Database now) {
        if (!now) return false;
        if (db==now) return true;
        Access m{};
        m.db=now;
        auto type=[&](const char* name){return exact(a,now,name);};
        m.root=type("via.GameObject");
        m.components={type("via.motion.Motion"),type("via.motion.CustomSkeleton"),
                      type("via.motion.IkLeg2"),type("via.motion.RetargetRig")};
        auto parameter=type("System.Type");
        if (!parameter || !m.components[0]) return false;
        m.get=component_read::method(a,m.root,"getComponent",type("via.Component"),parameter,"getComponent(System.Type)");
        m.epoch=component_read::method(a,m.components[0],"get_SkeletonConstructCount",type("System.UInt32"));
        if (!m.get || now!=a->functions->get_tdb()) return false;
        *this=m;
        return true;
    }
};

struct Query {
    Object root{},motion{};
    std::array<std::uintptr_t,4> expected{};
    std::uint32_t epoch{};
    bool check_epoch{};
    bool compare(const Api* a) {
        static thread_local Access last;
        if (!last.load(a,a->functions->get_tdb())) return false;
        const auto m=last;
        if (invalid(a,root,m.root)) return false;
        for (size_t i=0;i<expected.size();++i) {
            if (!expected[i]) continue;
            if (!m.components[i]) return false;
            const auto type=a->type_definition->get_runtime_type(m.components[i]);
            Object obj{};
            if (!type || !component_read::get(a,m.get,root,type,obj)
                || reinterpret_cast<std::uintptr_t>(obj)!=expected[i]) return false;
            if (i==0 && check_epoch) {
                if (!m.epoch || invalid(a,obj,m.components[0])) return false;
                a->managed_object->add_ref(obj);
                motion=obj;
                std::uint32_t value{};
                if (!pose_owner::read(a,m.epoch,obj,value) || value!=epoch) return false;
            }
        }
        return m.db==a->functions->get_tdb();
    }
    bool run(const Api* a) noexcept {
        bool ok{};
        try {
            const auto step=[&]{return compare(a);};
            if (!visibility::memory_guard(step,&ok)) ok=false;
        } catch (...) { ok=false; }
        if (motion) {
            try {
                bool done{};
                const auto release=[&]{a->managed_object->release(motion);return true;};
                if (!visibility::memory_guard(release,&done)) ok=false;
            } catch (...) { ok=false; }
        }
        return ok;
    }
};
inline int inspect(lua_State* l,const Api* a) {
    if (!available(a) || !a->method->get_params || !a->type_definition->get_runtime_type
        || !a->managed_object->add_ref || !a->managed_object->release || lua_gettop(l)!=6) return 0;
    Query q{};
    q.root=static_cast<Object>(pointer(l,1));
    if (!q.root) return 0;
    for (int i=2;i<=5;++i) {
        if (i>2 && lua_isnil(l,i)) continue;
        if (!lua_isinteger(l,i) || lua_tointeger(l,i)<=0) return 0;
        q.expected[i-2]=static_cast<std::uintptr_t>(lua_tointeger(l,i));
    }
    if (!lua_isnil(l,6)) {
        if (!lua_isinteger(l,6) || lua_tointeger(l,6)<0 || lua_tointeger(l,6)>UINT32_MAX) return 0;
        q.epoch=static_cast<std::uint32_t>(lua_tointeger(l,6));
        q.check_epoch=true;
    }
    if (!q.run(a)) return 0;
    lua_pushboolean(l,true);
    return 1;
}
}
extern "C" __declspec(dllexport) int wmp_rig_current(lua_State* l) {
    return wmp::rig_review::inspect(l,sdk);
}

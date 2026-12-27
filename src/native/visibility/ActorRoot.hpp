#pragma once
#include "ComponentRead.hpp"

// 普通演员每次取实际的有效状态和 GameObject。只保存方法元数据，不保存角色。
namespace wmp::actor_root {
using namespace joint_batch;
struct Access {
    Database db{};
    Type owner{},root{};
    Method valid{},object{};
    bool load(const Api* a,Database now,Type actor) {
        if (!now || !actor) return false;
        if (db==now && owner==actor) return true;
        const auto base=exact(a,now,"via.Component"), flag=exact(a,now,"System.Boolean");
        const auto td=a->type_definition;
        if (!base || !flag || !td->is_derived_from(actor,base)) return false;
        Access m{};
        m.db=now;
        m.owner=actor;
        m.root=exact(a,now,"via.GameObject");
        if (!m.root) return false;
        m.valid=pose_owner::getter(a,base,"get_Valid",flag);
        m.object=pose_owner::getter(a,base,"get_GameObject",m.root);
        if (!m.valid || !m.object || td->find_method(actor,"get_Valid")!=m.valid
            || td->find_method(actor,"get_GameObject")!=m.object || a->functions->get_tdb()!=now)
            return false;
        *this=m;
        return true;
    }
};
inline bool compare(const Api* a,Object character,Object root) {
    const auto mo=a->managed_object;
    if (!mo->is_managed_object(character)) return false;
    static thread_local Access latest;
    if (!latest.load(a,a->functions->get_tdb(),mo->get_type_definition(character))) return false;
    const auto m=latest;
    const auto count=mo->get_ref_count(character);
    if (!count || count>INT32_MAX) return false;
    component_read::Current step(a);
    bool valid{};
    Object actual{};
    return step.query(m.valid,character,valid) && valid
        && step.query(m.object,character,actual) && actual==root
        && !invalid(a,actual,m.root) && m.db==a->functions->get_tdb();
}
inline int inspect(lua_State* l,const Api* a) {
    if (!available(a) || lua_gettop(l)!=3 || !lua_isinteger(l,3) || lua_tointeger(l,3)<=0) return 0;
    const auto actor=static_cast<Object>(pointer(l,1)),root=static_cast<Object>(pointer(l,2));
    if (!actor || !root || reinterpret_cast<std::uintptr_t>(root)!=static_cast<std::uintptr_t>(lua_tointeger(l,3))) return 0;
    try {
        bool match{};
        const auto test=[&]{return compare(a,actor,root);};
        if (!visibility::memory_guard(test,&match) || !match) return 0;
    } catch (...) {return 0;}
    lua_pushboolean(l,true);
    return 1;
}
}
extern "C" __declspec(dllexport) int wmp_actor_root_current(lua_State* l) {
    return wmp::actor_root::inspect(l,sdk);
}

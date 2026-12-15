#pragma once
// 同一轮签名只借用当前角色根。只返回顺序编号，不跨帧持有游戏对象。
#include "PortableVoidSetter.hpp"
#include <cstdint>
#include <cstring>

namespace sks::child_signature {
using Api = REFrameworkSDKData;
using Db = REFrameworkTDBHandle;
using Type = REFrameworkTypeDefinitionHandle;
using Method = REFrameworkMethodHandle;
using Object = REFrameworkManagedObjectHandle;
constexpr unsigned capacity = 512;  // 与原有签名数组范围相同，超出交回逐项读取。
struct Links {
    const Api* api{};
    Db db{};
    Type transform{};
    Method child{}, next{};

    bool resolve(const Api* a) {
        if (!a || !a->tdb || !a->tdb->find_type || !a->functions || !a->functions->get_tdb ||
            !a->type_definition || !a->type_definition->find_method || !a->method || !a->managed_object) return false;
        const auto db_now = a->functions->get_tdb();
        if (!db_now) return false;
        if (api==a && db==db_now && child && next) return true;
        const auto m = a->method;
        const auto o = a->managed_object;
        if (!m->is_static || !m->get_declaring_type || !m->get_return_type || !m->get_name ||
            !m->get_num_params || !m->invoke || !o->is_managed_object || !o->get_ref_count ||
            !o->add_ref || !o->release || !o->get_type_definition) return false;
        const auto cls = a->tdb->find_type(db_now,"via.Transform");
        if (!cls) return false;
        auto get = [&](const char* name) -> Method {
            const auto f = a->type_definition->find_method(cls,name);
            if (!f || m->is_static(f) || m->get_num_params(f) || !m->get_name(f) ||
                std::strcmp(m->get_name(f),name) || m->get_declaring_type(f)!=cls ||
                m->get_return_type(f)!=cls) return nullptr;
            return f;
        };
        const auto first = get("get_Child"), sibling = get("get_Next");
        if (!first || !sibling || db_now!=a->functions->get_tdb()) return false;
        *this = {a,db_now,cls,first,sibling};
        return true;
    }
    bool read(Object from,Method getter,Object& out) const {
        alignas(16) reframework::InvokeRet ret{};
        const auto rc = api->method->invoke(getter,from,nullptr,0,&ret,sizeof(ret));
        if (rc!=REFRAMEWORK_ERROR_NONE || ret.exception_thrown) return false;
        std::memcpy(&out,ret.bytes.data(),sizeof(out));
        return true;
    }
};
static_assert(sizeof(std::uintptr_t)==sizeof(lua_Integer));
inline lua_Integer address(Object value) {
    return static_cast<lua_Integer>(reinterpret_cast<std::uintptr_t>(value));
}
struct Pins {
    const Links& links;
    Object all[capacity+1];
    unsigned size{0};
    explicit Pins(const Links& x):links(x){}
    Pins(const Pins&) = delete;
    bool keep(Object obj) {
        const auto a = links.api->managed_object;
        if (!obj || size>=capacity+1 || !a->is_managed_object(obj) ||
            a->get_type_definition(obj)!=links.transform) return false;
        const auto refs = a->get_ref_count(obj);
        if (!refs || refs>=0x7fffffffU) return false;
        a->add_ref(obj);
        all[size++]=obj;
        return true;
    }
    ~Pins(){ while(size) links.api->managed_object->release(all[--size]); }
};
struct Rows {
    lua_Integer ids[capacity];
    unsigned count{0};
    // 读取登记演员的完整子树，当前栈只保存已固定节点的索引。
    bool scan(const Links& links,Object root) {
        Pins pins(links);
        if (!pins.keep(root)) return false;
        unsigned stack[capacity], level=0;
        Object at{};
        if (!links.read(root,links.child,at)) return false;
        while (at || level) {
            if (!at) {
                if (!links.read(pins.all[stack[--level]],links.next,at)) return false;
                continue;
            }
            if (count>=capacity-2 || !pins.keep(at)) return false;
            ids[count++]=address(at);
            stack[level++]=pins.size-1;
            if (!links.read(at,links.child,at)) return false;
        }
        return links.db==links.api->functions->get_tdb();
    }
};

inline int inspect(lua_State* l) {
    if (lua_gettop(l)!=3 || lua_type(l,1)!=LUA_TUSERDATA || lua_type(l,2)!=LUA_TTABLE ||
        lua_getmetatable(l,2) || !lua_checkstack(l,8)) return 0;
    if (!lua_isinteger(l,3) || lua_rawlen(l,2)!=0) return 0;
    Rows rows;
    lua_pushvalue(l,lua_upvalueindex(2));
    lua_pushvalue(l,1);
    if (lua_pcall(l,1,1,0)!=LUA_OK || !lua_islightuserdata(l,-1)) return 0;
    const auto root = static_cast<Object>(lua_touserdata(l,-1));
    lua_pop(l,1);
    const auto a = static_cast<const Api*>(lua_touserdata(l,lua_upvalueindex(1)));
    static thread_local Links cache;
    try {
        if (!root || !cache.resolve(a)) return 0;
        // 只在本次读取期间持有节点。完整退出 C++ 作用域后才写入 Lua 表。
        const auto local=cache;
        if (!rows.scan(local,root)) return 0;
    } catch (...) {return 0;}
    lua_pushvalue(l,3);lua_rawseti(l,2,1);
    lua_pushinteger(l,address(root));lua_rawseti(l,2,2);
    for (unsigned i=0;i<rows.count;++i) {
        lua_pushinteger(l,rows.ids[i]);
        lua_rawseti(l,2,i+3);
    }
    lua_pushinteger(l,address(root));
    return 1;
}
#ifdef WMP_SKS_DIRECT_CHILDREN
// 未登记为 NPC 的角色仅使用根的直接子节点。逐项检查顺序，
// 不保留对象。读数失败、层级被修改时仍按原入口做完整读取。
inline int compare_children(lua_State* l) {
    if (lua_gettop(l)!=3 || lua_type(l,1)!=LUA_TUSERDATA || lua_type(l,2)!=LUA_TTABLE ||
        !lua_isinteger(l,3) || lua_getmetatable(l,2) || !lua_checkstack(l,8)) return 0;
    const auto n = lua_rawlen(l,2);
    if (n>capacity) return 0;
    lua_Integer ids[capacity];
    for (unsigned i=0;i<n;++i) {
        lua_rawgeti(l,2,i+1);
        if (!lua_isinteger(l,-1)) return 0;
        ids[i]=lua_tointeger(l,-1);
        lua_pop(l,1);
    }
    lua_pushvalue(l,lua_upvalueindex(2));
    lua_pushvalue(l,1);
    if (lua_pcall(l,1,1,0)!=LUA_OK || !lua_islightuserdata(l,-1)) return 0;
    const auto root = static_cast<Object>(lua_touserdata(l,-1));
    lua_pop(l,1);
    const auto a = static_cast<const Api*>(lua_touserdata(l,lua_upvalueindex(1)));
    static thread_local Links cache;
    try {
        if (!root || address(root)!=lua_tointeger(l,3) || !cache.resolve(a)) return 0;
        const auto local=cache;
        Pins pins(local);
        Object at{};
        if (!pins.keep(root)||!local.read(root,local.child,at))return 0;
        for (unsigned i=0;i<n;++i) {
            if (!at || address(at)!=ids[i] || !pins.keep(at) ||
                !local.read(at,local.next,at)) return 0;
        }
        if (at || local.db!=a->functions->get_tdb()) return 0;
    } catch (...) { return 0; }
    lua_pushboolean(l,1);
    return 1;
}
inline int bind(lua_State* l) {
    if (lua_gettop(l)!=0) return 0;
    lua_getglobal(l,"sdk");
    if (lua_isnil(l,-1)) return 0;
    lua_getfield(l,-1,"to_ptr");
    if (!lua_iscfunction(l,-1)) return 0;
    lua_pushvalue(l,lua_upvalueindex(1));
    lua_pushvalue(l,-2);
    lua_pushcclosure(l,lua_toboolean(l,lua_upvalueindex(2))?compare_children:inspect,2);
    return 1;
}
inline void add(lua_State* l,const Api* api) {
    lua_getglobal(l,"sks_void_setter");
    if (lua_istable(l,-1)) {
        lua_pushlightuserdata(l,const_cast<Api*>(api));
        lua_pushboolean(l,0);lua_pushcclosure(l,bind,2);
        lua_setfield(l,-2,"bind_child_signature");
        lua_pushlightuserdata(l,const_cast<Api*>(api));
        lua_pushboolean(l,1);lua_pushcclosure(l,bind,2);
        lua_setfield(l,-2,"bind_direct_signature");
    }
    lua_pop(l,1);
}
#else
inline int bind(lua_State* l) {
    if (lua_gettop(l)!=0) return 0;
    lua_getglobal(l,"sdk");
    if (lua_isnil(l,-1)) return 0;
    lua_getfield(l,-1,"to_ptr");
    if (!lua_iscfunction(l,-1)) return 0;
    lua_pushvalue(l,lua_upvalueindex(1));
    lua_pushvalue(l,-2);
    lua_pushcclosure(l,inspect,2);
    return 1;
}
inline void add(lua_State* l,const Api* api) {
    lua_getglobal(l,"sks_void_setter");
    if (lua_istable(l,-1)) {
        lua_pushlightuserdata(l,const_cast<Api*>(api));
        lua_pushcclosure(l,bind,1);
        lua_setfield(l,-2,"bind_child_signature");
    }
    lua_pop(l,1);
}
#endif
}

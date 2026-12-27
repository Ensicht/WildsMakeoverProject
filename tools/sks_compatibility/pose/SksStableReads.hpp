#pragma once
// 仅复用公共类型和方法。角色和网格只借用至当前查询返回。
#include "PortableVoidSetter.hpp"
#include <cstdint>
#include <type_traits>
#include <new>
namespace sks::stable_reads {
using Api=REFrameworkSDKData;
using Object=REFrameworkManagedObjectHandle;
using Type=REFrameworkTypeDefinitionHandle;
using Method=REFrameworkMethodHandle;
using Database=REFrameworkTDBHandle;
using portable_void_setter::exact_type;
struct Contract {
    const Api* api{};
    Database db{};
    Type owner{};
    Method first{},second{};
    bool prepare(const Api* a) {
        if (!a || !portable_void_setter::available(a) || !a->managed_object ||
            !a->managed_object->is_managed_object || !a->managed_object->get_type_definition ||
            !a->type_definition->get_valuetype_size) return false;
        api=a;
        db=a->functions->get_tdb();
        if (!db) return false;
        const auto name="via.render.Mesh";
        owner=a->tdb->find_type(db,name);
        if (!exact_type(a,owner,name)) return false;
        auto read=[&](const char* key) -> Method {
            auto f=a->type_definition->find_method(owner,key);
            const auto m=a->method;
            if (!f || m->is_static(f) || m->get_num_params(f)!=0 || m->get_declaring_type(f)!=owner)
                return nullptr;
            auto label=m->get_name(f);
            if (!label || std::strcmp(label,key)!=0) return nullptr;
            auto value=m->get_return_type(f);
            if (!exact_type(a,value,"System.Boolean") ||
                !a->type_definition->is_valuetype(value)) return nullptr;
            const auto bytes=a->type_definition->get_valuetype_size(value);
            if (bytes!=1) return nullptr;
            return f;
        };
        first=read("get_MeshReady");
        second=read("get_BlendShapeReleasedBuffers");
        return first && second && second!=first && db==a->functions->get_tdb();
    }
    bool accepts(Object o) const {
        if (!o || db!=api->functions->get_tdb()) return false;
        const auto a=api->managed_object;
        return a->is_managed_object(o) && a->get_type_definition(o)==owner;
    }
    bool get(Method m, Object o, std::uint8_t* dest) const {
        alignas(16) reframework::InvokeRet result{};
        if (!m || api->method->invoke(m,o,nullptr,0,&result,sizeof(result))!=REFRAMEWORK_ERROR_NONE ||
            result.exception_thrown) return false;
        std::memcpy(dest,result.bytes.data(),sizeof(*dest));
        return true;
    }
    bool ready(Object mesh, bool& flag) const {
        if (!accepts(mesh)) return false;
        std::uint8_t visible{},released{};
        if (!get(first,mesh,&visible) || visible>1) return false;
        if (visible && (!get(second,mesh,&released) || released>1)) return false;
        flag=visible && !released;
        return true;
    }
};
static_assert(std::is_trivially_destructible_v<Contract>);
inline int run(lua_State* state) {
    if (lua_gettop(state)!=1 || lua_type(state,1)!=LUA_TUSERDATA || !lua_checkstack(state,5)) return 0;
    auto spec=static_cast<const Contract*>(lua_touserdata(state,lua_upvalueindex(1)));
    if (!spec || lua_rawlen(state,lua_upvalueindex(1))!=sizeof(Contract) ||
        !lua_iscfunction(state,lua_upvalueindex(2))) return 0;
    lua_pushvalue(state,lua_upvalueindex(2));
    lua_pushvalue(state,1);
    if(lua_pcall(state,1,1,0)!=LUA_OK || !lua_islightuserdata(state,-1)) return 0;
    auto source=static_cast<Object>(lua_touserdata(state,-1));
    lua_pop(state,1);
    try {
        bool ok{};
        if (!spec->ready(source,ok)) return 0;
        lua_pushboolean(state,ok);
        return 1;
    } catch (...) { return 0; }
}
inline int bind(lua_State* state) {
    if (lua_gettop(state)!=0 || !lua_checkstack(state,5)) return 0;
    const auto liveApi=static_cast<const Api*>(lua_touserdata(state,lua_upvalueindex(1)));
    lua_getglobal(state,"sdk");
    if (!lua_istable(state,-1)) return 0;
    lua_getfield(state,-1,"to_ptr");
    if (!lua_iscfunction(state,-1)) return 0;
    auto spec=new (lua_newuserdatauv(state,sizeof(Contract),0)) Contract();
    try { if (!spec->prepare(liveApi)) return 0; }
    catch (...) { return 0; }
    lua_pushvalue(state,-2);
    lua_pushcclosure(state,run,2);
    return 1;
}
inline void add(lua_State* l,const Api* api) {
    lua_getglobal(l,"sks_void_setter");
    if(lua_istable(l,-1)) {
        lua_pushlightuserdata(l,const_cast<Api*>(api));
        lua_pushcclosure(l,bind,1);
        lua_setfield(l,-2,"bind_mesh_ready");
    }
    lua_pop(l,1);
}
}

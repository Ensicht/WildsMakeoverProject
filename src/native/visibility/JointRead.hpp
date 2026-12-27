#pragma once
// 与 WMPVisibility 共用已校验的 SDK 和 Lua 5.4 公开接口。当前调用借用关节，结束时不保留对象。
#include <array>
#include <reframework/API.hpp>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <cstddef>
#include <string_view>

namespace wmp::joint_batch {
using Api = REFrameworkSDKData;
using Object = REFrameworkManagedObjectHandle;
using Type = REFrameworkTypeDefinitionHandle;
using Method = REFrameworkMethodHandle;
using Database = REFrameworkTDBHandle;
constexpr unsigned capacity = 128;
using Result = reframework::InvokeRet;
static_assert(offsetof(Result,exception_thrown)==128 && sizeof(Result)==129);
struct Methods {
    Database db{};
    Type joint{},transform{};
    Method owner{};
    std::array<Method,4> field{};
};

inline bool available(const Api* a) noexcept {
    return visibility::available(a) && a->tdb->find_type && a->type_definition->find_method
        && a->type_definition->is_valuetype && a->type_definition->get_valuetype_size
        && a->managed_object->get_ref_count && a->method && a->method->invoke
        && a->method->get_name && a->method->is_static && a->method->get_num_params
        && a->method->get_declaring_type && a->method->get_return_type;
}
inline Type exact(const Api* a, Database db, const char* name) {
    auto t = a->tdb->find_type(db,name);
    if (!t || a->tdb->get_type(db,a->type_definition->get_index(t))!=t) return nullptr;
    char text[128]{};
    unsigned n{};
    if (a->type_definition->get_full_name(t,text,sizeof(text),&n)!=REFRAMEWORK_ERROR_NONE
        || n>=sizeof(text) || std::string_view(text,n)!=name) return nullptr;
    return t;
}
inline bool resolve(const Api* a, Database db, Methods& m) {
    const auto j=exact(a,db,"via.Joint"), t=exact(a,db,"via.Transform");
    const auto v=exact(a,db,"via.vec3"), q=exact(a,db,"via.Quaternion");
    const auto d=a->type_definition;
    if (!j || !t || !v || !q || d->is_valuetype(j) || d->is_valuetype(t)
        || !d->is_valuetype(v) || !d->is_valuetype(q)) return false;
    const auto width=d->get_valuetype_size(v);
    if ((width!=12 && width!=16) || d->get_valuetype_size(q)!=16) return false;
    const auto getter=[&](const char* name, Type result) -> Method {
        const auto f=d->find_method(j,name);
        const auto api=a->method;
        if (!f || api->is_static(f) || api->get_num_params(f)!=0
            || api->get_declaring_type(f)!=j || api->get_return_type(f)!=result
            || !api->get_name(f) || std::string_view(api->get_name(f))!=name) return nullptr;
        return f;
    };
    Methods fresh{};
    fresh.db=db; fresh.joint=j; fresh.transform=t;
    fresh.owner=getter("get_Owner",t);
    fresh.field={getter("get_Position",v),getter("get_Rotation",q),
                 getter("get_LocalPosition",v),getter("get_LocalRotation",q)};
    if (!fresh.owner || a->functions->get_tdb()!=db) return false;
    for (auto f:fresh.field) if (!f) return false;
    m=fresh;
    return true;
}
inline const char* invalid(const Api* a, Object o, Type expected) {
    const auto api=a->managed_object;
    if (!o || !api->is_managed_object(o)) return "not_managed";
    if (api->get_type_definition(o)!=expected) return "type";
    const auto refs=api->get_ref_count(o);
    return refs>0 && refs<=INT32_MAX ? nullptr : "reference";
}
inline bool invoke(const Api* a, Method getter, Object object, Result& result) {
    return a->method->invoke(getter,object,nullptr,0,&result,static_cast<unsigned>(sizeof(result)))
            ==REFRAMEWORK_ERROR_NONE && !result.exception_thrown;
}

template<unsigned N>
struct ReadBatch {
    std::array<Object,N> joints{};
    std::array<unsigned,N> slots{};
    std::array<std::array<float,4>,N> values{};
    unsigned count{};
    Database db{};
    Object owner{};
    unsigned at{};
    const char* reason{"tdb"};
    // REF 的 RETransform 对 via.Joint 的四个位置／旋转读取使用同一返回约定。
    // 只缓存已确认的方法元数据。线程上下文、返回缓冲和关节都限于本次调用。
    using Context=REFrameworkVMContextHandle;
    struct alignas(16) Channel { float v[4]; };
    using Get=Channel* (*)(Channel*,Context,Object);
    struct Typed {
        const Api* api{};
        Context context{};
        bool select(const Api* a) {
            api=a;
            if (!a->method->get_function || !a->functions->get_vm_context ||
                !a->vm_context || !a->vm_context->has_exception) return false;
            context=a->functions->get_vm_context();
            return context && !a->vm_context->has_exception(context);
        }
        bool get(Method m,Object j,std::array<float,4>& dest) const {
            const auto entry=api->method->get_function(m);
            Get fn{};
            static_assert(sizeof(fn)==sizeof(entry));
            std::memcpy(&fn,&entry,sizeof(fn));
            if (!fn) {
                // 该成员未提供可调用入口时只回退当前读取。
                alignas(16) Result value{};
                if (!invoke(api,m,j,value)) return false;
                std::memcpy(dest.data(),value.bytes.data(),sizeof(Channel));
                return true;
            }
            Channel reply{};
            if (fn(&reply,context,j)!=&reply || api->vm_context->has_exception(context)) return false;
            std::memcpy(dest.data(),reply.v,sizeof(reply.v));
            return true;
        }
    };
    bool run(const Api* a, bool bind) {
        if (count>N) return false;
        // 线程内只保留类型与方法元数据。同一 TDB 才能继续使用之前的计划。
        static thread_local Methods metadata;
        const auto database=a->functions->get_tdb();
        if (!database || (!bind && database!=db)) return false;
        if (metadata.db!=database && !resolve(a,database,metadata)) {
            reason="tdb_signature"; return false;
        }
        const auto m=metadata;
        if (bind) { reason=invalid(a,owner,m.transform); if (reason) return false; }
        Typed fast{};
        bool typed=!bind && fast.select(a);
        Object previous{};
        for (unsigned i=0;i<count;++i) {
            const auto j=joints[i];
            at=i+1;
            if (previous!=j) { reason=invalid(a,j,m.joint); if (reason) return false; }
            if (bind) {
                if (previous!=j) {
                    alignas(16) Result result{};
                    reason="get_Owner";
                    if (!invoke(a,m.owner,j,result)) return false;
                    Object actual{};
                    std::memcpy(&actual,result.bytes.data(),sizeof(actual));
                    if (actual!=owner) { reason="owner_mismatch"; return false; }
                }
            } else {
                reason="invoke";
                auto& v=values[i];
                const auto field=m.field[slots[i]];
                if (typed) {
                    if(!fast.get(field,j,v)) return false;
                } else {
                    alignas(16) Result result{};
                    if (!invoke(a,field,j,result)) return false;
                    std::memcpy(v.data(),result.bytes.data(),4*sizeof(float));
                }
                const unsigned n=slots[i]%2==0 ? 3U : 4U;
                for (unsigned k=0;k<n;++k) if (!std::isfinite(v[k])) {
                    reason="nonfinite"; return false;
                }
            }
            previous=j;
        }
        reason="tdb_changed";
        db=database;
        return a->functions->get_tdb()==database;
    }
};

using Batch=ReadBatch<capacity>;

inline bool plain(lua_State* l,int i) {
    if (lua_type(l,i)!=LUA_TTABLE) return false;
    if (!lua_getmetatable(l,i)) return true;
    lua_pop(l,1);
    return false;
}
inline void* pointer(lua_State* l,int i) {
    return lua_type(l,i)==LUA_TLIGHTUSERDATA ? lua_touserdata(l,i) : nullptr;
}
// 只把调用方的关节表、读取顺序、坐标键和私有输出表附在 Lua 闭包上。
// 关节地址和实际数值仍按本次请求读取。原入口保留给没有预绑定的脚本。
enum ReadSlot : int { InputRows=1, Layout, AxisX, AxisY, AxisZ, AxisW, Output };
static_assert(capacity + Output - 1 < 255);
inline int prepared(lua_State* l);
inline int offer(lua_State* l,const Batch& b) {
    lua_pushboolean(l,1);
    lua_pushliteral(l,"hold");
    lua_rawget(l,1);
    const bool private_rows=plain(l,-1) && lua_rawlen(l,-1)==b.count;
    lua_pop(l,1);
    const int size=static_cast<int>(b.count)+Output-1;
    if (!private_rows || !lua_checkstack(l,size)) return 1;
    lua_pushvalue(l,1);
    char slots[capacity];
    for (unsigned i=0;i<b.count;++i) slots[i]=static_cast<char>(b.slots[i]);
    lua_pushlstring(l,slots,b.count);
    lua_pushliteral(l,"x"); lua_pushliteral(l,"y"); lua_pushliteral(l,"z"); lua_pushliteral(l,"w");
    for (unsigned i=0;i<b.count;++i) lua_rawgeti(l,3,i+1);
    lua_pushcclosure(l,prepared,size);
    return 2;
}
template<bool Bound>
inline bool read_input(lua_State* l,Batch& b,bool bind) {
    const int layout=Bound ? lua_upvalueindex(Layout) : 2;
    const int source=Bound ? lua_upvalueindex(InputRows) : 1;
    if (lua_gettop(l)!=(Bound ? 0 : (bind ? 4 : 3)) || !plain(l,source) ||
        lua_type(l,layout)!=LUA_TSTRING || (!Bound && !plain(l,3))) return false;
    size_t n{};
    const char* spec=lua_tolstring(l,layout,&n);
    if (!spec || n==0 || n>capacity || lua_rawlen(l,source)!=n || (!Bound && lua_rawlen(l,3)!=n)) return false;
    b.count=static_cast<unsigned>(n);
    if (bind) {
        b.owner=static_cast<Object>(pointer(l,4));
        if (!b.owner) return false;
    } else {
        lua_rawgeti(l,source,0);
        b.db=static_cast<Database>(pointer(l,-1));
        lua_pop(l,1);
        if (!b.db) return false;
    }
    for (unsigned i=0;i<b.count;++i) {
        if constexpr (Bound) {
            const auto field=static_cast<unsigned char>(spec[i]);
            if (field>=4 || !plain(l,lua_upvalueindex(Output+static_cast<int>(i)))) return false;
            b.slots[i]=field;
        } else switch (spec[i]) {
            case 'P': b.slots[i]=0; break;
            case 'R': b.slots[i]=1; break;
            case 'p': b.slots[i]=2; break;
            case 'r': b.slots[i]=3; break;
            default: return false;
        }
        lua_rawgeti(l,source,i+1);
        b.joints[i]=static_cast<Object>(pointer(l,-1));
        lua_pop(l,1);
        if (!b.joints[i]) return false;
        if constexpr (!Bound) {
            lua_rawgeti(l,3,i+1);
            const bool valid=plain(l,-1);
            lua_pop(l,1);
            if (!valid) return false;
        }
    }
    return true;
}
inline void put(lua_State* l,const char* key,float value) {
    lua_pushstring(l,key);
    lua_pushnumber(l,static_cast<lua_Number>(value));
    lua_rawset(l,-3);
}
inline int refused(lua_State* l,const char* reason,unsigned at=0) {
    lua_pushboolean(l,0); lua_pushstring(l,reason); lua_pushinteger(l,at); return 3;
}
template<bool Bound=false>
inline int execute(lua_State* l,const Api* a,bool bind) {
    if (!available(a)) return refused(l,"sdk_unavailable");
    Batch b{};
    if (!read_input<Bound>(l,b,bind)) return refused(l,"arguments");
    bool complete{};
    try {
        const auto operation=[&]() { return b.run(a,bind); };
        if (!visibility::memory_guard(operation,&complete)) b.reason="native_fault";
    } catch (...) { b.reason="sdk_exception"; }
    if (!complete) return refused(l,b.reason ? b.reason : "unknown",b.at);
    if (bind) {
        // 0 号槽仅标识当前 TDB。关节表和包装由现役 Lua 绑定持有。
        lua_pushlightuserdata(l,b.db);
        lua_rawseti(l,1,0);
        return offer(l,b);
    }
    // 完整读取后再修改输出。两种入口都不调用 Lua 元方法。
    if constexpr (Bound) {
        for (unsigned i=0;i<b.count;++i) {
            const int dest=lua_upvalueindex(Output+static_cast<int>(i));
            const int width=b.slots[i]%2 ? 4 : 3;
            for (int k=0;k<width;++k) {
                lua_pushvalue(l,lua_upvalueindex(AxisX+k));
                lua_pushnumber(l,static_cast<lua_Number>(b.values[i][k]));
                lua_rawset(l,dest);
            }
        }
    } else {
        for (unsigned i=0;i<b.count;++i) {
            lua_rawgeti(l,3,i+1);
            const auto& v=b.values[i];
            put(l,"x",v[0]); put(l,"y",v[1]); put(l,"z",v[2]);
            if (b.slots[i]%2) put(l,"w",v[3]);
            lua_pop(l,1);
        }
    }
    lua_pushboolean(l,1);
    return 1;
}
inline int prepared(lua_State* l) {return execute<true>(l,sdk,false);}
}
extern "C" __declspec(dllexport) int wmp_joint_read_bind(lua_State* l) {
    return wmp::joint_batch::execute(l,sdk,true);
}
extern "C" __declspec(dllexport) int wmp_joint_read_batch(lua_State* l) {
    return wmp::joint_batch::execute(l,sdk,false);
}

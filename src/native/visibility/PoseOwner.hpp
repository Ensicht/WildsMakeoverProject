#pragma once
// 每帧仍核对实际游戏对象和当下的构建代次。只在此调用内借用 Lua 持有的组件和根。
// 返回空表示缺少所需接口，调用端改走逐项读取。此处没有写入游戏的操作。
#include "JointRead.hpp"

namespace wmp::pose_owner {
using namespace joint_batch;

inline Method getter(const Api* a,Type type,const char* name,Type result) {
    const auto method=a->type_definition->find_method(type,name);
    const auto api=a->method;
    if (!method || api->is_static(method) || api->get_num_params(method)!=0
        || api->get_declaring_type(method)!=type || api->get_return_type(method)!=result
        || !api->get_name(method) || std::string_view(api->get_name(method))!=name) return nullptr;
    return method;
}

struct Access {
    Database db{};
    Type root{}, motion{}, transform{};
    Method valid{}, built{}, epoch{}, current{}, scale{};
    bool load(const Api* a, Database database, bool full) {
        if (database && db==database && (!full || (current && scale))) return true;
        if (!database) return false;
        Access next{};
        next.db=database;
        next.root=exact(a,database,"via.GameObject");
        next.motion=exact(a,database,"via.motion.Motion");
        const auto flag=exact(a,database,"System.Boolean"), count=exact(a,database,"System.UInt32");
        if (!next.root || !next.motion || !flag || !count) return false;
        next.valid=getter(a,next.root,"get_Valid",flag);
        next.built=getter(a,next.motion,"get_JointsConstructed",flag);
        next.epoch=getter(a,next.motion,"get_SkeletonConstructCount",count);
        const auto vec=exact(a,database,"via.vec3");
        next.transform=exact(a,database,"via.Transform");
        if (next.transform && vec && a->type_definition->is_valuetype(vec)) {
            const auto w=a->type_definition->get_valuetype_size(vec);
            if (w==12 || w==16) {
                next.current=getter(a,next.root,"get_Transform",next.transform);
                next.scale=getter(a,next.transform,"get_Scale",vec);
            }
        }
        if (!next.valid || !next.built || !next.epoch || database!=a->functions->get_tdb()) return false;
        *this=next;
        return !full || (current && scale);
    }
};

template<class T>
inline bool read(const Api* a,Method method,Object object,T& out) {
    alignas(16) Result result{};
    if (!invoke(a,method,object,result)) return false;
    static_assert(sizeof(T)<=sizeof(result.bytes));
    std::memcpy(&out,result.bytes.data(),sizeof(T));
    return true;
}
// 只接受已按所属类型、无参数及返回类型验证的三个标量属性。
// 使用 REF 的 call_object_func_easy 约定。线程上下文仅供这次检查使用。
struct StatusRead {
    using Context=REFrameworkVMContextHandle;
    const Api* api{};
    Context context{};
    explicit StatusRead(const Api* a):api(a) {
        if (!a->method->get_function || !a->functions->get_vm_context || !a->vm_context ||
            !a->vm_context->has_exception) return;
        auto local=a->functions->get_vm_context();
        if (local && !a->vm_context->has_exception(local)) context=local;
    }
    template<class R,class T>
    bool scalar(Method method,Object obj,T& result) const {
        if (context) {
            const auto addr=api->method->get_function(method);
            if (addr) {
                R (*fn)(Context,Object){};
                static_assert(sizeof(fn)==sizeof(addr));
                std::memcpy(&fn,&addr,sizeof(fn));
                const auto value=fn(context,obj);
                if (api->vm_context->has_exception(context)) return false;
                result=static_cast<T>(value);
                return true;
            }
        }
        return read(api,method,obj,result);
    }
};
enum class Outcome { Missing, Retired, Rebuild, Ready };
struct Sample {
    Object root{}, motion{}, transform{};
    std::uint32_t expected{};
    std::array<float,3> scale{};
    Outcome check(const Api* a) {
        static thread_local Access cached;
        if (!cached.load(a,a->functions->get_tdb(),transform!=nullptr)) return Outcome::Missing;
        const auto f=cached;
        if (invalid(a,root,f.root)) return Outcome::Missing;
        StatusRead status(a);
        std::uint8_t flag{};
        if (!status.scalar<bool>(f.valid,root,flag)) return Outcome::Missing;
        if (!flag) return Outcome::Retired;
        if (transform) {
            Object tr{};
            if (!read(a,f.current,root,tr)) return Outcome::Missing;
            if (tr!=transform) return Outcome::Retired;
        }
        if (invalid(a,motion,f.motion) || !status.scalar<bool>(f.built,motion,flag)) return Outcome::Missing;
        if (!flag) return Outcome::Rebuild;
        std::uint32_t epoch{};
        if (!status.scalar<std::uint32_t>(f.epoch,motion,epoch)) return Outcome::Missing;
        if (epoch!=expected) return Outcome::Rebuild;
        if (transform && (invalid(a,transform,f.transform) || !read(a,f.scale,transform,scale)))
            return Outcome::Missing;
        return f.db==a->functions->get_tdb() ? Outcome::Ready : Outcome::Missing;
    }
};
inline int inspect(lua_State* l,const Api* a) {
    if (!available(a) || lua_gettop(l)!=4 || !lua_isinteger(l,3)) return 0;
    const auto epoch=lua_tointeger(l,3);
    if (epoch<0 || static_cast<unsigned long long>(epoch)>UINT32_MAX) return 0;
    Sample s{};
    s.root=static_cast<Object>(pointer(l,1));
    s.motion=static_cast<Object>(pointer(l,2));
    s.transform=static_cast<Object>(pointer(l,4));
    s.expected=static_cast<std::uint32_t>(epoch);
    if (!s.root || !s.motion || (!s.transform && !lua_isnil(l,4))) return 0;
    Outcome state{};
    try {
        const auto sample=[&]{return s.check(a);};
        if (!visibility::memory_guard(sample,&state)) return 0;
    } catch (...) {return 0;}
    if (state==Outcome::Missing) return 0;
    lua_pushboolean(l,state==Outcome::Ready);
    if (state!=Outcome::Ready) {
        if (state==Outcome::Retired) lua_pushliteral(l,"retired");
        else lua_pushliteral(l,"rebind");
        return 2;
    }
    if (!s.transform) return 1;
    lua_pushnil(l);
    for (const auto v:s.scale) lua_pushnumber(l,v);
    return 5;
}
}
extern "C" __declspec(dllexport) int wmp_pose_owner(lua_State* l) {
    return wmp::pose_owner::inspect(l,sdk);
}

#pragma once
#include "PoseOwner.hpp"

// 共享带参数的公开读取入口。只缓存类型与方法，调用期间不持有场景对象。
namespace wmp::component_read {
using namespace joint_batch;
inline Method method(const Api* a,Type owner,const char* name,Type result,Type arg=nullptr,const char* signature=nullptr) {
    if (!owner || !result) return nullptr;
    const auto f=a->type_definition->find_method(owner,signature?signature:name);
    const auto v=a->method;
    if (!f || v->is_static(f) || v->get_declaring_type(f)!=owner || v->get_return_type(f)!=result
        || !v->get_name(f) || std::string_view(v->get_name(f))!=name
        || v->get_num_params(f)!=(arg?1u:0u)) return nullptr;
    if (arg) {
        unsigned count{}; REFrameworkMethodParameter param{};
        if (v->get_params(f,&param,sizeof(param),&count)!=REFRAMEWORK_ERROR_NONE
            || count!=1 || param.t!=arg) return nullptr;
    }
    return f;
}

inline bool get(const Api* a,Method m,Object obj,void* arg,Object& out) {
    alignas(16) Result result{};
    if (a->method->invoke(m,obj,&arg,sizeof(arg),&result,sizeof(result))!=REFRAMEWORK_ERROR_NONE
        || result.exception_thrown) return false;
    std::memcpy(&out,result.bytes.data(),sizeof(out));
    return true;
}

// 只在这次归属复查中使用当前线程上下文。方法已由对应的 getter 或 method
// 确认所属类型和返回值。没有当前接口则仍然逐项反射，读取失败不重复调用。
struct Current {
    using Context=REFrameworkVMContextHandle;
    const Api* api{};
    Context context{};
    explicit Current(const Api* a) : api(a) {
        if (!a->method->get_function || !a->functions->get_vm_context || !a->vm_context ||
            !a->vm_context->has_exception) return;
        auto ctx=a->functions->get_vm_context();
        if (ctx && !a->vm_context->has_exception(ctx)) context=ctx;
    }
    template<class R,class... Args>
    bool query(Method m,Object owner,R& result,Args... args) const {
        if (context) {
            const auto p=api->method->get_function(m);
            if (p) {
                R (*f)(Context,Object,Args...) {};
                static_assert(sizeof(p)==sizeof(f));
                std::memcpy(&f,&p,sizeof(f));
                const auto value=f(context,owner,args...);
                if (api->vm_context->has_exception(context)) return false;
                result=value;
                return true;
            }
        }
        if constexpr(sizeof...(Args)==0) return pose_owner::read(api,m,owner,result);
        else return get(api,m,owner,parameter(args)...,result);
    }
    static void* parameter(void* v) { return v; }
    static void* parameter(std::uint32_t v) { return reinterpret_cast<void*>(static_cast<std::uintptr_t>(v)); }
};
}

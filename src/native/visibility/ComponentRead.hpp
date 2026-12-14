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
}

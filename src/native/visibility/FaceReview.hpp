#pragma once
#include "PoseOwner.hpp"

// 只做表情登记的复查。每次从当前实例的根开始，核对源脸、部件和驱动，
// 不缓存角色或部件。不能确认时交还原始 Lua 路径，由它处理换装、重绑或退场。
namespace wmp::face_review {
using namespace joint_batch;

struct Access {
    Database db{};
    Type root{}, region{}, motion{}, secondary{}, mesh{}, transform{};
    Method valid{}, component{}, part{}, source{};
    bool load(const Api* a, Database database) {
        if (!database) return false;
        if (database==db) return true;
        Access m{};
        m.db=database;
        auto type=[&](const char* name){return exact(a,database,name);};
        m.root=type("via.GameObject");
        m.region=type("app.CharacterEditRegionRoot");
        m.motion=type("via.motion.Motion");
        m.secondary=type("via.motion.ChildSecondary");
        m.mesh=type("via.render.Mesh");
        m.transform=type("via.Transform");
        const auto t=type("System.Type"), u=type("System.UInt32");
        const auto component_type=type("via.Component"), flag=type("System.Boolean");
        if (!m.root || !m.region || !m.motion || !t || !u || !component_type || !flag) return false;
        auto method=[&](Type owner,const char* name,Type result,Type arg=nullptr,const char* signature=nullptr)->Method {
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
        };
        m.valid=method(m.root,"get_Valid",flag);
        m.component=method(m.root,"getComponent",component_type,t,"getComponent(System.Type)");
        m.part=method(m.region,"getPartsObject",m.root,u,"getPartsObject(System.UInt32)");
        m.source=method(m.root,"get_Transform",m.transform);
        if (!m.valid || !m.component || !m.part || database!=a->functions->get_tdb()) return false;
        *this=m;
        return true;
    }
};

struct Check {
    Object root{};
    std::uintptr_t receiver{}, source{}, mesh{};
    std::uint32_t hash{};
    // 接口返回的托管包装在同一轮内短暂持有，离开前逆序交还。
    std::array<Object,3> pins{};
    unsigned count{};
    static bool get(const Api* a,Method m,Object obj,void* arg,Object& out) {
        alignas(16) Result result{};
        if (a->method->invoke(m,obj,&arg,sizeof(arg),&result,sizeof(result))!=REFRAMEWORK_ERROR_NONE
            || result.exception_thrown) return false;
        std::memcpy(&out,result.bytes.data(),sizeof(out));
        return true;
    }
    bool take(const Api* a,Object obj,Type expected) {
        if (!obj || !expected || count==pins.size() || invalid(a,obj,expected)) return false;
        a->managed_object->add_ref(obj);
        pins[count++]=obj;
        return true;
    }
    bool compare(const Api* a) {
        static thread_local Access last;
        if (!last.load(a,a->functions->get_tdb())) return false;
        const auto m=last;
        if (invalid(a,root,m.root)) return false;
        std::uint8_t valid{};
        if (!pose_owner::read(a,m.valid,root,valid) || !valid) return false;
        auto component=[&](Object owner,Type kind,Object& value) {
            if (!kind) return false;
            const auto type=a->type_definition->get_runtime_type(kind);
            return type && get(a,m.component,owner,type,value);
        };
        Object edit{}, face{}, part{}, driver{};
        if (!component(root,m.region,edit) || !take(a,edit,m.region)) return false;
        if (!get(a,m.part,edit,reinterpret_cast<void*>(std::uintptr_t(935285574)),face) || !take(a,face,m.root)
            || !get(a,m.part,edit,reinterpret_cast<void*>(std::uintptr_t(hash)),part) || !take(a,part,m.root)
            || part==face || !component(part,m.motion,driver)) return false;
        if (!driver && !component(part,m.secondary,driver)) return false;
        if (reinterpret_cast<std::uintptr_t>(driver)!=receiver) return false;
        if (source) {
            Object tr{}, target{};
            if (!m.source || !pose_owner::read(a,m.source,face,tr) || reinterpret_cast<std::uintptr_t>(tr)!=source
                || !component(part,m.mesh,target) || reinterpret_cast<std::uintptr_t>(target)!=mesh) return false;
        }
        return m.db==a->functions->get_tdb();
    }
    bool run(const Api* a) noexcept {
        bool ok{};
        // 调用失败时也必须交还已取得的引用。
        try {
            const auto step=[&]{return compare(a);};
            if (!visibility::memory_guard(step,&ok)) ok=false;
        } catch (...) { ok=false; }
        while(count) {
            const auto q=pins[--count];
            try {
                bool done{};
                const auto release=[&]{a->managed_object->release(q);return true;};
                if (!visibility::memory_guard(release,&done)) ok=false;
            } catch (...) { ok=false; }
        }
        return ok;
    }
};

inline int inspect(lua_State* l,const Api* a) {
    const auto n=lua_gettop(l);
    if (!available(a) || !a->method->get_params || !a->type_definition->get_runtime_type
        || !a->managed_object->add_ref || !a->managed_object->release || (n!=3 && n!=5)) return 0;
    Check state{};
    state.root=static_cast<Object>(pointer(l,1));
    if (!state.root) return 0;
    for (int i=2;i<=n;++i) if (!lua_isinteger(l,i) || lua_tointeger(l,i)<=0) return 0;
    if (lua_tointeger(l,2)>UINT32_MAX) return 0;
    state.hash=static_cast<std::uint32_t>(lua_tointeger(l,2));
    state.receiver=static_cast<std::uintptr_t>(lua_tointeger(l,3));
    if (n==5) {
        state.source=static_cast<std::uintptr_t>(lua_tointeger(l,4));
        state.mesh=static_cast<std::uintptr_t>(lua_tointeger(l,5));
    }
    if (!state.run(a)) return 0;
    lua_pushboolean(l,true);
    return 1;
}
}
extern "C" __declspec(dllexport) int wmp_npc_receiver_current(lua_State* l) {
    return wmp::face_review::inspect(l,sdk);
}

#pragma once
// 仅供小型龙人的 12 个 WMP 代理。Plugin.cpp 在 JointRead.hpp 之后包含此头文件。
// 当前根、当前代次、代理与驱动不同、代理父级关系仍由 NpcSmallLinkedPose.bind 核实。
#include "JointRead.hpp"
#include <cfloat>

namespace wmp::proxy_write {
using namespace wmp::joint_batch;
inline constexpr unsigned per_side = 6;
inline constexpr unsigned total = 2*per_side;
static_assert(sizeof(float)==4 && sizeof(lua_Number)==8);
struct MethodsForWrite {
    Database db{};
    Type joint{};
    Method position{},rotation{};
};
struct alignas(16) Pair {
    float position[4]{};
    float rotation[4]{};
};
static_assert(sizeof(Pair)==32 && alignof(Pair)==16);
struct Frame {
    std::array<Object,total> objects{};
    std::array<Pair,total> values{};
};

inline Method setter(const Api* a,Type joint,Type value,Type result,const char* full,const char* name) {
    const auto f=a->type_definition->find_method(joint,full);
    const auto api=a->method;
    if (!f || api->is_static(f) || api->get_num_params(f)!=1
        || api->get_declaring_type(f)!=joint || api->get_return_type(f)!=result
        || !api->get_name(f) || std::string_view(api->get_name(f))!=name) return nullptr;
    unsigned n{};
    REFrameworkMethodParameter param{};
    if (api->get_params(f,&param,static_cast<unsigned>(sizeof(param)),&n)!=REFRAMEWORK_ERROR_NONE
        || n!=1 || param.t!=value) return nullptr;
    return f;
}
inline bool current(const Api* a,const Frame& frame,const MethodsForWrite& m) {
    if (!m.db || m.db!=a->functions->get_tdb() || !m.joint || !m.position || !m.rotation) return false;
    for (const auto object:frame.objects) if (invalid(a,object,m.joint)) return false;
    return m.db==a->functions->get_tdb();
}
inline bool prepare(const Api* a,const Frame& frame,Object owner,MethodsForWrite& out) {
    const auto db=a->functions->get_tdb();
    Methods m{};
    if (!db || !resolve(a,db,m) || invalid(a,owner,m.transform)) return false;
    const auto v=exact(a,db,"via.vec3"), q=exact(a,db,"via.Quaternion"), none=exact(a,db,"System.Void");
    if (!v || !q || !none || !a->method->get_params) return false;
    out={db,m.joint,
         setter(a,m.joint,v,none,"set_LocalPosition(via.vec3)","set_LocalPosition"),
         setter(a,m.joint,q,none,"set_LocalRotation(via.Quaternion)","set_LocalRotation")};
    if (!current(a,frame,out)) return false;
    for (unsigned i=0;i<total;++i) {
        const auto j=frame.objects[i];
        for (unsigned n=0;n<i;++n) if (j==frame.objects[n]) return false;
        alignas(16) Result result{};
        if (!invoke(a,m.owner,j,result)) return false;
        Object actual{};
        std::memcpy(&actual,result.bytes.data(),sizeof(actual));
        if (actual!=owner) return false;
    }
    return a->functions->get_tdb()==db;
}

// Lua 的 sides 保持代理引用。这里只接收该绑定私有的指针数组，绝不保存演员。
inline bool collect_joints(lua_State* l,Frame& frame) {
    if (!plain(l,1) || lua_rawlen(l,1)!=total) return false;
    for (unsigned i=0;i<total;++i) {
        lua_rawgeti(l,1,i+1);
        frame.objects[i]=static_cast<Object>(pointer(l,-1));
        lua_pop(l,1);
        if (!frame.objects[i]) return false;
    }
    return true;
}
enum Slot : int { Db=1, JointType, PositionMethod, RotationMethod, P, Q, X, Y, Z, W };
inline void field(lua_State* l,int slot) {
    lua_pushvalue(l,lua_upvalueindex(slot));
    lua_rawget(l,-2);
}
inline bool components(lua_State* l,int slot,float* dest,unsigned width) {
    field(l,slot);
    if (!plain(l,-1)) return false;
    for (unsigned i=0;i<width;++i) {
        field(l,X+static_cast<int>(i));
        if (lua_type(l,-1)!=LUA_TNUMBER) return false;
        const auto v=lua_tonumber(l,-1);
        lua_pop(l,1);
        if (!std::isfinite(v) || std::abs(v)>FLT_MAX) return false;
        dest[i]=static_cast<float>(v);
    }
    lua_pop(l,1);
    return true;
}
inline bool collect_pose(lua_State* l,Frame& frame) {
    if (!plain(l,2) || lua_rawlen(l,2)!=2) return false;
    for (unsigned side=0;side<2;++side) {
        lua_rawgeti(l,2,side+1);
        if (!plain(l,-1) || lua_rawlen(l,-1)!=per_side) return false;
        for (unsigned i=0;i<per_side;++i) {
            lua_rawgeti(l,-1,i+1);
            auto& row=frame.values[side*per_side+i];
            if (!plain(l,-1) || !components(l,P,row.position,3) || !components(l,Q,row.rotation,4)) return false;
            lua_pop(l,1);
        }
        lua_pop(l,1);
    }
    return true;
}

// 与 REF bindings/Sdk.cpp 的 build_args 一致，位置是 x,y,z,0，旋转是 x,y,z,w。
// 每次只传一个值类型参数，invoke 的长度参数为字节数。
inline bool set_value(const Api* a,Object joint,Method method,float* values) {
    void* args[]{values};
    alignas(16) Result out{};
    const auto rc=a->method->invoke(method,joint,args,static_cast<unsigned>(sizeof(args)),&out,
                                    static_cast<unsigned>(sizeof(out)));
    return rc==REFRAMEWORK_ERROR_NONE && !out.exception_thrown;
}
// 与 REF 的 RETransform::set_joint_local_position/rotation 一样，使用本线程上下文
// 和对齐到 16 字节的本地值。方法、演员、关节的验证仍由 prepare、current 负责。
// 每批重新获取 SDK 接口，不保留任何演员或函数入口。提交后出错不可重复写入。
struct JointCommands {
    using Context=REFrameworkVMContextHandle;
    using Set=void* (*)(Context,Object,void*);
    const Api* api;
    Context context{};
    Set position{},rotation{};
    explicit JointCommands(const Api* a,Method p,Method r):api(a) {
        if (!a->method->get_function || !a->functions->get_vm_context
            || !a->vm_context || !a->vm_context->has_exception) return;
        context=a->functions->get_vm_context();
        if (!context || a->vm_context->has_exception(context)) return;
        const auto load=[&](Method method,Set& output) {
            if (!method) return;
            const auto address=a->method->get_function(method);
            static_assert(sizeof(address)==sizeof(Set));
            std::memcpy(&output,&address,sizeof(output));
        };
        load(p,position);
        load(r,rotation);
        if (position && position==rotation) position=rotation=nullptr;
    }
    template<bool rotate>
    bool send(Object joint,Method method,float (&values)[4]) const {
        const auto set = rotate ? rotation : position;
        if (!set) return set_value(api,joint,method,values);
        alignas(16) float value[4];
        std::memcpy(value,values,sizeof(value));
        set(context,joint,value);
        return !api->vm_context->has_exception(context);
    }
};
inline bool commit(const Api* a,Frame& f,const MethodsForWrite& m) {
    JointCommands pair(a,m.position,m.rotation);
    for (unsigned i=0;i<total;++i) {
        if (!pair.send<false>(f.objects[i],m.position,f.values[i].position)) return false;
        if (!pair.send<true>(f.objects[i],m.rotation,f.values[i].rotation)) return false;
    }
    return true;
}
inline int untouched(lua_State* l) {
    lua_pushboolean(l,0);
    lua_pushliteral(l,"preflight");
    return 2;
}
inline int submit(lua_State* l) {
    const auto a=sdk;
    Frame f{};
    if (lua_gettop(l)!=2 || !available(a) || !collect_joints(l,f) || !collect_pose(l,f)) return untouched(l);
    const MethodsForWrite m{
        static_cast<Database>(pointer(l,lua_upvalueindex(Db))),
        static_cast<Type>(pointer(l,lua_upvalueindex(JointType))),
        static_cast<Method>(pointer(l,lua_upvalueindex(PositionMethod))),
        static_cast<Method>(pointer(l,lua_upvalueindex(RotationMethod)))};
    bool checked{};
    try {
        const auto test=[&]() {return current(a,f,m);};
        if (!visibility::memory_guard(test,&checked) || !checked) return untouched(l);
    } catch (...) { return untouched(l); }

    // 进入执行段就永远不能返回可重试状态。即使第一笔抛错也可能已发生写入。
    bool complete{};
    try {
        const auto write=[&]() {return commit(a,f,m);};
        if (!visibility::memory_guard(write,&complete)) complete=false;
    } catch (...) {complete=false;}
    if (!complete) return luaL_error(l,"Invoke threw an exception");
    lua_pushboolean(l,1);
    return 1;
}
inline int bind(lua_State* l) {
    const auto a=sdk;
    Frame f{};
    const auto owner=static_cast<Object>(pointer(l,2));
    if (lua_gettop(l)!=2 || !owner || !available(a) || !collect_joints(l,f)) return 0;
    MethodsForWrite m{};
    bool ready{};
    try {
        const auto check=[&]() {return prepare(a,f,owner,m);};
        if (!visibility::memory_guard(check,&ready) || !ready) return 0;
    } catch (...) {return 0;}
    // 不把 joint、owner、姿势或任何 SDK 值对象放进原生闭包。
    lua_pushlightuserdata(l,m.db);
    lua_pushlightuserdata(l,m.joint);
    lua_pushlightuserdata(l,m.position);
    lua_pushlightuserdata(l,m.rotation);
    lua_pushliteral(l,"p"); lua_pushliteral(l,"q");
    lua_pushliteral(l,"x"); lua_pushliteral(l,"y"); lua_pushliteral(l,"z"); lua_pushliteral(l,"w");
    lua_pushcclosure(l,submit,W);
    return 1;
}
}
extern "C" __declspec(dllexport) int wmp_joint_write_bind(lua_State* l) {
    return wmp::proxy_write::bind(l);
}

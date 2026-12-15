#pragma once
// 小型龙人坐姿的上身旋转。与 12 个代理的位置/旋转提交分开，保持原写入顺序。
// 在 Plugin.cpp 末尾包含，复用已校验的 REF SDK、方法签名检查与同一种异常边界。
#include "JointWrite.hpp"

namespace wmp::body_rotation {
using namespace wmp::joint_batch;
inline constexpr unsigned limit = 41; // 当前时间线的最大行数。缺骨时按实际行数，超出时走原路。
struct Metadata {
    Database db{};
    Type joint{};
    Method rotation{};
};
struct alignas(16) Quaternion {
    float xyzw[4]{};
};
static_assert(sizeof(Quaternion)==16 && alignof(Quaternion)==16);
struct Frame {
    unsigned count{};
    std::array<Object,limit> joints{};
    std::array<Quaternion,limit> rotations{};
};

inline bool collect_joints(lua_State* l,Frame& frame) {
    if (!plain(l,1)) return false;
    const auto n=lua_rawlen(l,1);
    if (!n || n>limit) return false;
    frame.count=static_cast<unsigned>(n);
    for (unsigned i=0;i<frame.count;++i) {
        lua_rawgeti(l,1,i+1);
        frame.joints[i]=static_cast<Object>(pointer(l,-1));
        lua_pop(l,1);
        if (!frame.joints[i]) return false;
    }
    return true;
}

inline bool current(const Api* a,const Frame& frame,const Metadata& m) {
    if (!m.db || !m.joint || !m.rotation || m.db!=a->functions->get_tdb()) return false;
    for (unsigned i=0;i<frame.count;++i)
        if (invalid(a,frame.joints[i],m.joint)) return false;
    return m.db==a->functions->get_tdb();
}

inline bool prepare(const Api* a,const Frame& frame,Object owner,Metadata& out) {
    const auto db=a->functions->get_tdb();
    Methods methods{};
    if (!db || !a->method->get_params || !resolve(a,db,methods) || invalid(a,owner,methods.transform)) return false;
    const auto q=exact(a,db,"via.Quaternion"), none=exact(a,db,"System.Void");
    if (!q || !none) return false;
    out={db,methods.joint,proxy_write::setter(a,methods.joint,q,none,
         "set_LocalRotation(via.Quaternion)","set_LocalRotation")};
    if (!current(a,frame,out)) return false;
    for (unsigned i=0;i<frame.count;++i) {
        const auto joint=frame.joints[i];
        for (unsigned k=0;k<i;++k) if (joint==frame.joints[k]) return false;
        alignas(16) Result result{};
        if (!invoke(a,methods.owner,joint,result)) return false;
        Object actual{};
        std::memcpy(&actual,result.bytes.data(),sizeof(actual));
        if (actual!=owner) return false;
    }
    return db==a->functions->get_tdb();
}

enum Slot : int { Db=1, JointType, Setter, Count, Partial, X, Y, Z, W };
inline bool collect_rotations(lua_State* l,Frame& frame) {
    if (!plain(l,2) || lua_rawlen(l,2)!=frame.count) return false;
    // 直接读取本帧已有的 targets[i]。只在原生栈上准备一次单精度副本。
    for (unsigned i=0;i<frame.count;++i) {
        lua_rawgeti(l,2,i+1);
        if (!plain(l,-1)) return false;
        for (int k=0;k<4;++k) {
            lua_pushvalue(l,lua_upvalueindex(X+k));
            lua_rawget(l,-2);
            if (lua_type(l,-1)!=LUA_TNUMBER) return false;
            const auto v=lua_tonumber(l,-1);
            lua_pop(l,1);
            if (!std::isfinite(v) || std::abs(v)>FLT_MAX) return false;
            frame.rotations[i].xyzw[k]=static_cast<float>(v);
        }
        lua_pop(l,1);
    }
    return true;
}

// 首次提交前失败可以用旧入口。一旦调用 setter，只记录写完的前缀，
// 不让调用者再提交同一帧。普通坐姿和循环坐稳共用这段逻辑。
struct Submission {
    bool started{}, complete{};
    unsigned count{};
};
inline Submission commit(const Api* a, Frame& frame, const Metadata& m) {
    bool checked{};
    try {
        const auto check=[&]() {return current(a,frame,m);};
        if (!visibility::memory_guard(check,&checked) || !checked) return {};
    } catch (...) {return {};}

    volatile unsigned completed=0;
    bool success{};
    try {
        const auto write=[&]() {
            proxy_write::JointCommands pair(a,nullptr,m.rotation);
            for (unsigned i=0;i<frame.count;++i) {
                if (!pair.send<true>(frame.joints[i],m.rotation,frame.rotations[i].xyzw)) return false;
                completed=i+1;
            }
            return true;
        };
        if (!visibility::memory_guard(write,&success)) success=false;
    } catch (...) {success=false;}
    return {true,success,completed};
}

inline int submit(lua_State* l) {
    const auto a=sdk;
    Frame frame{};
    if (lua_gettop(l)!=2 || !available(a) || !collect_joints(l,frame)
        || lua_tointeger(l,lua_upvalueindex(Count))!=static_cast<lua_Integer>(frame.count)
        || !collect_rotations(l,frame)) return proxy_write::untouched(l);
    const Metadata m{
        static_cast<Database>(pointer(l,lua_upvalueindex(Db))),
        static_cast<Type>(pointer(l,lua_upvalueindex(JointType))),
        static_cast<Method>(pointer(l,lua_upvalueindex(Setter)))};
    const auto result=commit(a,frame,m);
    if (!result.started) return proxy_write::untouched(l);
    if (!result.complete) {
        lua_pushboolean(l,0);
        lua_pushvalue(l,lua_upvalueindex(Partial));
        lua_pushinteger(l,static_cast<lua_Integer>(result.count));
        return 3;
    }
    lua_pushboolean(l,1);
    return 1;
}

inline int bind(lua_State* l) {
    const auto a=sdk;
    if (lua_gettop(l)!=2 || !available(a)) return 0;
    const auto owner=static_cast<Object>(pointer(l,2));
    Frame frame{};
    if (!owner || !collect_joints(l,frame)) return 0;
    Metadata m{};
    bool ready{};
    try {
        const auto check=[&]() {return prepare(a,frame,owner,m);};
        if (!visibility::memory_guard(check,&ready) || !ready) return 0;
    } catch (...) {return 0;}
    // 只保留类型和方法元数据、行数与常量。演员、根和关节均由现役 Lua 绑定持有。
    lua_pushlightuserdata(l,m.db);
    lua_pushlightuserdata(l,m.joint);
    lua_pushlightuserdata(l,m.rotation);
    lua_pushinteger(l,static_cast<lua_Integer>(frame.count));
    lua_pushliteral(l,"partial");
    lua_pushliteral(l,"x"); lua_pushliteral(l,"y"); lua_pushliteral(l,"z"); lua_pushliteral(l,"w");
    lua_pushcclosure(l,submit,W);
    return 1;
}
}
extern "C" __declspec(dllexport) int wmp_joint_rotation_bind(lua_State* l) {
    return wmp::body_rotation::bind(l);
}

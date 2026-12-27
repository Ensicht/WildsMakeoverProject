#pragma once
#include "PoseOwner.hpp"

// 定期检查时在原来的读取点分别核实约束层和左右脚。不保存组件，
// 不写入 IK。字段类型或 SDK 调用有变化时交回原先的逐项处理。
namespace wmp::ground_review {
using namespace joint_batch;
struct Access {
    Database db{};
    Type layer{}, legs{};
    Method timing{}, pause{}, weight{}, mode{}, left{}, right{};

    bool load(const Api* a,Database now) {
        if (!now) return false;
        if (db==now) return true;
        Access m{};
        m.db=now;
        m.layer=exact(a,now,"via.motion.JointConstraintsLayer");
        m.legs=exact(a,now,"via.motion.IkLeg2");
        const auto flag=exact(a,now,"System.Boolean");
        const auto number=exact(a,now,"System.Single");
        const auto ctrl=exact(a,now,"via.motion.IkLeg2.EffectorCtrl");
        const auto pos=exact(a,now,"via.vec3");
        const auto td=a->type_definition;
        if (!m.layer || !m.legs || !flag || !number || !ctrl || !pos
            || !td->is_valuetype(ctrl) || td->get_valuetype_size(ctrl)!=1
            || !td->is_valuetype(pos)) return false;
        const auto span=td->get_valuetype_size(pos);
        if (span!=12 && span!=16) return false;
        m.timing=pose_owner::getter(a,m.layer,"get_EnabledOverrideUpdateTiming",flag);
        m.pause=pose_owner::getter(a,m.layer,"get_Pause",flag);
        m.weight=pose_owner::getter(a,m.layer,"get_BlendRate",number);
        m.mode=pose_owner::getter(a,m.legs,"get_FootPositionCtrl",ctrl);
        m.left=pose_owner::getter(a,m.legs,"get_LeftFootPos",pos);
        m.right=pose_owner::getter(a,m.legs,"get_RightFootPos",pos);
        if (!m.timing || !m.pause || !m.weight || !m.mode || !m.left || !m.right
            || now!=a->functions->get_tdb()) return false;
        *this=m;
        return true;
    }
};
struct Request {
    Object receiver{};
    unsigned char mode{};
    double lift{},left{},right{};
    bool same(const std::array<float,3>& v,double z) const {
        return std::abs(v[0]) < 1e-5 && std::abs(v[1]-lift) < 1e-5 && std::abs(v[2]-z) < 1e-5;
    }
    bool matches(const Api* a) const {
        static thread_local Access cached;
        if (!cached.load(a,a->functions->get_tdb())) return false;
        const auto f=cached;
        using pose_owner::read;
        std::uint8_t value{};
        if (!mode) {
            // REF 的反射入口把 System.Single 返回值提升为 double。
            double amount{};
            return !invalid(a,receiver,f.layer)
                && read(a,f.timing,receiver,value) && value==1
                && read(a,f.pause,receiver,value) && !value
                && read(a,f.weight,receiver,amount) && amount==1.
                && f.db==a->functions->get_tdb();
        }
        std::array<float,3> point{};
        return !invalid(a,receiver,f.legs)
            && read(a,f.mode,receiver,value) && value==mode
            && read(a,f.left,receiver,point) && same(point,left)
            && read(a,f.right,receiver,point) && same(point,right)
            && f.db==a->functions->get_tdb();
    }
};
// 仅对仍然一致的控制器返回 true。发生变化时，原 Lua 负责判断和恢复。
inline int check(lua_State* l,const Api* a) {
    if (!available(a)) return 0;
    Request r{};
    r.receiver=static_cast<Object>(pointer(l,1));
    if (!r.receiver) return 0;
    const auto n=lua_gettop(l);
    if (n==5) {
        if (!lua_isinteger(l,2)) return 0;
        const auto mode=lua_tointeger(l,2);
        if (mode<=0 || mode>UINT8_MAX) return 0;
        for (int i=3;i<=5;++i) if (lua_type(l,i)!=LUA_TNUMBER) return 0;
        r.mode=static_cast<unsigned char>(mode);
        r.lift=lua_tonumber(l,3);
        r.left=lua_tonumber(l,4);
        r.right=lua_tonumber(l,5);
    } else if (n!=1) return 0;
    try {
        bool pass{};
        const auto call=[&]{return r.matches(a);};
        if (!visibility::memory_guard(call,&pass) || !pass) return 0;
    } catch (...) {return 0;}
    lua_pushboolean(l,1);
    return 1;
}
}
extern "C" __declspec(dllexport) int wmp_ground_current(lua_State* l) {
    return wmp::ground_review::check(l,sdk);
}

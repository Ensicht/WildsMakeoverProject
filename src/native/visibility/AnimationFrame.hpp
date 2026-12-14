#pragma once

#include "ComponentRead.hpp"

// 只合并动作时钟的读取。每次调用都向现役 Motion 取第 0 层，
// 不保存上一帧的层、动作编号或时间。未识别的接口交给原 Lua 读取。
namespace wmp::animation_frame {
using namespace joint_batch;

struct Access {
    Database db{};
    Type motion{},layer{};
    Method first{},bank{},id{},frame{};
    bool load(const Api* a,Database now) {
        if (!now) return false;
        if (db==now) return true;
        Access m{};
        const auto type=[&](const char* name){return exact(a,now,name);};
        m.motion=type("via.motion.Motion");
        m.layer=type("via.motion.TreeLayer");
        const auto number=type("System.UInt32"), clockType=type("System.Single");
        if (!m.motion || !m.layer || !number || !clockType) return false;
        m.first=component_read::method(a,m.motion,"getLayer",m.layer,number,"getLayer(System.UInt32)");
        m.bank=pose_owner::getter(a,m.layer,"get_MotionBankID",number);
        m.id=pose_owner::getter(a,m.layer,"get_MotionID",number);
        m.frame=pose_owner::getter(a,m.layer,"get_Frame",clockType);
        if (!m.first || !m.bank || !m.id || !m.frame || now!=a->functions->get_tdb()) return false;
        m.db=now;
        *this=m;
        return true;
    }
};
struct Reading {
    Object motion{},lease{};
    std::uint32_t expected{},bank{},id{};
    // get_Frame 声明为 Single，REF 的方法调用层按 double 交回标量。
    // 和 Lua 读取相同，不把返回区按内存中的原始浮点字段解释。
    double frame{};

    bool sample(const Api* a) {
        static thread_local Access current;
        if (!current.load(a,a->functions->get_tdb())) return false;
        const auto m=current;
        if (invalid(a,motion,m.motion)) return false;
        Object layer{};
        // 参数为值类型 UInt32 的 0。仍由 REF 调用公开 getLayer。
        if (!component_read::get(a,m.first,motion,nullptr,layer) || invalid(a,layer,m.layer))
            return false;
        a->managed_object->add_ref(layer);
        lease=layer;
        if (!pose_owner::read(a,m.bank,layer,bank)) return false;
        if (bank==expected && (!pose_owner::read(a,m.id,layer,id) ||
                              !pose_owner::read(a,m.frame,layer,frame))) return false;
        return m.db==a->functions->get_tdb();
    }

    bool run(const Api* a) noexcept {
        bool ok{};
        try {
            const auto body=[&]{return sample(a);};
            if (!visibility::memory_guard(body,&ok)) ok=false;
        } catch (...) {ok=false;}
        if (lease) {
            bool done{};
            try {
                const auto release=[&]{a->managed_object->release(lease);return true;};
                if (!visibility::memory_guard(release,&done) || !done) ok=false;
            } catch (...) {ok=false;}
        }
        return ok;
    }
};
inline int read_frame(lua_State* l,const Api* a) {
    if (!available(a) || !a->method->get_params || !a->method->get_name ||
        !a->managed_object->add_ref || !a->managed_object->release ||
        lua_gettop(l)!=2 || !lua_isinteger(l,2)) return 0;
    const auto bank=lua_tointeger(l,2);
    if (bank<0 || static_cast<unsigned long long>(bank)>UINT32_MAX) return 0;
    Reading r{};
    r.motion=static_cast<Object>(pointer(l,1));
    r.expected=static_cast<std::uint32_t>(bank);
    if (!r.motion || !r.run(a)) return 0;
    lua_pushinteger(l,r.bank);
    if (r.bank!=r.expected) return 1;
    lua_pushinteger(l,r.id);
    lua_pushnumber(l,r.frame);
    return 3;
}
}
extern "C" __declspec(dllexport) int wmp_ground_animation(lua_State* l) {
    return wmp::animation_frame::read_frame(l,sdk);
}

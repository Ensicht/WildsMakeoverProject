#pragma once
#include "SeatedSample.hpp"
#include "JointRead.hpp"

// 只服务坐定且没有混合的循环帧。保持原样读取关节，再按同一顺序提交。
// 上帧的记录只用于判断归还权；本帧每个动作值都重新取。对象的存活期由原有 Lua 登记控制。
namespace wmp::seated_loop {
using namespace joint_batch;
using sit_loop::Q;
inline constexpr unsigned limit=body_rotation::limit;
struct Restore {
    Q original{},written{};
    bool started{},applied{};
};
struct Frame {
    body_rotation::Metadata context{};
    double threshold{};
    unsigned count{},total{},tracks{};
    std::uint64_t mask{}, arm_slots{};
    std::array<sit_loop::Row,limit> plan;
    std::array<Q,limit> local{};
    std::array<Restore,limit> history{};
    bool fresh{};
    bool output(unsigned i)const {return (mask>>i)&1;}
    bool may_adjust(unsigned i)const {return (arm_slots>>i)&1;}
};
static_assert(3*limit<=capacity);
using Inputs=ReadBatch<3*limit>;
enum Slot : int { State=1, References, Track, FirstKey };
// 地坐轨道内的坐标字段不变。只随绑定保存字段名，每帧仍读新姿态和覆盖后的旋转。
inline void axes(lua_State* l) {
    lua_pushliteral(l,"x");lua_pushliteral(l,"y");lua_pushliteral(l,"z");lua_pushliteral(l,"w");
}
inline Frame* state(lua_State* l) {
    if (lua_rawlen(l,lua_upvalueindex(State))!=sizeof(Frame)) return nullptr;
    return static_cast<Frame*>(lua_touserdata(l,lua_upvalueindex(State)));
}
inline bool joints(lua_State* l,int index,const Frame& s,Inputs* batch,body_rotation::Frame* output) {
    if (!plain(l,index) || lua_rawlen(l,index)!=s.total) return false;
    lua_rawgeti(l,index,0);
    auto db=static_cast<Database>(pointer(l,-1));
    lua_pop(l,1);
    if (!db || (s.context.db && s.context.db!=db)) return false;
    if (batch) batch->db=db;
    if (output) output->count=s.count;
    unsigned cursor=0;
    for (unsigned i=0;i<s.count;++i) {
        const int k=s.plan[i].parent;
        const unsigned span=k>0?1:k==0?2:3;
        for (unsigned j=0;j<span;++j) {
            if (!batch && j>0) continue;
            const unsigned ix=cursor+j;
            lua_rawgeti(l,index,ix+1);
            const auto ptr=static_cast<Object>(pointer(l,-1));lua_pop(l,1);
            if (!ptr) return false;
            if (batch) {
                batch->joints[ix]=ptr;
                batch->slots[ix]=j?1:3;
            }
            if (output && j==0) output->joints[i]=ptr;
        }
        cursor+=span;
    }
    if (batch) batch->count=cursor;
    return true;
}
inline bool get(lua_State* l,int n,Q& out) {
    if (!plain(l,n)) return false;
    for (int at=0;at<4;++at) {
        lua_pushvalue(l,lua_upvalueindex(FirstKey+at));
        if (lua_rawget(l,n)!=LUA_TNUMBER) return false;
        out[at]=lua_tonumber(l,-1);lua_pop(l,1);
    }
    return sit_loop::finite(out);
}
inline bool read(lua_State* l,int n,unsigned row,Q& out) {
    if (lua_rawgeti(l,n,row+1)!=LUA_TTABLE || !get(l,lua_gettop(l),out)) return false;
    lua_pop(l,1);
    return true;
}
inline bool put(lua_State* l,int n,const Q& q) {
    if (!plain(l,n)) return false;
    for (int at=0;at<4;++at) {
        lua_pushvalue(l,lua_upvalueindex(FirstKey+at));lua_pushnumber(l,q[at]);lua_rawset(l,n);
    }
    return true;
}
inline bool output(lua_State* l,int n,unsigned row,const Q& q) {
    if (lua_rawgeti(l,n,row+1)!=LUA_TTABLE || !put(l,lua_gettop(l),q)) return false;
    lua_pop(l,1);
    return true;
}
inline bool seed(lua_State* l,Frame& s) {
    if (!plain(l,7)||lua_rawlen(l,7)!=s.count) return false;
    for (unsigned i=0;i<s.count;++i) {
        if (lua_rawgeti(l,7,i+1)!=LUA_TTABLE || !plain(l,-1)) return false;
        auto& h=s.history[i];
        lua_pushliteral(l,"original");
        h.started=lua_rawget(l,-2)!=LUA_TNIL;
        if (h.started && !get(l,lua_gettop(l),h.original)) return false;
        lua_pop(l,1);
        lua_pushliteral(l,"written");
        h.applied=lua_rawget(l,-2)!=LUA_TNIL;
        if (h.applied && !get(l,lua_gettop(l),h.written)) return false;
        lua_pop(l,2);
    }
    return true;
}
inline Q read_q(const Inputs& in,unsigned index) {
    const auto& v=in.values[index];
    return {v[0],v[1],v[2],v[3]};
}
inline int evaluate(lua_State* l) {
    auto s=state(l);
    if (!s || lua_gettop(l)!=7 || !lua_isinteger(l,1) || lua_type(l,2)!=LUA_TNUMBER ||
        !plain(l,4) || !plain(l,5) || !plain(l,6) || !available(sdk)) return 0;
    s->fresh=false;
    if (!lua_isnil(l,7) && !seed(l,*s)) return 0;
    size_t len{};
    const auto track=lua_tolstring(l,lua_upvalueindex(Track),&len);
    const auto frame=lua_tointeger(l,1);
    const auto mix=lua_tonumber(l,2);
    const auto stride=std::size_t{s->tracks}*8;
    if (!track || frame<0 || !(mix>=0 && mix<1) ||
        std::uint64_t(frame)+(mix>0)>=len/stride) return 0;
    Q heading;
    if (!get(l,3,heading)) return 0;
    Inputs in{};
    if (!joints(l,lua_upvalueindex(References),*s,&in,nullptr)) return 0;
    // 先解码不可变轨道。轨道异常时没有调用 SDK。
    std::array<Q,limit> world,local;
    for (unsigned i=0;i<s->count;++i) {
        const auto& row=s->plan[i];
        Q animated;
        if (!sit_loop::interpolate(track+stride*frame+8ull*(row.track-1),stride,mix,animated)) return 0;
        world[i]=sit_loop::compose(heading,sit_loop::compose(animated,row.base));
    }
    bool ok{};
    try {
        const auto sample=[&]{return in.run(sdk,false);};
        if (!visibility::memory_guard(sample,&ok)) ok=false;
    } catch (...) {ok=false;}
    if (!ok) {lua_pushboolean(l,0);return 1;}
    unsigned cursor=0;
    for (unsigned i=0;i<s->count;++i) {
        const int k=s->plan[i].parent;
        ++cursor;
        Q parent;
        if (k>0) parent=world[k-1];
        else {
            parent=read_q(in,cursor++);
            if (k<0) parent=sit_loop::compose(world[-k-1],sit_loop::local(read_q(in,cursor++),parent));
        }
        local[i]=sit_loop::local(parent,world[i]);
        if (!sit_loop::finite(local[i])) return 0;
        if (s->output(i) && !output(l,4,i,world[i])) return 0;
        if (s->may_adjust(i) && !output(l,5,i,local[i])) return 0;
    }
    if (!put(l,6,read_q(in,1))) return 0;
    cursor=0;
    for (unsigned i=0;i<s->count;++i) {
        auto& h=s->history[i];
        const auto q=read_q(in,cursor);
        const auto& prev=h.written;
        const double dot=q[0]*prev[0]+q[1]*prev[1]+q[2]*prev[2]+q[3]*prev[3];
        if (!h.applied || std::abs(dot)<=s->threshold) {
            h.original=q;
            h.started=true;
        }
        const int k=s->plan[i].parent;
        cursor+=k>0?1:k==0?2:3;
        s->local[i]=local[i];
    }
    s->fresh=true;
    lua_pushboolean(l,1);return 1;
}
// 回到原路径时恢复 Lua 行。上一帧的输入、已完成的写入、本次求得的值分开交还。
inline int unwind(lua_State* l) {
    auto s=state(l);
    if (!s || lua_gettop(l)!=1 || !lua_isinteger(l,1)) return 0;
    const auto index=lua_tointeger(l,1);
    if (index<=0 || index>s->count) return 0;
    const auto i=static_cast<unsigned>(index-1);
    const auto& h=s->history[i];
    for (double v:h.original) {if(h.started) lua_pushnumber(l,v); else lua_pushnil(l);}
    for (double v:h.written) {if(h.applied) lua_pushnumber(l,v); else lua_pushnil(l);}
    for (double v:s->local[i]) lua_pushnumber(l,v);
    return 12;
}
inline int submit(lua_State* l) {
    auto s=state(l);
    if (!s || !s->fresh || lua_gettop(l)!=1 || !plain(l,1) || !available(sdk)) return 0;
    s->fresh=false;
    body_rotation::Frame frame{};
    if (!joints(l,lua_upvalueindex(References),*s,nullptr,&frame)) return 0;
    // 只有手臂可改写局部旋转。其他关节仍按本帧计算结果与原顺序提交。
    for (unsigned i=0;i<s->count;i++) {
        auto& q=s->local[i];
        if (s->may_adjust(i) && !read(l,1,i,q)) return 0;
        for (unsigned j=0;j<4;++j) {
            auto f=static_cast<float>(q[j]);
            if (!std::isfinite(f)) return 0;
            frame.rotations[i].xyzw[j]=f;
        }
    }
    const auto result=body_rotation::commit(sdk,frame,s->context);
    if (!result.started) return 0;
    for (unsigned i=0;i<result.count;++i) {
        auto& h=s->history[i];
        h.applied=true;
        h.written=s->local[i];
    }
    if (!result.complete) {lua_pushboolean(l,0);lua_pushinteger(l,result.count);return 2;}
    lua_pushboolean(l,1);return 1;
}

inline int bind(lua_State* l,const Api* a) {
    // 没有显式指定可调关节时，沿用原来整条祖先链的读写范围。
    std::uint64_t slots{};
    const bool scoped=lua_gettop(l)==8;
    if (scoped) {
        if (!lua_isinteger(l,8) || lua_tointeger(l,8)<0) return 0;
        slots=static_cast<std::uint64_t>(lua_tointeger(l,8));
        lua_pop(l,1);
    }
    if (lua_gettop(l)!=7 || !available(a) || !plain(l,1) ||
        lua_type(l,2)!=LUA_TSTRING || lua_type(l,3)!=LUA_TSTRING ||
        !lua_isinteger(l,4) || !lua_isinteger(l,5) || lua_type(l,7)!=LUA_TNUMBER) return 0;
    const auto owner=static_cast<Object>(pointer(l,6));
    const auto count=lua_tointeger(l,4),mask=lua_tointeger(l,5);
    const auto spec=lua_rawlen(l,2),bytes=lua_rawlen(l,3);
    const auto threshold=lua_tonumber(l,7);
    if (!owner || mask<=0 || !spec || spec%sizeof(sit_loop::Row) || spec/sizeof(sit_loop::Row)>limit ||
        count<=0 || count>UINT32_MAX || static_cast<std::uint64_t>(count)>bytes/8 || bytes%(count*8) ||
        !(threshold>0 && threshold<1)) return 0;
    auto s=static_cast<Frame*>(lua_newuserdatauv(l,sizeof(Frame),0));
    ::new (s) Frame{};
    s->tracks=static_cast<unsigned>(count);
    s->count=static_cast<unsigned>(spec/sizeof(sit_loop::Row));
    s->mask=static_cast<std::uint64_t>(mask);
    s->arm_slots=scoped?slots:s->mask;
    if (s->arm_slots & ~s->mask) return 0;
    s->threshold=threshold;
    std::memcpy(s->plan.data(),lua_tostring(l,2),spec);
    if (!s->output(0) || s->plan[0].parent!=0 || (s->mask>>s->count)!=0) return 0;
    for(unsigned i=0;i<s->count;++i) {
        const auto& row=s->plan[i];
        const int k=row.parent;
        const int idx=static_cast<int>(i);
        if (!row.track || row.track>s->tracks || k>idx || k< -idx || !sit_loop::finite(row.base)) return 0;
        s->total+=k>0?1:k==0?2:3;
    }
    body_rotation::Frame frame{};
    Inputs init{};
    if (!joints(l,1,*s,&init,&frame)) return 0;
    bool ok{};
    try {
        const auto check=[&]{return body_rotation::prepare(a,frame,owner,s->context)&&init.db==s->context.db;};
        if (!visibility::memory_guard(check,&ok)||!ok) return 0;
    } catch (...) {return 0;}
    lua_pushvalue(l,8);lua_pushvalue(l,1);lua_pushvalue(l,3);
    axes(l);lua_pushcclosure(l,evaluate,7);
    lua_pushvalue(l,8);lua_pushvalue(l,1);
    lua_pushnil(l);axes(l);lua_pushcclosure(l,submit,7);
    lua_pushvalue(l,8);
    lua_pushcclosure(l,unwind,1);
    return 3;
}
}
extern "C" __declspec(dllexport) int wmp_seated_loop_bind(lua_State* l) {
    return wmp::seated_loop::bind(l,sdk);
}

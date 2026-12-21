#pragma once
// 仅处理从髋到两手的有序链。只读本帧的实际位置、朝向、两膝目标，
// 双侧均完整时写入六个私有数值槽。关节写入仍由原来的身体提交阶段执行。
#include "LinkedNumeric.hpp"
#include "JointRotation.hpp"

namespace wmp::seated_hands {
using namespace linked_numeric;
using namespace leg_math;
constexpr unsigned limit=body_rotation::limit;
struct Node { int parent, slot, child; };
struct Plan { Node chain[limit]; int count; int arms[2][3]; };

inline bool arm(const Vec* p,Vec knee,Vec offset,Quat heading,double weight,
                const Quat* world,Quat* local) {
    const Vec u=p[1]-p[0], f=p[2]-p[1];
    const double first=length(u), second=length(f);
    if (!(first>1e-6 && second>1e-6)) return false;
    const double total=first+second;
    const Vec goal=knee+rotate(heading,offset)*total;
    const Vec delta=(p[2]+(goal-p[2])*weight)-p[0];
    const double span=length(delta);
    Vec direction{};
    if (!unit(delta,direction)&&!unit(p[2]-p[0],direction)) return false;
    const Vec wrist=p[0]+direction*(std::max)(std::abs(first-second),(std::min)(total,span));
    Vec elbow{};
    if (!point(p[0],wrist,first,second,p[1],u,elbow)) return false;
    const Vec bend=cross(u,f);
    Quat upper,lower;
    if (!aim(world[0],rotate(inv(world[0]),u),elbow-p[0],bend,upper)
        ||!aim(world[1],rotate(inv(world[1]),f),wrist-elbow,bend,lower)) return false;
    // 保留原动作的手掌方向，父旋转取实际的中间关节，不能假设两条手链结构一样。
    const Quat up=product(world[0],inv(local[0]));
    const Quat lo=product(upper,product(inv(world[0]),product(world[1],inv(local[1]))));
    const Quat hand=product(lower,product(inv(world[1]),product(world[2],inv(local[2]))));
    local[0]=product(inv(up),upper);
    local[1]=product(inv(lo),lower);
    local[2]=product(inv(hand),world[2]);
    return finite(local[0]) && finite(local[1]) && finite(local[2]);
}

inline bool xyz_at(lua_State* l,int i,Vec& p) {
    lua_pushvalue(l,i);
    const bool ok=plain(l,-1)&&get(l,Kx,p.x)&&get(l,Ky,p.y)&&get(l,Kz,p.z);
    lua_pop(l,1);
    return ok;
}
inline int solve_both(lua_State* l) {
    const int spec=lua_upvalueindex(Data);
    if (lua_gettop(l)!=12 || lua_type(l,spec)!=LUA_TUSERDATA || lua_rawlen(l,spec)!=sizeof(Plan)
        || !plain(l,1) || !plain(l,2) || !plain(l,3) || !plain(l,12)) return 0;
    const auto& plan=*static_cast<const Plan*>(lua_touserdata(l,spec));
    if(plan.count<6 || plan.count>static_cast<int>(limit)) return 0;
    Vec position[limit+1]{};
    if (!xyz_at(l,4,position[0])) return 0;
    for(int i=0;i<plan.count;++i) {
        const Node& r=plan.chain[i];
        if(r.parent<0 || r.parent>i || r.slot<=0 || r.child<=0) return 0;
        Vec end,start;Quat source,dest;
        if (!vector(l,1,r.child,end)|| !vector(l,1,r.slot,start)
            || !rotation(l,1,-r.slot,source) || !rotation(l,2,r.slot,dest)) return 0;
        position[i+1]=position[r.parent]+rotate(dest,rotate(inv(source),end-start));
    }
    Quat heading{};
    lua_pushvalue(l,5);
    if (!plain(l,-1)|| !get(l,Kx,heading.x)|| !get(l,Ky,heading.y)
        || !get(l,Kz,heading.z)|| !get(l,Kw,heading.w)) return 0;
    lua_pop(l,1);
    Quat result[6];
    for(int side=0;side<2;++side) {
        const int start=6+side*3;
        Vec p[3],knee,offset;Quat world[3];
        auto local=result+3*side;
        if (!xyz_at(l,start,knee) || !xyz_at(l,start+1,offset) || lua_type(l,start+2)!=LUA_TNUMBER) return 0;
        const auto weight=lua_tonumber(l,start+2);
        if (!(weight>0.&&weight<=1.)) return 0;
        for (int i=0;i<3;++i) {
            const int index=plan.arms[side][i];
            if(index<1 || index>plan.count) return 0;
            const int slot=plan.chain[index-1].child;
            p[i]=position[index];
            if (!rotation(l,2,slot,world[i])|| !rotation(l,3,slot,local[i])) return 0;
        }
        if (!arm(p,knee,offset,heading,weight,world,local)) return 0;
    }
    for (int i=0;i<6;++i) {
        const auto q=result[i];
        lua_rawgeti(l,12,i+1);
        if (!plain(l,-1)) return 0;
        put(l,Kx,q.x); put(l,Ky,q.y); put(l,Kz,q.z); put(l,Kw,q.w);
        lua_pop(l,1);
    }
    lua_pushboolean(l,1);
    return 1;
}

inline int bind_hands(lua_State* l) {
    if(lua_gettop(l)!=1 || !plain(l,1)) return 0;
    const auto n=lua_rawlen(l,1);
    if(n<24 || n>limit*3+6 || n%3!=0) return 0;
    int pos{};
    const auto next=[&](int low,int high)->int {
        lua_rawgeti(l,1,++pos);
        const auto x=lua_isinteger(l,-1)?lua_tointeger(l,-1):-1;
        lua_pop(l,1);
        return x>=low && x<=high ? static_cast<int>(x) : -1;
    };
    Plan plan{};
    plan.count=static_cast<int>((n-6)/3);
    for(int i=0;i<plan.count;++i) {
        auto& row=plan.chain[i];
        row={next(0,i),next(1,limit),next(1,limit)};
        if(row.parent<0 || row.slot<1 || row.child<1 || row.slot==row.child
           || (row.parent && plan.chain[row.parent-1].child!=row.slot)) return 0;
    }
    bool used[limit+1]{};
    for(auto& side:plan.arms) {
        int parent=0;
        for(auto& index:side) {
            index=next(1,plan.count);
            if(index<1) return 0;
            const auto& r=plan.chain[index-1];
            if(used[r.child] || (parent&&r.parent!=parent)) return 0;
            parent=index;used[r.child]=true;
        }
    }
    new (lua_newuserdatauv(l,sizeof(Plan),0)) Plan(plan);
    lua_pushliteral(l,"p");lua_pushliteral(l,"q");lua_pushliteral(l,"x");
    lua_pushliteral(l,"y");lua_pushliteral(l,"z");lua_pushliteral(l,"w");
    lua_pushcclosure(l,solve_both,Kw);
    return 1;
}
}
extern "C" __declspec(dllexport) int wmp_seated_hands(lua_State* l) {
    return wmp::seated_hands::bind_hands(l);
}

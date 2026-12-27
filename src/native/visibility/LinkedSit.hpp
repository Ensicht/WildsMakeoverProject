#pragma once
#include "LinkedNumeric.hpp"

// 仅处理无混合的坐定帧。输入是已采样的当前骨点、对应帧的轨道和静止参数。
// 手部仍沿用 Lua 的接触计算，输入是同一帧求出的两个膝位。过渡和退化全部回原路径。
namespace wmp::linked_sit {
using namespace leg_math;
using namespace linked_numeric;
struct Rest {
    Vec socket;
    Quat thigh,knee,instep,toe;
    bool under[6]{};
};
struct Specs { Rig rig; Rest rest[2]; };
struct SitFrame {
    Frame frame;
    Vec side,source;
    Quat hip,heading;
    double femurs{};
    Quat turns[10];
    Vec points[2][4];
};
inline bool span(lua_State* l,SitFrame& f) {
    if (!plain(l,9)||!plain(l,10)||lua_type(l,11)!=LUA_TSTRING||!lua_isinteger(l,12)||!lua_isinteger(l,13)) return false;
    size_t bytes{};
    const auto* packed=lua_tolstring(l,11,&bytes);
    const auto tracks=lua_tointeger(l,12),index=lua_tointeger(l,13);
    double t{};
    if (tracks<10||static_cast<size_t>(tracks)>bytes/8||index<0||!number(l,14,t)||!(t>=0&&t<1)) return false;
    const size_t stride=static_cast<size_t>(tracks)*8,first=static_cast<size_t>(index),rows=bytes/stride;
    if (bytes%stride||first>=rows||(t>0&&first+1>=rows)) return false;
    for (size_t j=0;j<10;j++) {
        sit_loop::Q q;
        if (!sit_loop::interpolate(packed+stride*first+8*j,stride,t,q)) return false;
        f.turns[j]={q[0],q[1],q[2],q[3]};
    }
    Numbers a{l,9},b{l,10};
    for (auto& side:f.points) for (auto& v:side) {
        const Vec start=a.vector();
        v=t==0?start:start+(b.vector()-start)*t;
    }
    return !a.any_error&&!b.any_error&&number(l,15,f.femurs)&&f.femurs>0;
}
inline double floor_height(lua_State* l,int i,const Transform (&sole)[3],const Leg& s,double k) {
    // 资料随套装绑定，不限制一件衣装可提供的支撑面数量。没有盒子就用鞋跟与前掌。
    double low=inf;
    for (int j=0;j<3;++j) {
        lua_rawgeti(l,lua_upvalueindex(Kw+1),i*3+j+1);
        if (!plain(l,-1)) return -inf;
        const size_t n=lua_rawlen(l,-1);
        if (n>0) {
            const auto& p=sole[j];
            if (n%6||n>static_cast<size_t>((std::numeric_limits<int>::max)())) return -inf;
            const Vec axis=rotate(inv(p.q),Y);
            Numbers reader{l,lua_gettop(l)};
            for (size_t j0=0;j0<n;j0+=6) {
                const auto a=reader.vector();
                const auto b=reader.vector();
                const double edge=(std::min)(axis.x*a.x,axis.x*b.x)+(std::min)(axis.y*a.y,axis.y*b.y)
                                  +(std::min)(axis.z*a.z,axis.z*b.z);
                low=(std::min)(low,p.p.y+edge*k);
            }
            if (reader.any_error) return -inf;
        }
        lua_pop(l,1);
    }
    if (low<inf) return low;
    const Vec dy=rotate(product(sole[0].q,inv(s.foot)),{0,s.height*k,0});
    return (std::min)(sole[0].p.y-dy.y,(std::min)(sole[1].p.y,sole[2].p.y));
}
inline void lift_shoe(Vec hip,Vec& knee,Vec& ankle,double raise,double a,double b) {
    Vec end=ankle+Vec{0.,raise,0.};
    const Vec delta=end-hip,r=reject(delta,Y);
    const double flat=length(r),reach=a+b;
    if (flat>1e-6&&length(delta)>reach&&std::abs(delta.y)<reach) {
        end=hip+(Vec{0.,delta.y,0.}+r*(std::sqrt(reach*reach-delta.y*delta.y)/flat));
    }
    Vec fitKnee;
    if (point(hip,end,a,b,knee,knee-hip,fitKnee)) {knee=fitKnee;ankle=end;}
}
inline bool solve_side(lua_State* l,int i,const SitFrame& f,const Leg& s,const Rest& rest,
                     Vec target,Transform (&out)[6],Vec& resultKnee) {
    const auto& p=f.points[i];
    Vec u,d;
    if (!unit(p[1]-p[0],u)||!unit(p[2]-p[1],d)) return false;
    const Vec origin=follow({target,f.hip},rest.socket,f.frame.scale);
    const double scale=f.frame.scale,upper=s.a*scale,lower=s.b*scale;
    Vec knee=origin+rotate(f.heading,u)*upper;
    Vec ankle=knee+rotate(f.heading,d)*lower;
    const auto orient=[&](int index,Quat basis) {return product(f.heading,product(f.turns[i*5+index],basis));};
    Quat foot=orient(2,s.foot),front=orient(3,rest.instep),toe=orient(4,rest.toe);
    Vec a,b;
    Quat turn;
    if (unit(rotate({},rotate(foot,s.bind[3].p)+rotate(front,s.bind[4].p)),a)
        &&unit(rotate(f.heading,p[3]-p[2]),b)&&swing({},a,b,f.side,turn)) {
        foot=product(turn,foot);front=product(turn,front);toe=product(turn,toe);
    }
    const Vec dx=rotate(foot,s.bind[3].p)*scale,dy=rotate(front,s.bind[4].p)*scale;
    Transform shoes[3]={{ankle,foot},{ankle+dx,front},{(ankle+dx)+dy,toe}};
    const double raise=f.source.y-floor_height(l,i,shoes,s,scale);
    if (!std::isfinite(raise)) return false;
    if (raise>0) {
        lift_shoe(origin,knee,ankle,raise,upper,lower);
        shoes[0].p=ankle; shoes[1].p=ankle+dx; shoes[2].p=shoes[1].p+dy;
    }
    Quat upperQ,lowerQ;
    if (!aim(orient(0,rest.thigh),s.bind[0].p,knee-origin,f.side,upperQ)
        ||!aim(orient(1,rest.knee),s.lower,ankle-knee,f.side,lowerQ)) return false;
    const Transform goals[6]={{origin,upperQ},{knee,lowerQ},
        {follow({knee,lowerQ},s.bind[1].p,scale),product(lowerQ,s.bind[1].q)},shoes[0],shoes[1],shoes[2]};
    const Quat change=product(f.hip,inv(f.frame.hip.q));
    for (int j=0;j<6;++j) {
        Transform parent=j==4?goals[3]:f.frame.drivers.leg[i][j];
        if (j!=4&&rest.under[j]) {
            parent.p=target+rotate(change,parent.p-f.frame.hip.p);
            parent.q=product(change,parent.q);
        }
        out[j]=local_pose(goals[j],parent,0.,1./scale);
    }
    resultKnee=knee;
    return true;
}
inline bool get_axis(lua_State* l,int index,Quat& q) {
    return plain(l,index)&&get(l,Kx,q.x)&&get(l,Ky,q.y)&&get(l,Kz,q.z)&&get(l,Kw,q.w);
}
inline int compute(lua_State* l) {
    if (lua_gettop(l)!=17||lua_type(l,lua_upvalueindex(Data))!=LUA_TUSERDATA
        ||lua_rawlen(l,lua_upvalueindex(Data))!=sizeof(Specs)||!plain(l,lua_upvalueindex(Kw+1))) return 0;
    const auto* specs=static_cast<const Specs*>(lua_touserdata(l,lua_upvalueindex(Data)));
    SitFrame f{};
    if (!specs||!number(l,2,f.frame.scale)||!(f.frame.scale>0)||!read_frame(l,1,f.frame)
        ||!number(l,3,f.source.x)||!number(l,4,f.source.y)||!number(l,5,f.source.z)
        ||!span(l,f)||!plain(l,17)) return 0;
    lua_pushvalue(l,6);if (!get_axis(l,-1,f.hip)) return 0;lua_pop(l,1);
    lua_pushvalue(l,7);if (!get_axis(l,-1,f.heading)) return 0;lua_pop(l,1);
    lua_pushvalue(l,8);
    if (!plain(l,-1)||!get(l,Kx,f.side.x)||!get(l,Ky,f.side.y)||!get(l,Kz,f.side.z)) return 0;
    lua_pop(l,1);
    const auto& rig=specs->rig;
    const double ratio=(rig.side[0].a+rig.side[0].b+rig.side[1].a+rig.side[1].b)/f.femurs;
    const Vec socket=(specs->rest[0].socket+specs->rest[1].socket)*.5;
    const Vec mid=(f.points[0][0]+f.points[1][0])*.5;
    const Vec target=follow({f.source,f.heading},mid,ratio*f.frame.scale)-rotate(f.hip,socket)*f.frame.scale;
    Vec points[3]={target,{},{}};
    Pair out{};
    for (int i=0;i<2;++i) if (!solve_side(l,i,f,rig.side[i],specs->rest[i],target,out.leg[i],points[i+1])) return 0;
    if (!finite(out)||!store(l,16,out)) return 0;
    for (int i=0;i<3;++i) {
        lua_rawgeti(l,17,i+1);
        if (!plain(l,-1)||!finite(points[i])) return 0;
        put(l,Kx,points[i].x);put(l,Ky,points[i].y);put(l,Kz,points[i].z);lua_pop(l,1);
    }
    lua_pushboolean(l,1);
    return 1;
}
inline int create(lua_State* l) {
    if (lua_gettop(l)!=2||!plain(l,1)||!plain(l,2)||lua_rawlen(l,2)!=6) return 0;
    Specs specs{};
    Numbers nums{l,1};
    for (auto& s:specs.rig.side) if (!nums.leg(s)) return 0;
    for (auto& s:specs.rest) {
        s.socket=nums.vector();
        s.thigh=nums.rotation();s.knee=nums.rotation();s.instep=nums.rotation();s.toe=nums.rotation();
        for (int j:{0,1,2,3,5}) s.under[j]=nums.scalar()!=0;
    }
    if (nums.any_error||static_cast<size_t>(nums.next)!=lua_rawlen(l,1)) return 0;
    new (lua_newuserdatauv(l,sizeof(Specs),0)) Specs(specs);
    lua_pushliteral(l,"p");lua_pushliteral(l,"q");lua_pushliteral(l,"x");
    lua_pushliteral(l,"y");lua_pushliteral(l,"z");lua_pushliteral(l,"w");
    lua_pushvalue(l,2);
    lua_pushcclosure(l,compute,Kw+1);
    return 1;
}
}
extern "C" __declspec(dllexport) int wmp_linked_sit(lua_State* l) {
    return wmp::linked_sit::create(l);
}

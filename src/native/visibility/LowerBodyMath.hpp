#pragma once
// 与 NpcSmallLinkedPose.lua 相同的坐标系，纯数值函数不持有演员或调用 SDK。
// 不可达、退化及超出输入覆盖范围的姿态交还原求解器，返回前不发起任何写入。
#include <algorithm>
#include <cmath>
#include <limits>

namespace wmp::leg_math {
struct Vec { double x{},y{},z{}; };
struct Quat { double x{},y{},z{},w{1.0}; };
struct Transform { Vec p; Quat q; };
struct Leg {
    Vec socket, axis[3], lateral[3], lower, distal;
    Transform bind[5];
    Quat basis, foot;
    double height{}, a{},b{},c{};
};
struct Rig { Leg side[2]; bool ankle{}; };
struct Pair { Transform leg[2][6]; };
struct Frame {
    Transform hip;
    Pair drivers;
    double scale{},offset{};
    bool lift{};
};
constexpr Vec X{1.,0.,0.}, Y{0.,1.,0.}, Z{0.,0.,1.};
constexpr double inf=std::numeric_limits<double>::infinity();
inline Vec operator+(Vec a, Vec b) { return {a.x+b.x,a.y+b.y,a.z+b.z}; }
inline Vec operator-(Vec a, Vec b) { return {a.x-b.x,a.y-b.y,a.z-b.z}; }
inline Vec operator*(Vec a, double b) { return {a.x*b,a.y*b,a.z*b}; }
inline double dot(Vec a, Vec b) { return a.x*b.x+a.y*b.y+a.z*b.z; }
inline Vec cross(Vec a, Vec b) { return {a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x}; }
inline double length(Vec a) { return std::sqrt(dot(a,a)); }
inline bool unit(Vec a, Vec& out) {
    const double n=length(a);
    if (!(n>1e-6 && n<inf)) return false;
    out=a*(1./n);
    return true;
}
inline Vec reject(Vec v, Vec axis) { return v-axis*dot(v,axis); }
inline Vec shift(Vec v, double dy) { if (dy!=0) v.y+=dy; return v; }
inline Quat inv(Quat q) { return {-q.x,-q.y,-q.z,q.w}; }
inline Vec xyz(Quat q) { return {q.x,q.y,q.z}; }
inline Quat make(Vec v, double w) { return {v.x,v.y,v.z,w}; }
inline Quat product(Quat a, Quat b) {
    const Vec x=xyz(a),y=xyz(b);
    return make((x*b.w+y*a.w)+cross(x,y),a.w*b.w-dot(x,y));
}
inline Vec rotate(Quat q,Vec p) {
    const Vec u=xyz(q),r=cross(u,p)*2.;
    return p+(r*q.w+cross(u,r));
}
inline Vec follow(Transform h, Vec delta,double k) { return h.p+rotate(h.q,delta)*k; }
inline bool finite(Vec v) { return std::isfinite(v.x)&&std::isfinite(v.y)&&std::isfinite(v.z); }
inline bool finite(Quat q) { return finite(xyz(q))&&std::isfinite(q.w); }
inline bool finite(const Pair& out) {
    for (const auto& side:out.leg) for (const auto& bone:side)
        if (!finite(bone.p)||!finite(bone.q)) return false;
    return true;
}
inline Quat blend(Quat a,Quat b,double weight) {
    const double sign=a.w*b.w+dot(xyz(a),xyz(b))<0?-1.:1.;
    const Vec v=xyz(a)*(1.-weight)+xyz(b)*(sign*weight);
    const double w=a.w*(1.-weight)+b.w*sign*weight, n=std::sqrt(dot(v,v)+w*w);
    return make(v*(1./n),w/n);
}
inline bool swing(Quat q, Vec a,Vec b,Vec bend,Quat& out) {
    const Vec n=cross(a,b);
    const double size=length(n);
    if (size>1e-6 && size<inf) {
        out=product(make(n*(1./size)*(length(a-b)/2.),length(a+b)/2.),q);
    } else if (dot(a,b)>=0) out=q;
    else {
        Vec axis;
        if (!unit(reject(bend,a),axis)) return false;
        out=product(make(axis,0),q);
    }
    return true;
}
inline bool aim(Quat q,Vec bind,Vec to,Vec bend,Quat& out) {
    Vec a,b;
    return unit(rotate(q,bind),a)&&unit(to,b)&&swing(q,a,b,bend,out);
}
inline bool aligned(Vec axis,Vec bindSide,Vec target,Vec side,Quat& out) {
    Vec a,u,v;
    Quat turned;
    if (!unit(target,a)||!swing({},axis,a,bindSide,turned)
        ||!unit(reject(rotate(turned,bindSide),a),u)||!unit(reject(side,a),v)) return false;
    const double sign=dot(a,cross(u,v))<0?-1.:1.;
    out=product(make(a*(sign*length(u-v)*.5),length(u+v)*.5),turned);
    return true;
}
// 与原版使用同一个交圆。按大腿实长保持铰链前向，避免膝盖被引导到轴线的另一侧。
inline bool point(Vec from,Vec to,double first,double second,Vec guide,Vec fallback,Vec& out,const Vec* lateral=nullptr) {
    const Vec delta=to-from;
    const double span=length(delta);
    Vec direction;
    if (!(span>1e-6 && span<inf)) {
        if (std::abs(first-second)>1e-6 || (!unit(guide-from,direction)&&!unit(fallback,direction))) return false;
        out=from+direction*first;
        return true;
    }
    const double d=(first*first-second*second+span*span)/(2.*span);
    const double r=first*first-d*d;
    if (r< -2e-6*first*first) return false;
    const Vec axis=delta*(1./span),center=from+axis*d;
    if (r<=1e-10) {out=center;return true;}
    Vec v=reject(guide-center,axis),forward;
    if (lateral&&unit(cross(axis,*lateral),forward)) v=v+forward*(std::max)(0.,first-dot(v,forward));
    if (!unit(v,direction)&&!unit(reject(fallback,axis),direction)) return false;
    out=center+direction*std::sqrt(r);
    return true;
}
inline bool sole_angle(Quat q,Quat rest,Vec lateral,Quat& yaw) {
    const Quat t=product(q,inv(rest));
    const double n=std::sqrt(t.y*t.y+t.w*t.w);
    if (n>1e-6) {yaw={0,t.y/n,0,t.w/n};return true;}
    Vec side;
    if (!unit(reject(lateral,Y),side)) return false;
    const double half=.5*std::atan2(-side.z,side.x);
    yaw={0,std::sin(half),0,std::cos(half)};
    return true;
}
inline double seated_weight(Vec hip,Vec knee,Vec toe,Vec other) {
    const double rise=knee.y-hip.y,sep=other.y-toe.y;
    if (rise<=0||sep<=0) return 0;
    return (std::max)(0.,1.-(std::max)(0.,hip.y-toe.y)/length(knee-hip))*(std::min)(1.,sep/rise);
}
struct Contact { Vec hip,ankle,hoof; double seated{}; };
inline double shoe_lift(const Rig& rig,const Contact (&feet)[2],double scale) {
    double correction=0,support=0,limit=inf;
    for (int i=0;i<2;i++) {
        const auto& foot=feet[i]; const auto& s=rig.side[i];
        const double clearance=(std::max)(0.,foot.ankle.y-foot.hoof.y);
        correction+=(std::max)(0.,s.height*scale-clearance);
        const Vec delta=foot.hip-foot.hoof;
        const double flat=delta.x*delta.x+delta.z*delta.z,vertical=delta.y*delta.y;
        if (delta.y>0) support=(std::max)(support,(vertical-flat)/(vertical+flat));
        const double reach=(s.a+s.b)*scale;
        const double available=std::sqrt((std::max)(0.,reach*reach-flat));
        limit=(std::min)(limit,(std::max)(0.,available-(delta.y-s.height*scale)));
    }
    return (std::min)(correction/2.*support,limit);
}
inline bool fit(const Leg& s,const Transform (&d)[6],Vec hip,Vec kneeGuide,Vec ankle,Vec tip,Quat foot,
                Vec lateral,Vec bend,double scale,Transform (&out)[6],const Quat* sole) {
    Vec knee;
    if (!point({},ankle,s.a*scale,s.b*scale,kneeGuide-hip,bend,knee,&lateral)) return false;
    Quat q1,q2,q3;
    if (!aligned(s.axis[0],s.lateral[0],knee,lateral,q1)&&!aim(d[0].q,s.bind[0].p,knee,bend,q1)) return false;
    if (!aligned(s.axis[1],s.lateral[1],ankle-knee,lateral,q2)&&!aim(d[1].q,s.lower,ankle-knee,bend,q2)) return false;
    if (sole) q3=*sole;
    else if (!aligned(s.axis[2],s.lateral[2],(tip-hip)-ankle,lateral,q3)
        &&!aim(foot,s.distal,(tip-hip)-ankle,bend,q3)) return false;
    const Quat q4=product(q3,s.bind[3].q);
    out[0]={hip,q1};out[1]={hip+knee,q2};
    out[2]={hip+(knee+rotate(q2,s.bind[1].p)*scale),product(q2,s.bind[1].q)};
    out[3]={hip+ankle,q3};
    out[4]={hip+(ankle+rotate(q3,s.bind[3].p)*scale),q4};
    out[5]={tip,product(q4,s.bind[4].q)};
    return true;
}
inline bool walk_side(const Rig& rig,const Frame& frame,int i,const Contact& c,double lift,Vec lateral,Transform (&out)[6]) {
    const auto& s=rig.side[i];
    const auto& d=frame.drivers.leg[i];
    const double k=frame.scale,a=s.a*k,b=s.b*k,r=s.c*k;
    const Vec hip=shift(c.hip,lift),guide=shift(d[1].p,-frame.offset);
    const Quat foot=product(d[3].q,s.basis);
    const Vec toe=c.hoof-hip,bend=rotate(d[1].q,Z);
    Quat yaw;
    if (rig.ankle) {
        if (sole_angle(foot,s.foot,lateral,yaw)) {
            Quat sole=product(yaw,s.foot);
            if (c.seated>0) sole=c.seated>=1?foot:blend(sole,foot,c.seated);
            Vec ankle=shift(toe,s.height*k);
            const double span=length(ankle);
            if (span>1e-6*k) {
                const double reach=(std::max)(std::abs(a-b),(std::min)(a+b,span));
                if (lift>0&&std::abs(reach-span)>1e-6*k) return false;
                if (reach!=span) ankle=ankle*(reach/span);
                const Vec tip=(hip+ankle)+rotate(sole,s.distal)*k;
                if (fit(s,d,hip,guide,ankle,tip,foot,lateral,bend,k,out,&sole)) return true;
            }
        }
        if (lift>0) return false;
    }
    const double span=length(toe),low=(std::max)(std::abs(a-b),std::abs(span-r)),high=(std::min)(a+b,span+r);
    if (low>high+1e-6*k) return false;
    Vec v,ankle;
    const Vec target=unit((c.ankle-hip)-toe,v)?toe+v*r:toe-rotate(foot,s.distal)*k;
    const double n=length(target),reach=(std::min)(high,(std::max)(low,n));
    if (std::abs(n-reach)>1e-6*k) {
        if (!point({},toe,reach,r,target,bend,ankle)) return false;
    } else ankle=target;
    return fit(s,d,hip,guide,ankle,c.hoof,foot,lateral,bend,k,out,nullptr);
}
inline Transform local_pose(Transform goal,Transform parent,double correction,double invScale) {
    const Quat q=inv(parent.q);
    return {rotate(q,goal.p-shift(parent.p,correction))*invScale,product(q,goal.q)};
}
inline bool walk(const Rig& rig,const Frame& frame,Pair& result,double& lift) {
    const double k=frame.scale;
    Contact c[2];
    for (int i=0;i<2;i++) {
        const auto& d=frame.drivers.leg[i];
        c[i]={shift(follow(frame.hip,rig.side[i].socket,k),-frame.offset),shift(d[3].p,-frame.offset),
              shift(d[5].p,-frame.offset),rig.ankle?seated_weight(d[0].p,d[1].p,d[5].p,frame.drivers.leg[1-i][5].p):0.};
    }
    lift=frame.lift?shoe_lift(rig,c,k):0.;
    const Vec lateral=rotate(frame.hip.q,X);
    Pair world;
    const auto attempt=[&] {return walk_side(rig,frame,0,c[0],lift,lateral,world.leg[0])
                                &&walk_side(rig,frame,1,c[1],lift,lateral,world.leg[1]);};
    if (!attempt()) {
        if (!(lift>0)) return false;
        lift=0;
        if (!attempt()) return false;
    }
    for (int i=0;i<2;i++) for (int j=0;j<6;j++) {
        const Transform& p=j==4?world.leg[i][3]:frame.drivers.leg[i][j];
        result.leg[i][j]=local_pose(world.leg[i][j],p,j==4?0.:lift-frame.offset,1./k);
    }
    return std::isfinite(lift)&&finite(result);
}
}

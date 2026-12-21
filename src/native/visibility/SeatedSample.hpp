#pragma once
// 仅处理已有的姿势数值，不查询或写入游戏对象。输入布局在角色绑定时生成。
// 入座、起身、跨段混合、批读失败均走原求解。与 JointRotation 共享可写轨道数。
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
namespace wmp::sit_loop {
using Q = std::array<double,4>;
struct Row { std::uint32_t track; std::int32_t parent; Q base; };
static_assert(sizeof(Row)==40 && sizeof(double)==8);
constexpr auto capacity = wmp::body_rotation::limit;

inline Q compose(const Q& a, const Q& b) noexcept {
    const auto& [x,y,z,w]=a;
    const auto& [u,v,r,s]=b;
    return {(x*s+u*w)+(y*r-z*v), (y*s+v*w)+(z*u-x*r),
            (z*s+r*w)+(x*v-y*u), w*s-(x*u+y*v+z*r)};
}
inline Q local(const Q& p, const Q& q) noexcept {
    return compose({-p[0],-p[1],-p[2],p[3]},q);
}
inline bool finite(const Q& q) noexcept {
    return std::isfinite(q[0]) && std::isfinite(q[1]) && std::isfinite(q[2]) && std::isfinite(q[3]);
}
inline bool decode(const char* src, Q& result) noexcept {
    std::int16_t raw[4];
    std::memcpy(raw,src,sizeof(raw));
    const double x=raw[0],y=raw[1],z=raw[2],w=raw[3];
    const double len=std::sqrt(x*x+y*y+z*z+w*w);
    if (!(len>0)) return false;
    const double inv=1/len;
    result={x*inv,y*inv,z*inv,w*inv};
    return true;
}
// 与 NpcSmallGroundSit.rotation_components 中的运算顺序一致，含四元数符号与除法。
inline bool interpolate(const char* data, std::size_t stride, double t, Q& a) noexcept {
    if (!decode(data,a)) return false;
    if (t==0) return true;
    Q b;
    if (!decode(data+stride,b)) return false;
    const double sign=a[3]*b[3]+(a[0]*b[0]+a[1]*b[1]+a[2]*b[2])<0 ? -1.0 : 1.0;
    const double l=1-t, r=sign*t;
    const double x=a[0]*l+b[0]*r,y=a[1]*l+b[1]*r,z=a[2]*l+b[2]*r;
    const double w=a[3]*l+b[3]*sign*t;
    const double len=std::sqrt((x*x+y*y+z*z)+w*w);
    if (!(len>0)) return false;
    const double inv=1/len;
    a={x*inv,y*inv,z*inv,w/len};
    return true;
}

inline bool numbers(lua_State* l,int index,Q& q) {
    if (lua_type(l,index)!=LUA_TTABLE) return false;
    for (int k=0;k<4;++k) {
        lua_pushvalue(l,9+k);
        if (lua_rawget(l,index)!=LUA_TNUMBER) return false;
        q[k]=lua_tonumber(l,-1);
        lua_pop(l,1);
    }
    return finite(q);
}
inline bool parent_value(lua_State* l,int index,Q& q) {
    if (lua_rawgeti(l,6,index)!=LUA_TTABLE || !numbers(l,lua_gettop(l),q)) return false;
    lua_pop(l,1);
    return true;
}
inline bool output(lua_State* l,int dest,int index,const Q& q) {
    if (lua_rawgeti(l,dest,index)!=LUA_TTABLE) return false;
    for (int k=0;k<4;++k) {
        lua_pushvalue(l,9+k);
        lua_pushnumber(l,q[k]);
        lua_rawset(l,-3);
    }
    lua_pop(l,1);
    return true;
}
inline int sample(lua_State* l) {
    // 只有髋位和到手腕的祖先链需要把世界旋转交还给脚本。关节本地旋转仍逐项输出。
    static_assert(capacity<64);
    auto export_world=std::numeric_limits<std::uint64_t>::max();
    if (lua_gettop(l)==9) {
        if (!lua_isinteger(l,9) || lua_tointeger(l,9)<=0) return 0;
        export_world=static_cast<std::uint64_t>(lua_tointeger(l,9));
        lua_pop(l,1);
    }
    if (lua_gettop(l)!=8 || lua_type(l,1)!=LUA_TSTRING || lua_type(l,2)!=LUA_TSTRING ||
        !lua_isinteger(l,3) || !lua_isinteger(l,4) || lua_type(l,5)!=LUA_TNUMBER ||
        lua_type(l,6)!=LUA_TTABLE || lua_type(l,7)!=LUA_TTABLE || lua_type(l,8)!=LUA_TTABLE) return 0;
    std::size_t layout_len{}, data_len{};
    const auto layout=lua_tolstring(l,1,&layout_len);
    const auto data=lua_tolstring(l,2,&data_len);
    const auto tracks=lua_tointeger(l,3), frame=lua_tointeger(l,4);
    const auto t=lua_tonumber(l,5);
    if (!layout_len || layout_len%sizeof(Row)!=0 || layout_len/sizeof(Row)>capacity ||
        tracks<=0 || static_cast<std::uint64_t>(tracks)>data_len/8 || frame<0 || !(t>=0 && t<1)) return 0;
    const auto stride=static_cast<std::size_t>(tracks)*8;
    const auto frames=data_len/stride;
    const auto first=static_cast<std::size_t>(frame);
    if (data_len%stride!=0 || first>=frames || (t>0 && first+1>=frames)) return 0;
    const auto count=static_cast<unsigned>(layout_len/sizeof(Row));
    if (lua_rawlen(l,7)!=count || lua_rawlen(l,8)!=count) return 0;
    lua_pushliteral(l,"x"); lua_pushliteral(l,"y"); lua_pushliteral(l,"z"); lua_pushliteral(l,"w");
    Q heading;
    if (!parent_value(l,0,heading)) return 0;
    std::array<Q,capacity> world, rotations;
    for (unsigned i=0;i<count;++i) {
        Row row;
        std::memcpy(&row,layout+sizeof(row)*i,sizeof(row));
        const int index=static_cast<int>(i);
        if (!row.track || row.track>tracks || row.parent>index || row.parent < -index || !finite(row.base)) return 0;
        Q animated, parent;
        if (!interpolate(data+stride*first+8ull*(row.track-1),stride,t,animated)) return 0;
        world[i]=compose(heading,compose(animated,row.base));
        if (row.parent>0) parent=world[row.parent-1];
        else {
            if (!parent_value(l,2*index+1,parent)) return 0;
            if (row.parent<0) {
                Q before;
                if (!parent_value(l,2*index+2,before)) return 0;
                parent=compose(world[-row.parent-1],local(before,parent));
            }
        }
        rotations[i]=local(parent,world[i]);
        if (!finite(rotations[i]) || !finite(world[i])) return 0;
    }
    // 输入或输出不全时，Lua 只丢弃私有暂存，原路径完全不依赖这些数组。
    for (unsigned i=0;i<count;++i)
        if ((((export_world>>i)&1u) && !output(l,7,static_cast<int>(i)+1,world[i])) ||
            !output(l,8,static_cast<int>(i)+1,rotations[i])) return 0;
    lua_pushboolean(l,1);
    return 1;
}
}
extern "C" __declspec(dllexport) int wmp_seated_sample(lua_State* l) {
    return wmp::sit_loop::sample(l);
}

#pragma once
// 核对当前无表情部件的角色。仅使用 REF 公开接口，不保存角色指针、名字或地址。
// 如果直接子物件的名字或通道发生变化，立即交给 SKS 原有签名逻辑处理。
#include "SksChildSignature.hpp"
#include <array>
#include <string_view>

namespace sks::empty_check {
using namespace child_signature;
using Field = REFrameworkFieldHandle;
using Text = std::string_view;
using portable_void_setter::exact_type;

struct Shape {
    Links links{};
    Type component{}, game_object{}, mesh{}, text{}, param{};
    Method game{}, name{}, get{}, channels{};
    Field size{}, first{};
    uint32_t length_offset{}, chars_offset{};

    bool open(const Api* a) {
        if (!portable_void_setter::available(a) || !links.resolve(a)) return false;
        auto td=a->type_definition;
        auto field=a->field;
        if (!field || !field->get_data_raw || !field->get_name || !field->get_declaring_type ||
            !field->get_type || !field->is_static || !field->is_literal || !field->get_offset_from_base ||
            !td->find_field || !td->get_runtime_type || !td->is_derived_from ||
            !a->managed_object->get_size || !td->get_valuetype_size || !a->method->get_params) return false;
        auto type=[&](const char* key) -> Type {
            const auto t=a->tdb->find_type(links.db,key);
            return exact_type(a,t,key) ? t : nullptr;
        };
        component=type("via.Component");
        game_object=type("via.GameObject");
        mesh=type("via.render.Mesh");
        text=type("System.String");
        param=type("System.Type");
        const auto i32=type("System.Int32"), chr=type("System.Char");
        if (!component || !game_object || !mesh || !text || !param || !i32 || !chr ||
            td->is_valuetype(text) || !td->is_valuetype(i32) || td->get_valuetype_size(i32)!=4 ||
            !td->is_valuetype(chr) || td->get_valuetype_size(chr)!=2) return false;
        auto prop=[&](const char* key,Type v) -> Field {
            const auto f=td->find_field(text,key);
            if (!f || !field->get_name(f) || Text(field->get_name(f))!=key ||
                field->get_declaring_type(f)!=text || field->get_type(f)!=v ||
                field->is_static(f) || field->is_literal(f)) return nullptr;
            return f;
        };
        size=prop("_stringLength",i32);
        first=prop("_firstChar",chr);
        if (!size || !first) return false;
        length_offset=field->get_offset_from_base(size);
        chars_offset=field->get_offset_from_base(first);
        if (!length_offset || length_offset>4096 || length_offset%4 || chars_offset!=length_offset+4) return false;
        const auto m=a->method;
        auto method=[&](Type owner,const char* key,Type value,const char* sig=nullptr)->Method {
            const auto f=td->find_method(owner,sig ? sig : key);
            if (!f || m->is_static(f) || m->get_declaring_type(f)!=owner || !m->get_name(f) ||
                Text(m->get_name(f))!=key || m->get_num_params(f)!=unsigned(sig!=nullptr)) return nullptr;
            const auto ret=m->get_return_type(f);
            if (!ret) return nullptr;
            if (value ? ret!=value :
                (!(ret==i32 || exact_type(a,ret,"System.UInt32")) ||
                    !td->is_valuetype(ret) || td->get_valuetype_size(ret)!=4)) return nullptr;
            if (sig) {
                REFrameworkMethodParameter p{};
                unsigned n=0;
                if (m->get_params(f,&p,sizeof(p),&n)!=REFRAMEWORK_ERROR_NONE || n!=1 || p.t!=param) return nullptr;
            }
            return f;
        };
        game=method(component,"get_GameObject",game_object);
        name=method(game_object,"get_Name",text);
        get=method(game_object,"getComponent",component,"getComponent(System.Type)");
        channels=method(mesh,"get_BlendShapeChannelNum",nullptr);
        return game && name && get && channels && links.db==a->functions->get_tdb();
    }
    // TDB 元数据相同的所有扫描共享方法，不持有任何游戏对象。
    bool live(const Api* a) const {
        return a && links.api==a && links.db && links.db==a->functions->get_tdb();
    }
    bool instance(Object o,Type t) const {
        auto a=links.api;
        if (!o || !a->managed_object->is_managed_object(o)) return false;
        auto cls=a->managed_object->get_type_definition(o);
        return cls && (cls==t || a->type_definition->is_derived_from(cls,t));
    }
    bool read_name(Object s, char* buf,size_t cap,Text& result) const {
        const auto a=links.api;
        if (!instance(s,text)) return false;
        const auto bytes=a->managed_object->get_size(s);
        const auto base=reinterpret_cast<uintptr_t>(s);
        if (bytes<chars_offset+sizeof(char16_t) || base>UINTPTR_MAX-bytes) return false;
        auto lenptr=a->field->get_data_raw(size,s,false);
        if (reinterpret_cast<uintptr_t>(lenptr)!=base+length_offset) return false;
        int32_t n=0;
        std::memcpy(&n,lenptr,sizeof(n));
        if (n<0 || size_t(n)>cap || (size_t(n)+1)*2>bytes-chars_offset) return false;
        auto data=a->field->get_data_raw(first,s,false);
        if (reinterpret_cast<uintptr_t>(data)!=base+chars_offset) return false;
        const auto p=static_cast<const char16_t*>(data);
        for (int32_t i=0;i<n;++i) {
            // 非 ASCII 不影响兼容性，原脚本会按 REF 的 UTF-8 编码处理。
            if (p[i]==0 || p[i]>127 || p[i]=='|') return false;
            buf[i]=char(p[i]);
        }
        if (p[n]!=0) return false;
        result=Text(buf,size_t(n));
        return true;
    }
};
struct Hold {
    const Shape& shape;
    Object credit{};
    explicit Hold(const Shape& s):shape(s){}
    Hold(const Hold&)=delete;
    bool keep(Object value,Type type) {
        if (credit || !shape.instance(value,type)) return false;
        auto o=shape.links.api->managed_object;
        const auto refs=o->get_ref_count(value);
        if (!refs || refs>=0x7fffffffU) return false;
        o->add_ref(value);
        credit=value;
        return true;
    }
    ~Hold(){if(credit)shape.links.api->managed_object->release(credit);}
};

// 直接核对 Lua 已保留的短字符串，拒绝变更或不明确的匹配。
struct Verify {
    Text rest;
    bool first=true;
    bool take(Text s) {
        if (!rest.starts_with(s)) return false;
        rest.remove_prefix(s.size());
        return true;
    }
    template<class Check,class Recognized>
    bool test(Text name,Check&& blank,Recognized&& recognized) {
        // 标准脸部保留 SKS 的地址核对。普通 ch00_ 部件仍可按原条件跳过。
        if (name.starts_with("ch00_")) {
            if (name.size()!=13 || name[8]!='_') return false;
            for (std::size_t i=5;i!=13;++i) {
                if (i!=8 && (name[i]<'0'||name[i]>'9')) return false;
            }
            if (recognized(name.substr(5,3))) return false;
        }
        const bool face=name.starts_with("Player_Face");
        if (!face && name.find("ch02")==Text::npos && name.find("ch03")==Text::npos) return true;
        if ((!first && !take("|")) || !take(name)) return false;
        first=false;
        return face || (take("#0") && blank());
    }
};
inline bool no_channels(const Shape& s,Object obj) {
    const auto a=s.links.api;
    const auto kind=a->type_definition->get_runtime_type(s.mesh);
    if (!s.instance(kind,s.param)) return false;
    void* arg=kind;
    alignas(16) reframework::InvokeRet result{};
    if (a->method->invoke(s.get,obj,&arg,sizeof(arg),&result,sizeof(result))!=REFRAMEWORK_ERROR_NONE ||
        result.exception_thrown) return false;
    Object mesh{};
    std::memcpy(&mesh,result.bytes.data(),sizeof(mesh));
    Hold hold(s);
    if (!hold.keep(mesh,s.mesh)) return false;
    alignas(16) reframework::InvokeRet count{};
    if (a->method->invoke(s.channels,mesh,nullptr,0,&count,sizeof(count))!=REFRAMEWORK_ERROR_NONE ||
        count.exception_thrown) return false;
    uint32_t n=0;
    std::memcpy(&n,count.bytes.data(),sizeof(n));
    return n==0;
}
// 保留原模块自己的分类，不保存一份副本。读取失败则留给完整签名路径。
// 受保护调用隔开 Lua 分配失败和托管对象的临时持有范围。
inline int certainly_not_face(lua_State* l) {
    if (!lua_istable(l,1) || lua_getmetatable(l,1)) return 0;
    const auto key=static_cast<const char*>(lua_touserdata(l,2));
    if (!key) return 0;
    lua_pushlstring(l,key,3);
    const int ty=lua_rawget(l,1);
    lua_pushboolean(l,ty==LUA_TNIL || (ty==LUA_TBOOLEAN && !lua_toboolean(l,-1)));
    return 1;
}
inline bool is_face_or_unknown(lua_State* l, Text key) {
    if (lua_gettop(l)!=4 || !lua_istable(l,4) || key.size()!=3) return true;
    lua_pushcfunction(l,certainly_not_face);
    lua_pushvalue(l,4);
    lua_pushlightuserdata(l,const_cast<char*>(key.data()));
    auto ok=lua_pcall(l,2,1,0);
    const bool known=ok==LUA_OK && lua_isboolean(l,-1) && lua_toboolean(l,-1);
    lua_pop(l,1);
    return !known;
}
inline bool same(const Shape& s,Object root,Text old,lua_State* l) {
    const auto& links=s.links;
    Pins pins(links);
    Object at{};
    if (!pins.keep(root) || !links.read(root,links.child,at)) return false;
    Verify expect{old};
    while (at) {
        Object obj{},name{};
        Hold host(s);
        if (!pins.keep(at) || !links.read(at, s.game, obj) || !host.keep(obj,s.game_object) ||
            !links.read(obj,s.name,name)) return false;
        // 返回的临时字符串在父物件持有期间立即读取，不跨到下一个 SDK 调用。
        char bytes[256];
        Text word;
        if (!s.read_name(name,bytes,sizeof(bytes),word) ||
            !expect.test(word,[&]{return no_channels(s,obj);},[&](Text key){return is_face_or_unknown(l,key);}) || !links.read(at,links.next,at)) return false;
    }
    return expect.rest.empty() && s.live(links.api);
}
inline int read(lua_State* l) {
    if ((lua_gettop(l)!=3 && lua_gettop(l)!=4) || lua_type(l,1)!=LUA_TUSERDATA || !lua_isinteger(l,2) ||
        lua_type(l,3)!=LUA_TSTRING || !lua_checkstack(l,5)) return 0;
    lua_pushvalue(l,lua_upvalueindex(2));
    lua_pushvalue(l,1);
    if (lua_pcall(l,1,1,0)!=LUA_OK || !lua_islightuserdata(l,-1)) return 0;
    const auto root=static_cast<Object>(lua_touserdata(l,-1));
    lua_pop(l,1);
    if (!root || address(root)!=lua_tointeger(l,2)) return 0;
    size_t size=0;
    auto prior=lua_tolstring(l,3,&size);
    auto s=static_cast<const Shape*>(lua_touserdata(l,lua_upvalueindex(1)));
    if (!s || !prior) return 0;
    try {
        if (!s->live(s->links.api) || !same(*s,root,Text(prior,size),l)) return 0;
    } catch (...) {return 0;}
    lua_pushboolean(l,1);
    return 1;
}
inline int bind(lua_State* l) {
    if (lua_gettop(l)!=0 || !lua_checkstack(l,5)) return 0;
    lua_getglobal(l,"sdk");
    if (lua_isnil(l,-1)) return 0;
    lua_getfield(l,-1,"to_ptr");
    if (!lua_iscfunction(l,-1)) return 0;
    auto a=static_cast<const Api*>(lua_touserdata(l,lua_upvalueindex(1)));
    auto state=new(lua_newuserdatauv(l,sizeof(Shape),0)) Shape{};
    try {if(!state->open(a))return 0;} catch (...) {return 0;}
    lua_pushvalue(l,-2);
    lua_pushcclosure(l,read,2);
    return 1;
}
inline void add(lua_State* l,const Api* a) {
    lua_getglobal(l,"sks_void_setter");
    if(lua_istable(l,-1)){
        lua_pushlightuserdata(l,const_cast<Api*>(a));lua_pushcclosure(l,bind,1);
        lua_setfield(l,-2,"bind_no_targets");
    }
    lua_pop(l,1);
}
}

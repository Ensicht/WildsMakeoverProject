// 离线验证实际交付的 WMPVisibility.dll。模拟 SDK 对象，只读写本进程的输入和记录。
// 运行目录和 DLL 均由测试的调用方选择。命令行使用绝对 DLL 路径和 Lua 夹具路径。
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <Windows.h>
#include <reframework/API.h>
#include <lua.hpp>
#include <algorithm>
#include <array>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>

namespace {
using Type=REFrameworkTypeDefinitionHandle;
using Method=REFrameworkMethodHandle;
using Object=REFrameworkManagedObjectHandle;
using Db=REFrameworkTDBHandle;
using Data=std::array<float,4>;
struct Row { int type{}; unsigned refs=2; Data world{}, rotation{0,0,0,1}, local{}, local_rot{0,0,0,1}; };
constexpr const char* classes[]{"via.Joint","via.vec3","via.Quaternion","System.Void","via.Transform",
    "via.GameObject","via.motion.Motion","System.Boolean","System.UInt32"};
constexpr const char* names[]{"get_Owner","get_Position","get_Rotation","get_LocalPosition","get_LocalRotation",
    "set_LocalPosition","set_LocalRotation","get_Valid","get_Transform","get_JointsConstructed","get_SkeletonConstructCount","get_Scale"};
constexpr int owners[]{0,0,0,0,0,0,0,5,5,6,6,4}, results[]{4,1,2,1,2,3,3,7,4,7,8,1};
REFrameworkTypeDefinitionHandle__ types[9]{};
REFrameworkMethodHandle__ methods[12]{};
REFrameworkTDBHandle__ dbs[2]{};
REFrameworkSDKFunctions functions{};
REFrameworkTDBTypeDefinition td{};
REFrameworkTDB database{};
REFrameworkTDBMethod fn{};
REFrameworkManagedObject mo{};
REFrameworkSDKData sdk{};
REFrameworkPluginFunctions api{};
std::array<Row,32> items{};
unsigned db{},epoch=3;
int reject=-1,writes{},nReads{};
bool constructed=true,valid=true,rotate_owner=false,heels=false;
Row* row(void* p) {
    for (auto& x:items) if (p==&x) return &x;
    return nullptr;
}
int invoke(Method m,void* receiver,void** args,unsigned bytes,void* ret,unsigned len) {
    auto r=row(receiver);
    if (!r || !ret || len!=129 || r->type!=owners[m->unused]) std::abort();
    const auto k=m->unused;
    if (k==5||k==6) {
        if (!args || bytes!=sizeof(void*) || reinterpret_cast<std::uintptr_t>(args[0])%16) std::abort();
        if (heels) {
            if (r!=&items[15+writes] || k!=6) std::abort();
        } else if (r!=&items[15+writes/2] || k!=5+writes%2) std::abort();
        ++writes;
        if (writes==reject) return REFRAMEWORK_ERROR_EXCEPTION;
        std::memcpy((k==5?r->local:r->local_rot).data(),args[0],k==5?12:16);
        return 0;
    }
    if (args||bytes) std::abort();
    if (k>=1 && k<=4 && ++nReads== -reject && reject< -1) return REFRAMEWORK_ERROR_EXCEPTION;
    const auto copy=[=](const auto& data){std::memcpy(ret,&data,sizeof(data));};
    switch(k) {
        case 0:copy(&items[0]);break;
        case 1:copy(r->world);break;
        case 2:copy(r->rotation);break;
        case 3:copy(r->local);break;
        case 4:copy(r->local_rot);break;
        case 7:copy(valid);break;
        case 8:copy(&items[rotate_owner?3:0]);break;
        case 9:copy(constructed);break;
        case 10:copy(epoch);break;
        case 11:copy(Data{.75f,.75f,.75f,0});break;
        default:std::abort();
    }
    return 0;
}
void prepare() {
    for (int i=0;i<9;++i) types[i].unused=i;
    for (int i=0;i<12;++i) methods[i].unused=i;
    items[0].type=4; items[1].type=5; items[2].type=6; items[3].type=4;
    functions.get_tdb=[]()->Db{return dbs+db;};
    functions.typeof_=[](const char*)->Object{return nullptr;};
    database.find_type=[](Db,const char* n)->Type{
        for (int i=0;i<9;++i) if (!std::strcmp(n,classes[i])) return types+i;
        return nullptr;
    };
    database.get_type=[](Db,unsigned i)->Type{return i<9?types+i:nullptr;};
    database.find_type_by_fqn=database.get_type;
    td.get_index=[](Type t)->unsigned{return static_cast<unsigned>(t->unused);};
    td.get_fqn=td.get_index;
    td.is_derived_from=[](Type t,Type u){return t==u;};
    td.get_full_name=[](Type t,char* dest,unsigned cap,unsigned* out) {
        const auto n=classes[t->unused];
        *out=static_cast<unsigned>(std::strlen(n));
        if (cap<=*out) return 1;
        std::memcpy(dest,n,*out+1);
        return 0;
    };
    td.is_valuetype=[](Type t){return t==types+1||t==types+2||t==types+7||t==types+8;};
    td.get_valuetype_size=[](Type t)->unsigned{return t==types+1?12u:16u;};
    td.find_method=[](Type t,const char* name)->Method{
        for (int i=0;i<12;++i) {
            if (t!=types+owners[i]) continue;
            const char* full=i==5?"set_LocalPosition(via.vec3)":i==6?"set_LocalRotation(via.Quaternion)":names[i];
            if (!std::strcmp(full,name)) return methods+i;
        }
        return nullptr;
    };
    fn.get_name=[](Method m){return names[m->unused];};
    fn.is_static=[](Method){return false;};
    fn.get_declaring_type=[](Method m)->Type{return types+owners[m->unused];};
    fn.get_return_type=[](Method m)->Type{return types+results[m->unused];};
    fn.get_num_params=[](Method m)->unsigned{return m==methods+5||m==methods+6?1u:0u;};
    fn.get_params=[](Method m,REFrameworkMethodParameter* param,unsigned len,unsigned* n) {
        if (!fn.get_num_params(m) || len<sizeof(*param)) return 1;
        param->t=types+(m==methods+5?1:2);
        *n=1;return 0;
    };
    fn.invoke=invoke;
    mo.is_managed_object=[](void* p){return row(p)!=nullptr;};
    mo.get_ref_count=[](Object p)->unsigned{return row(p)->refs;};
    mo.get_type_definition=[](Object p)->Type{return types+row(p)->type;};
    sdk.functions=&functions; sdk.tdb=&database; sdk.type_definition=&td; sdk.managed_object=&mo; sdk.method=&fn;
    api.lock_lua=[]{};api.unlock_lua=[]{};
    api.on_lua_state_created=[](REFLuaStateCreatedCb c){return c!=nullptr;};
}
int sample(lua_State* l) {
    const int k=static_cast<int>(luaL_checkinteger(l,1));
    if (k<0 || k>=static_cast<int>(items.size())) return luaL_error(l,"invalid actor index");
    auto& r=items[k];
    if (lua_gettop(l)>1) {
        const auto num=[&](int i){return static_cast<float>(luaL_checknumber(l,i));};
        r.world={num(2),num(3),num(4),0};r.rotation={num(5),num(6),num(7),num(8)};
        r.local={num(9),num(10),num(11),0};
    }
    lua_pushlightuserdata(l,&r);
    for (int i=0;i<3;++i) lua_pushnumber(l,r.local[i]);
    for (const auto x:r.local_rot) lua_pushnumber(l,x);
    return 8;
}
int status(lua_State* l) {
    if (lua_gettop(l)) {
        reject=static_cast<int>(luaL_checkinteger(l,1));
        db=lua_toboolean(l,2)?1u:0u;
        valid=!lua_toboolean(l,3);constructed=!lua_toboolean(l,4);rotate_owner=lua_toboolean(l,5)!=0;
        items[15].refs=lua_toboolean(l,6)?0u:2u;
        heels=lua_toboolean(l,7)!=0;
        writes=nReads=0;
    }
    lua_pushinteger(l,writes);lua_pushinteger(l,nReads);
    return 2;
}
template<class T>T symbol(HMODULE lib,const char* name) {
    auto proc=GetProcAddress(lib,name);
    if (!proc) std::abort();
    T f{};
    static_assert(sizeof(f)==sizeof(proc));
    std::memcpy(&f,&proc,sizeof(f));return f;
}
}
int main(int argc,char** args) {
    if (argc!=3) return 2;
    auto lib=LoadLibraryExA(args[1],nullptr,LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR|LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!lib) return 3;
    prepare();
    REFrameworkPluginVersion version{};
    symbol<REFPluginRequiredVersionFn>(lib,"reframework_plugin_required_version")(&version);
    REFrameworkPluginInitializeParam start{nullptr,&version,&api,nullptr,&sdk};
    if (!symbol<REFPluginInitializeFn>(lib,"reframework_plugin_initialize")(&start)) return 4;
    lua_State* l=luaL_newstate();
    luaL_openlibs(l);
    lua_register(l,"joint",sample);lua_register(l,"status",status);
    for (auto k:{"wmp_pose_owner","wmp_linked_drive","wmp_linked_walk","wmp_heel_drive"}) {
        lua_pushcfunction(l,symbol<lua_CFunction>(lib,k));lua_setglobal(l,k);
    }
    const int rc=luaL_dofile(l,args[2]);
    if (rc) std::fprintf(stderr,"%s\n",lua_tostring(l,-1));
    lua_close(l);
    return rc;
}

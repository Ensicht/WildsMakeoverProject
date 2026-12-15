#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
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
    "via.GameObject","via.motion.Motion","System.Boolean","System.UInt32",
    "app.CharacterEditRegionRoot","via.Component","System.Type","via.motion.ChildSecondary","via.render.Mesh",
    "via.motion.CustomSkeleton","via.motion.IkLeg2","via.motion.RetargetRig","app.NpcCharacter","via.motion.TreeLayer","System.Single",
    "via.motion.JointConstraintsLayer","via.motion.IkLeg2.EffectorCtrl"};
constexpr const char* names[]{"get_Owner","get_Position","get_Rotation","get_LocalPosition","get_LocalRotation",
    "set_LocalPosition","set_LocalRotation","get_Valid","get_Transform","get_JointsConstructed","get_SkeletonConstructCount","get_Scale",
    "getComponent","getPartsObject","get_Position","get_Valid","get_GameObject",
    "getLayer","get_MotionBankID","get_MotionID","get_Frame","get_Rotation",
    "get_EnabledOverrideUpdateTiming","get_Pause","get_BlendRate","get_FootPositionCtrl","get_LeftFootPos","get_RightFootPos"};
constexpr int owners[]{0,0,0,0,0,0,0,5,5,6,6,4,5,9,4,10,10,6,18,18,18,4,20,20,20,15,15,15}, results[]{4,1,2,1,2,3,3,7,4,7,8,1,10,5,1,7,5,18,8,8,19,2,7,7,19,21,1,1};
REFrameworkTypeDefinitionHandle__ types[22]{};
REFrameworkMethodHandle__ methods[28]{};
REFrameworkTDBHandle__ dbs[2]{};
REFrameworkSDKFunctions functions{};
REFrameworkTDBTypeDefinition td{};
REFrameworkTDB database{};
REFrameworkTDBMethod fn{};
REFrameworkManagedObject mo{};
REFrameworkSDKData sdk{};
REFrameworkPluginFunctions api{};
std::array<Row,80> items{};
unsigned db{},epoch=3;
int reject=-1,writes{},nReads{};
bool constructed=true,valid=true,rotate_owner=false,heels=false,lifting=false;
// Dedicated receiver graph, disjoint from the joint fixtures.
Row faceGraph[6]{},rigGraph[6]{},actor{};
int actorState{};
int rigChanged{},rigMissing{};
int drop{}, attempt{}, failAt{}, leases{};
Row motion_layers[2]{};
int layer_index{},layer_invocations{};
unsigned bank_id{},motion_id{};
// REF 调用包装器会把返回的 System.Single 提升为 double。
double motion_time{};
Row groundLayer{},groundIk{};
unsigned groundCount{};
std::uint8_t overrideLayer{},paused{},currentMode{};
double blend{};
int ground_data(lua_State* l) {
    if (leases!=0) return luaL_error(l,"unreleased object");
    const auto mask=static_cast<unsigned>(luaL_checkinteger(l,1));
    overrideLayer=mask&1;
    paused=(mask>>1)&1;
    blend=luaL_checknumber(l,2);
    currentMode=static_cast<std::uint8_t>(luaL_checkinteger(l,3));
    groundLayer.type=(mask&4)?4:20;
    groundIk.type=(mask&8)?4:15;
    groundLayer.refs=(mask&16)?0:2;
    groundIk.refs=(mask&32)?0:2;
    for (int j=0;j<3;++j) {
        groundIk.local[j]=static_cast<float>(luaL_checknumber(l,4+j));
        groundIk.world[j]=static_cast<float>(luaL_checknumber(l,7+j));
    }
    attempt=0;
    failAt=static_cast<int>(luaL_optinteger(l,10,0));
    db=(mask>>6)&1u;
    lua_pushlightuserdata(l,&groundLayer);lua_pushlightuserdata(l,&groundIk);
    lua_pushinteger(l,groundCount);
    groundCount=0;
    return 3;
}
Row* row(void* p) {
    if (p==&groundLayer) return &groundLayer;
    if (p==&groundIk) return &groundIk;
    for (auto& item:motion_layers) if (p==&item) return &item;
    if (p==&actor) return &actor;
    for (auto& x:rigGraph) if (p==&x) return &x;
    for (auto& x:faceGraph) if (p==&x) return &x;
    for (auto& x:items) if (p==&x) return &x;
    return nullptr;
}
int invoke(Method m,void* receiver,void** args,unsigned bytes,void* ret,unsigned len) {
    auto r=row(receiver);
    if (!r || !ret || len!=129 || (r->type!=owners[m->unused] && !(r==&actor && owners[m->unused]==10))) std::abort();
    const auto k=m->unused;
    if (failAt && ++attempt==failAt) return REFRAMEWORK_ERROR_EXCEPTION;
    if (k>=17 && k<=20) {
        ++layer_invocations;
        if (k==17) {
            if (!args || bytes!=sizeof(void*) || args[0]) std::abort();
            auto layer=layer_index==2 ? nullptr : motion_layers+(layer_index==0 ? 0:1);
            std::memcpy(ret,&layer,sizeof(layer));
        } else {
            if (args || bytes || leases!=1) std::abort();
            if (k==18) std::memcpy(ret,&bank_id,sizeof(bank_id));
            if (k==19) std::memcpy(ret,&motion_id,sizeof(motion_id));
            if (k==20) std::memcpy(ret,&motion_time,sizeof(motion_time));
        }
        return REFRAMEWORK_ERROR_NONE;
    }
    if (k==12 || k==13) {
        if (!args || bytes!=sizeof(void*)) std::abort();
        auto value=args[0];
        Row* result{};
        if (k==12 && r==&items[1] && value==types+9 && drop!=1) result=faceGraph;
        if (k==12 && r==&items[1]) {
            if (value==types+6 && rigMissing!=1) result=rigChanged==1 ? faceGraph+3 : &items[2];
            for (int i=0;i<3;++i)
                if (value==types+14+i && rigMissing!=i+2) result=rigChanged==i+2 ? rigGraph+i+3 : rigGraph+i;
        }
        if (k==12 && r==faceGraph+2) {
            if (value==types+6 && drop!=4 && drop!=5) result=faceGraph+3;
            if (value==types+12 && drop==5) result=faceGraph+4;
            if (value==types+13 && drop!=6) result=faceGraph+5;
        }
        if (k==13) {
            auto hash=reinterpret_cast<std::uintptr_t>(value);
            if (hash==935285574 && drop!=2) result=faceGraph+1;
            if (hash==3471977595 && drop!=3) result=faceGraph+(drop==7?1:2);
        }
        std::memcpy(ret,&result,sizeof(result));
        return 0;
    }
    if (k==5||k==6) {
        if (!args || bytes!=sizeof(void*) || reinterpret_cast<std::uintptr_t>(args[0])%16) std::abort();
        if (lifting) {
            if (writes || r!=&items[4] || k!=5) std::abort();
        } else if (heels) {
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
    if (k>=22) ++groundCount;
    switch(k) {
        case 22:copy(overrideLayer);break;
        case 23:copy(paused);break;
        case 24:copy(blend);break;
        case 25:copy(currentMode);break;
        case 26:copy(groundIk.local);break;
        case 27:copy(groundIk.world);break;
        case 0:copy(&items[0]);break;
        case 14:case 1:copy(r->world);break;
        case 21:case 2:copy(r->rotation);break;
        case 3:copy(r->local);break;
        case 4:copy(r->local_rot);break;
        case 7:case 15:copy(valid);break;
        case 16:copy(actorState==1 ? faceGraph+1 : actorState==2 ? nullptr : &items[1]);break;
        case 8:copy(&items[rotate_owner?3:0]);break;
        case 9:copy(constructed);break;
        case 10:copy(epoch);break;
        case 11:copy(Data{.75f,.75f,.75f,0});break;
        default:std::abort();
    }
    return 0;
}
using Ctx=REFrameworkVMContextHandle;
REFrameworkVMContext vm{};
REFrameworkVMContextHandle__ context{};
size_t used{};
int test_mode{};
template<int key>
Data* joint_get(Data* dest,Ctx supplied,Object obj){
    if(supplied!=&context || reinterpret_cast<uintptr_t>(dest)%16)std::abort();
    alignas(16) unsigned char reply[129]{};
    ++used;
    if(invoke(&methods[key],obj,nullptr,0,reply,129)!=0)return nullptr;
    std::memcpy(dest,reply,16);return dest;
}
unsigned pose_calls[2]{};
bool pending{};
template<int key>
void* pose_set(Ctx supplied,Object obj,void* value) {
    if (supplied!=&context || !value || (reinterpret_cast<uintptr_t>(value)&15)!=0) std::abort();
    void* arg[]{value};
    alignas(16) unsigned char reply[129]{};
    ++pose_calls[key-5];
    pending=invoke(&methods[key],obj,arg,sizeof(arg),reply,129)!=0;
    return nullptr;
}
unsigned stat_calls[3]{};
template<unsigned id,typename T>
T owner_state(Ctx supplied,Object obj) {
    if (supplied!=&context) std::abort();
    alignas(16) unsigned char answer[129]{};
    ++stat_calls[id==7 ? 0 : id-8];
    pending=invoke(&methods[id],obj,nullptr,0,answer,129)!=0;
    T result{};
    std::memcpy(&result,answer,sizeof(T));
    return result;
}
static unsigned actor_checks[17]{};
template<int N,class R,class... Args>
R current_status(Ctx ctx,Object actor_input,Args... param){
    if(ctx!=&context)std::abort();
    std::array<void*,sizeof...(Args)> argv{reinterpret_cast<void*>(static_cast<std::uintptr_t>(param))...};
    alignas(16) unsigned char answer[129]{};
    ++actor_checks[N];
    pending=invoke(methods+N,actor_input,sizeof...(Args)?argv.data():nullptr,static_cast<unsigned>(sizeof...(Args)*sizeof(void*)),answer,129)!=0;
    R result{};std::memcpy(&result,answer,sizeof(R));return result;
}
static Object runtime_component(Ctx ctx,Object actor_input,void* type) {
    return current_status<12,Object>(ctx,actor_input,reinterpret_cast<std::uintptr_t>(type));
}
template<class T> void* easy_pointer(T entry) {
    static_assert(sizeof(entry)==sizeof(void*));
    void* address{};
    std::memcpy(&address,&entry,sizeof(address));
    return address;
}
void install_direct(){
    vm.has_exception=[](Ctx c){bool bad=pending; pending=false; return bad||test_mode==3||c!=&context;};
    functions.get_vm_context=[]()->Ctx{return test_mode==2?nullptr:&context;};
    fn.get_function=[](Method m)->void*{
        using Callback=Data*(*)(Data*,Ctx,Object);
        const Callback choices[]{nullptr,joint_get<1>,joint_get<2>,joint_get<3>,joint_get<4>};
        if(test_mode==4 || (test_mode==5 && m->unused!=4))return nullptr;
        if(m->unused==5 || m->unused==6) {
            if (test_mode==6 && m->unused==5) return nullptr;
            if (test_mode==7 && m->unused==6) return nullptr;
            using Entry=void*(*)(Ctx,Object,void*);
            Entry entry=m->unused==5 ? pose_set<5> : pose_set<6>;
            if (test_mode==8) return nullptr;
            void* out{};std::memcpy(&out,&entry,sizeof(out));return out;
        }
        if(m->unused==7||m->unused==9||m->unused==10){
            void* address{};
            if (m->unused==10) {
                if(test_mode==6)return nullptr;
                auto epoch_fn=owner_state<10,std::uint32_t>;
                std::memcpy(&address,&epoch_fn,sizeof(address));
            } else {
                if(test_mode==7)return nullptr;
                auto flag_fn=m->unused==7 ? owner_state<7,bool>:owner_state<9,bool>;
                std::memcpy(&address,&flag_fn,sizeof(address));
            }
            return address;
        }
        if (m->unused==8) return test_mode==6?nullptr:easy_pointer(current_status<8,Object>);
        if (m->unused==12) return test_mode==7?nullptr:easy_pointer(runtime_component);
        if (m->unused==13) return test_mode==8?nullptr:easy_pointer(current_status<13,Object,std::uint32_t>);
        if (m->unused==15) return test_mode==6?nullptr:easy_pointer(current_status<15,bool>);
        if (m->unused==16) return test_mode==7?nullptr:easy_pointer(current_status<16,Object>);
        if(m->unused<1 || m->unused>4)std::abort();
        void* pointer{};
        std::memcpy(&pointer,&choices[m->unused],sizeof(pointer));
        return pointer;
    };
    if(test_mode) sdk.vm_context=&vm;
}
void prepare() {
    for (int i=0;i<22;++i) types[i].unused=i;
    for (int i=0;i<28;++i) methods[i].unused=i;
    actor.type=17;
    items[0].type=4; items[1].type=5; items[2].type=6; items[3].type=4;
    for (int i=0;i<6;++i) rigGraph[i].type=14+i%3;
    faceGraph[0].type=9;
    faceGraph[1].type=faceGraph[2].type=5;
    faceGraph[3].type=6;faceGraph[4].type=12;faceGraph[5].type=13;
    td.get_runtime_type=[](Type t){return reinterpret_cast<Object>(t);};
    mo.add_ref=[](Object o){++row(o)->refs;++leases;};
    mo.release=[](Object o){--row(o)->refs;--leases;};
    functions.get_tdb=[]()->Db{return dbs+db;};
    functions.typeof_=[](const char*)->Object{return nullptr;};
    database.find_type=[](Db,const char* n)->Type{
        for (int i=0;i<22;++i) if (!std::strcmp(n,classes[i])) return types+i;
        return nullptr;
    };
    database.get_type=[](Db,unsigned i)->Type{return i<22?types+i:nullptr;};
    database.find_type_by_fqn=database.get_type;
    td.get_index=[](Type t)->unsigned{return static_cast<unsigned>(t->unused);};
    td.get_fqn=td.get_index;
    td.is_derived_from=[](Type t,Type u){return t==u || (t==types+17 && u==types+10);};
    td.get_full_name=[](Type t,char* dest,unsigned cap,unsigned* out) {
        const auto n=classes[t->unused];
        *out=static_cast<unsigned>(std::strlen(n));
        if (cap<=*out) return 1;
        std::memcpy(dest,n,*out+1);
        return 0;
    };
    td.is_valuetype=[](Type t){return t==types+1||t==types+2||t==types+7||t==types+8||t==types+21;};
    td.get_valuetype_size=[](Type t)->unsigned{return t==types+21?1u:(t==types+1?12u:16u);};
    td.find_method=[](Type t,const char* name)->Method{
        for (int i=0;i<28;++i) {
            if (t!=types+owners[i] && !(t==types+17 && owners[i]==10)) continue;
            const char* full=i==5?"set_LocalPosition(via.vec3)":i==6?"set_LocalRotation(via.Quaternion)":
                i==12?"getComponent(System.Type)":i==13?"getPartsObject(System.UInt32)":
                i==17?"getLayer(System.UInt32)":names[i];
            if (!std::strcmp(full,name)) return methods+i;
        }
        return nullptr;
    };
    fn.get_name=[](Method m){return names[m->unused];};
    fn.is_static=[](Method){return false;};
    fn.get_declaring_type=[](Method m)->Type{return types+owners[m->unused];};
    fn.get_return_type=[](Method m)->Type{return types+results[m->unused];};
    fn.get_num_params=[](Method m)->unsigned{return m==methods+5||m==methods+6||(m->unused==12||m->unused==13||m->unused==17)?1u:0u;};
    fn.get_params=[](Method m,REFrameworkMethodParameter* param,unsigned len,unsigned* n) {
        if (!fn.get_num_params(m) || len<sizeof(*param)) return 1;
        param->t=types+(m==methods+5?1:m==methods+6?2:m==methods+12?11:8);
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
int motion_case(lua_State* l) {
    if (leases || motion_layers[0].refs!=2 || motion_layers[1].refs!=2)
        return luaL_error(l,"unreleased layer");
    bank_id=static_cast<unsigned>(luaL_checkinteger(l,1));
    motion_id=static_cast<unsigned>(luaL_checkinteger(l,2));
    motion_time=static_cast<float>(luaL_checknumber(l,3));
    failAt=static_cast<int>(luaL_optinteger(l,4,0));
    layer_index=static_cast<int>(luaL_optinteger(l,5,0));
    motion_layers[0].type=18;
    motion_layers[1].type=layer_index==3 ? 4:18;
    attempt=0;
    lua_pushinteger(l,layer_invocations);
    layer_invocations=0;
    return 1;
}
int actor_check(lua_State* l) {
    if (leases!=0) return luaL_error(l,"unreleased owner");
    actorState=static_cast<int>(luaL_optinteger(l,1,0));
    failAt=static_cast<int>(luaL_optinteger(l,2,0));
    attempt=0;
    items[1].refs=actorState==3?0u:2u;
    actor.refs=actorState==4?0u:2u;
    lua_pushlightuserdata(l,&actor);
    lua_pushlightuserdata(l,&items[1]);
    lua_pushinteger(l,reinterpret_cast<lua_Integer>(&items[1]));
    return 3;
}
int rig_check(lua_State* l) {
    if (leases!=0 || items[2].refs!=2) return luaL_error(l,"unreleased motion");
    drop=0;
    rigMissing=static_cast<int>(luaL_optinteger(l,1,0));
    failAt=static_cast<int>(luaL_optinteger(l,2,0));
    rigChanged=static_cast<int>(luaL_optinteger(l,3,0));
    attempt=0;
    lua_pushlightuserdata(l,&items[1]);
    for (auto* v:{&items[2],rigGraph,rigGraph+1,rigGraph+2}) lua_pushinteger(l,reinterpret_cast<lua_Integer>(v));
    return 5;
}
int face_check(lua_State* l) {
    if (leases!=0) return luaL_error(l,"unreleased component");
    for (const auto& x:faceGraph) if (x.refs!=2 && &x!=faceGraph) return luaL_error(l,"unbalanced pins");
    drop=static_cast<int>(luaL_checkinteger(l,1));
    faceGraph[0].refs=drop==8?0u:2u;
    failAt=static_cast<int>(luaL_optinteger(l,2,0));
    attempt=0;
    lua_pushlightuserdata(l,&items[1]);
    for (auto* v:{faceGraph+3,&items[0],faceGraph+5,faceGraph+4}) lua_pushinteger(l,reinterpret_cast<lua_Integer>(v));
    return 5;
}
int status(lua_State* l) {
    if (lua_gettop(l)) {
        reject=static_cast<int>(luaL_checkinteger(l,1));
        db=lua_toboolean(l,2)?1u:0u;
        valid=!lua_toboolean(l,3);constructed=!lua_toboolean(l,4);rotate_owner=lua_toboolean(l,5)!=0;
        items[15].refs=lua_toboolean(l,6)?0u:2u;
        heels=lua_toboolean(l,7)!=0;
        lifting=lua_toboolean(l,8)!=0;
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
    if (argc!=3 && argc!=4) return 2;
    if (argc==4) {
        if (!args[3][0] || args[3][1] || args[3][0]<'0' || args[3][0]>'8') return 2;
        test_mode=args[3][0]-'0';
    }
    auto lib=LoadLibraryExA(args[1],nullptr,LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR|LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!lib) return 3;
    prepare();
    if (test_mode) install_direct();
    REFrameworkPluginVersion version{};
    symbol<REFPluginRequiredVersionFn>(lib,"reframework_plugin_required_version")(&version);
    REFrameworkPluginInitializeParam start{nullptr,&version,&api,nullptr,&sdk};
    if (!symbol<REFPluginInitializeFn>(lib,"reframework_plugin_initialize")(&start)) return 4;
    lua_State* l=luaL_newstate();
    luaL_openlibs(l);
    lua_register(l,"actor_check",actor_check);
    lua_register(l,"motion_case",motion_case);
    lua_register(l,"rig_check",rig_check);
    lua_register(l,"face_check",face_check);lua_register(l,"joint",sample);lua_register(l,"status",status);
    lua_register(l,"ground_data",ground_data);
    lua_register(l,"restore_input",([](lua_State* state_ptr){
        const auto count=lua_rawlen(state_ptr,1); if(count>41) return luaL_error(state_ptr,"number of channels");
        for (std::size_t j=0;j<count;++j) {
            lua_rawgeti(state_ptr,1,j+1);
            unsigned k=0;
            for(auto key:{"x","y","z","w"}) {
                lua_getfield(state_ptr,-1,key);
                items[15+j].local_rot[k++]=static_cast<float>(luaL_checknumber(state_ptr,-1));
                lua_pop(state_ptr,1);
            }
            lua_pop(state_ptr,1);
        }
        return 0;
    }));
    for (auto k:{"wmp_seated_loop_bind","wmp_joint_rotation_bind","wmp_ground_current","wmp_pose_owner","wmp_linked_drive","wmp_linked_walk","wmp_heel_drive","wmp_npc_receiver_current","wmp_seated_hands","wmp_expression_position","wmp_rig_current","wmp_actor_root_current","wmp_ground_animation","wmp_seated_origin","wmp_joint_read_bind","wmp_joint_read_batch"}) {
        lua_pushcfunction(l,symbol<lua_CFunction>(lib,k));lua_setglobal(l,k);
    }
    lua_pushcfunction(l,symbol<lua_CFunction>(lib,"wmp_seated_sample"));
    lua_setglobal(l,"measure_sample");
    const int rc=luaL_dofile(l,args[2]);
    if (rc) std::fprintf(stderr,"%s\n",lua_tostring(l,-1));
    lua_close(l);
    if ((test_mode==1)&&!used&&std::strstr(args[2],"native_linked_drive.inc")) return 33;
    if (test_mode!=1&&test_mode!=5&&test_mode<6&&used)return 42;
    if (pending) return 45;
    if (argc == 4) std::printf("Typed pose reads %zu\n",used);
    std::printf("actors %u %u %u %u %u\n",actor_checks[8],actor_checks[12],actor_checks[13],actor_checks[15],actor_checks[16]);
    std::printf("state reads %u %u %u\n",stat_calls[0],stat_calls[1],stat_calls[2]);
    std::printf("setter requests %u %u\n", pose_calls[0],pose_calls[1]);
    std::printf("method requests %zu\n",used); return rc;
}

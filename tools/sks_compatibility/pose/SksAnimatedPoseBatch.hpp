#pragma once

#include "PortableVoidSetter.hpp"
#ifdef WMP_SKS_JOINT_CHANNELS
#pragma push_macro("near")
#include <Windows.h>
#pragma pop_macro("near")
#endif
#ifdef WMP_SKS_FIXED_CHANNELS
#include <bit>
#include <cstdint>
#endif
#include <new>
#include <utility>

namespace sks::animated_pose_batch {
using portable_void_setter::Outcome;
using portable_void_setter::Result;
using portable_void_setter::exact_type;
using portable_void_setter::invoke;

inline constexpr std::size_t max_joints = 768;
inline constexpr const char* buffer_type = "WMP.SksAnimatedPoseBatch.Rows";
inline constexpr const char* binding_type = "WMP.SksAnimatedPoseBatch.Binding";
inline constexpr std::array<std::size_t, 3> offsets{0, 3, 7};
inline constexpr std::array<std::size_t, 3> sizes{3, 4, 3};

using Row = std::array<float, 10>;

#ifdef WMP_SKS_FIXED_CHANNELS
// 保留浮点数的原始位。IEEE 单精度指数全 1 时才是无穷或 NaN。
static_assert(sizeof(float) == sizeof(std::uint32_t) && std::numeric_limits<float>::is_iec559);
inline bool finite_component(float value) noexcept {
    return (std::bit_cast<std::uint32_t>(value) & 0x7f800000u) != 0x7f800000u;
}
#endif

// Lua 仅持有本次实际用到的行。长度从 userdata 读取，视图只在当前调用中有效。
static_assert(sizeof(Row) == 10 * sizeof(float));
static_assert(alignof(Row) <= alignof(double));
struct Buffer {
    std::size_t length;
    Row* rows;
    explicit operator bool() const noexcept { return rows != nullptr; }
};

inline constexpr const char* list_type = "WMP.SksAnimatedPoseBatch.Joints";

struct Binding {
    const REFrameworkSDKData* api;
    REFrameworkTDBHandle database;
    REFrameworkTypeDefinitionHandle joint;
    std::array<REFrameworkMethodHandle, 3> read;
    std::array<REFrameworkMethodHandle, 3> write;
};

REFrameworkMethodHandle resolve_read(const Binding& binding, const char* name, std::size_t size) {
    const auto* api = binding.api;
    const auto method = api->type_definition->find_method(binding.joint, name);
    if (!method || api->method->is_static(method) || api->method->get_declaring_type(method) != binding.joint
        || api->method->get_num_params(method) != 0) return nullptr;
    const auto actual = api->method->get_name(method);
    const auto type = api->method->get_return_type(method);
    if (!actual || std::strcmp(actual, name) || !exact_type(api, type, size == 4 ? "via.Quaternion" : "via.vec3")
        || !api->type_definition->is_valuetype(type)
        || api->type_definition->get_vm_obj_type(type) != REFRAMEWORK_VM_OBJ_TYPE_VALTYPE) return nullptr;
    const auto bytes = api->type_definition->get_valuetype_size(type);
    return bytes == 16 || (size == 3 && bytes == 12) ? method : nullptr;
}

Buffer get_buffer(lua_State* state, int index) {
    if (lua_type(state, index) != LUA_TUSERDATA) return {};
    auto* base = luaL_testudata(state, index, buffer_type);
    const auto size = lua_rawlen(state, index);
    if (!base || size == 0 || size > max_joints * sizeof(Row) || size % sizeof(Row) != 0) return {};
    return {size / sizeof(Row), static_cast<Row*>(base)};
}

Buffer push_buffer(lua_State* state, std::size_t count) {
    // 两处调用均先检验关节数，再一次性构造连续数组。沿用原有双缓冲交换时机。
    auto* rows = ::new (lua_newuserdatauv(state, count * sizeof(Row), 0)) Row[count];
    luaL_setmetatable(state, buffer_type);
    return {count, rows};
}

bool get_joints(lua_State* state, std::array<void*, max_joints>& joints, std::size_t count) {
    if (count == 0 || count > joints.size()) return false;
    if (lua_type(state, 1) == LUA_TUSERDATA) {
        if (lua_rawlen(state, 1) != count * sizeof(void*)) return false;
        const auto* block = luaL_testudata(state, 1, list_type);
        if (!block) return false;
        lua_getiuservalue(state, 1, 1);
        const bool bound_here = lua_rawequal(state, -1, lua_upvalueindex(1)) != 0;
        const bool anchored = lua_getiuservalue(state, 1, 2) == LUA_TTABLE && lua_rawlen(state, -1) == count;
        lua_pop(state, 2);
        if (!bound_here || !anchored) return false;
        std::memcpy(joints.data(), block, count * sizeof(void*));
        return true;
    }
    if (lua_type(state, 1) != LUA_TTABLE || lua_rawlen(state, 1) != count)
        return false;
    for (std::size_t index = 0; index < count; ++index) {
        // lua_rawgeti 已返回栈顶值类型，避免为每个关节再查一次。
        if (lua_rawgeti(state, 1, static_cast<lua_Integer>(index + 1)) != LUA_TLIGHTUSERDATA) {
            lua_pop(state, 1);
            return false;
        }
        joints[index] = lua_touserdata(state, -1);
        lua_pop(state, 1);
        if (!joints[index]) return false;
    }
    return true;
}

const Binding& bound(lua_State* state) {
    return *static_cast<const Binding*>(lua_touserdata(state, lua_upvalueindex(1)));
}

#ifdef WMP_SKS_FIXED_CHANNELS
#ifdef WMP_SKS_JOINT_CHANNELS
// via.Joint 的位置和旋转按 REFramework 的 RETransform 读取。
// 仅本次使用刚验证的关节表。能力不齐时按字段回到反射。
struct ChannelReads {
    using Context=REFrameworkVMContextHandle;
    struct alignas(16) Channel { float v[4]; };
    using Get=Channel* (*)(Channel*,Context,REFrameworkManagedObjectHandle);
    Context context{};
    Get fn[3]{};
    bool (*has_exception)(Context){};
    bool available{};

    void prepare(const Binding& b, bool packed) {
        auto a=b.api;
        if (!packed || !a->method->get_function || !a->functions->get_vm_context
            || !a->vm_context || !a->vm_context->has_exception) return;
        context=a->functions->get_vm_context();
        has_exception=a->vm_context->has_exception;
        if (!context || has_exception(context)) return;
        for (unsigned i=0; i<2; ++i) {
            auto addr=a->method->get_function(b.read[i]);
            if (!addr) return;
            std::memcpy(&fn[i],&addr,sizeof(addr));
        }
        available=fn[0]!=fn[1];
#ifdef WMP_SKS_SCALE_CHANNEL
        // get_LocalScale 与 get_LocalPosition 均已在绑定时核对 via.Joint 的无参 via.vec3。
        // 两个实际返回类型不同或找不到独立入口时，仅缩放回到反射调用。
        if (available) {
            try {
                if (a->method->get_return_type(b.read[0]) == a->method->get_return_type(b.read[2])) {
                    auto addr=a->method->get_function(b.read[2]);
                    if (addr) {
                        Get scale{};
                        std::memcpy(&scale,&addr,sizeof(addr));
                        if (scale!=fn[0] && scale!=fn[1]) fn[2]=scale;
                    }
                }
            } catch (...) {}
        }
#endif
    }
    bool eligible(const Binding& b, void* joint) const {
        if(!available) return false;
        const auto obj=static_cast<REFrameworkManagedObjectHandle>(joint);
        const auto objects=b.api->managed_object;
        return objects->is_managed_object(joint) && objects->get_type_definition(obj)==b.joint;
    }
    static int filter(unsigned code) noexcept {
        return code==EXCEPTION_ACCESS_VIOLATION || code==EXCEPTION_IN_PAGE_ERROR ||
            code==EXCEPTION_DATATYPE_MISALIGNMENT ? EXCEPTION_EXECUTE_HANDLER:EXCEPTION_CONTINUE_SEARCH;
    }
    bool call(Get reader, void* joint, Channel* output) const {
        __try {
            auto value=reader(output,context,static_cast<REFrameworkManagedObjectHandle>(joint));
            return value==output && !has_exception(context);
        } __except (filter(GetExceptionCode())) {
            return false;
        }
    }
    template<std::size_t field>
    bool read(void* joint,float* out) const noexcept {
        static_assert(field<3);
        try {
            Channel reply{};
            if(!call(fn[field],joint,&reply)) return false;
            for(unsigned i=0;i<sizes[field];++i)
                if(!finite_component(reply.v[i]))return false;
            std::memcpy(out,reply.v,sizes[field]*sizeof(float));
            return true;
        } catch(...) { return false; }
    }
};
#endif

template<std::size_t field>
bool read_value(const Binding& binding, void* joint, float* out) noexcept {
    try {
        alignas(16) reframework::InvokeRet value{};
        if (binding.api->method->invoke(binding.read[field], joint, nullptr, 0, &value, sizeof(value))
                != REFRAMEWORK_ERROR_NONE || value.exception_thrown) return false;
        std::memcpy(out, value.bytes.data(), sizes[field] * sizeof(float));
        for (std::size_t index = 0; index < sizes[field]; ++index)
            if (!finite_component(out[index])) return false;
        return true;
    } catch (...) {
        return false;
    }
}

#ifdef WMP_SKS_JOINT_CHANNELS
struct FrameRead {
    ChannelReads typed{};
    FrameRead(const Binding& b,lua_State* l,bool wanted=true) noexcept {
        if(wanted) try { typed.prepare(b,lua_type(l,1)==LUA_TUSERDATA); }
        catch (...) { typed.available=false; }
    }
    bool valid(const Binding& b,void* j) const noexcept {
        try { return typed.eligible(b,j); }
        catch(...){ return false; }
    }
    template<std::size_t field>
    bool get(bool use,const Binding& b,void* j,float* out) const noexcept {
        if constexpr(field<2) {
            if(use)return typed.read<field>(j,out);
        }
#ifdef WMP_SKS_SCALE_CHANNEL
        else if (use && typed.fn[2]) return typed.read<field>(j,out);
#endif
        return read_value<field>(b,j,out);
    }
};
#endif

template<std::size_t field>
bool same_value(const float* a, const float* b) noexcept {
    return std::memcmp(a, b, sizes[field] * sizeof(float)) == 0;
}

template<std::size_t field>
Outcome write_value(const Binding& binding, void* joint, const float* value) {
    if constexpr (field == 1) {
        alignas(16) glm::quat rotation(value[3], value[0], value[1], value[2]);
        return invoke(binding.api, binding.write[field], joint, &rotation);
    }
    alignas(16) std::array<float, 4> packed{value[0], value[1], value[2], 0};
    return invoke(binding.api, binding.write[field], joint, packed.data());
}
#ifdef WMP_SKS_SUBMIT
// 只提交原来已通过关节和方法签名检查、本来就要写的通道。
// 缩放、缺失接口和非批处理调用均保留原提交方式。
struct PoseSubmission {
    using Context = REFrameworkVMContextHandle;
    using Object = REFrameworkManagedObjectHandle;
    using Set = void* (*)(Context,Object,void*);
    Set commands[2]{};
    const ChannelReads& owner;
    bool resolved = false;
    explicit PoseSubmission(const FrameRead& read) : owner(read.typed) {}

    // 无差异时不解析写入方法。先前的正常回放也能使用与初次提交相同的经验证接口。
    void resolve(const Binding& b) {
        resolved = true;
        if (!owner.available) return;
        try {
            for(int i=0;i<2;++i) {
                const auto fn=b.api->method->get_function(b.write[i]);
                static_assert(sizeof(fn)==sizeof(Set));
                std::memcpy(&commands[i],&fn,sizeof(fn));
            }
            if(commands[0]==commands[1]) commands[0]=commands[1]=nullptr;
        } catch (...) {
            commands[0]=commands[1]=nullptr;
        }
    }
    Outcome send(Set set,Object j,void* values) const {
        __try {
            set(owner.context,j,values);
            if (!owner.has_exception(owner.context)) return {Result::written,REFRAMEWORK_ERROR_NONE};
            return {Result::api_error,REFRAMEWORK_ERROR_EXCEPTION};
        } __except(ChannelReads::filter(GetExceptionCode())) {
            return {Result::native_error,REFRAMEWORK_ERROR_EXCEPTION};
        }
    }
    template<std::size_t field>
    Outcome apply(const Binding& b,void* j,const float* v,bool& known,bool& ready) {
        if constexpr(field<2) {
            if (!resolved) resolve(b);
            if(commands[field]) {
                try {
                    if (!known) {
                        ready=owner.eligible(b,j);
                        known=true;
                    }
                    if (ready) {
                        alignas(16) float packed[4]{};
                        std::memcpy(packed,v,sizes[field]*sizeof(float));
                        return send(commands[field],static_cast<Object>(j),packed);
                    }
                } catch (...) { return {Result::cpp_error,REFRAMEWORK_ERROR_UNKNOWN}; }
            }
        }
        return write_value<field>(b,j,v);
    }
};
#endif
#else
bool read_value(const Binding& binding, void* joint, std::size_t field, float* out) noexcept {
    try {
        alignas(16) reframework::InvokeRet value{};
        if (binding.api->method->invoke(binding.read[field], joint, nullptr, 0, &value, sizeof(value))
                != REFRAMEWORK_ERROR_NONE || value.exception_thrown) return false;
        std::memcpy(out, value.bytes.data(), sizes[field] * sizeof(float));
        for (std::size_t index = 0; index < sizes[field]; ++index)
            if (!std::isfinite(out[index])) return false;
        return true;
    } catch (...) {
        return false;
    }
}

bool same_value(const float* a, const float* b, std::size_t field) noexcept {
    return std::memcmp(a, b, sizes[field] * sizeof(float)) == 0;
}

Outcome write_value(const Binding& binding, void* joint, std::size_t field, const float* value) {
    if (field == 1) {
        alignas(16) glm::quat rotation(value[3], value[0], value[1], value[2]);
        return invoke(binding.api, binding.write[field], joint, &rotation);
    }
    alignas(16) std::array<float, 4> packed{value[0], value[1], value[2], 0};
    return invoke(binding.api, binding.write[field], joint, packed.data());
}
#endif

#ifdef WMP_SKS_VECTOR_PACK
// 和 string.pack("<ffffffffff") 的通道次序相同。只读公开的向量分量，
// 不推断 REF 用户数据的内存排列。任何读数异常都交还原有的单次初始化处理。
int from_vectors(lua_State* state) {
    if (lua_gettop(state) != 4 || !lua_isinteger(state, 1)) return 0;
    const auto count = lua_tointeger(state, 1);
    if (count < 1 || count > static_cast<lua_Integer>(max_joints)) return 0;
    for (int table = 2; table <= 4; ++table)
        if (lua_type(state, table) != LUA_TTABLE) return 0;

    auto buffer = push_buffer(state, static_cast<std::size_t>(count));
    const int axes = lua_gettop(state) + 1;
    lua_pushliteral(state, "x"); lua_pushliteral(state, "y");
    lua_pushliteral(state, "z"); lua_pushliteral(state, "w");
    for (std::size_t i = 0; i < buffer.length; ++i) {
        const int vectors = lua_gettop(state) + 1;
        for (int table = 2; table <= 4; ++table) {
            const int kind = lua_geti(state, table, static_cast<lua_Integer>(i + 1));
            if (kind != LUA_TTABLE && kind != LUA_TUSERDATA) return 0;
        }
        auto& row = buffer.rows[i];
        for (std::size_t field = 0; field < sizes.size(); ++field) {
            for (std::size_t k = 0; k < sizes[field]; ++k) {
                lua_pushvalue(state, axes + static_cast<int>(k));
                lua_gettable(state, vectors + static_cast<int>(field));
                int ok{};
                const auto number = lua_tonumberx(state, -1, &ok);
                lua_pop(state, 1);
                if (!ok || !std::isfinite(number)) return 0;
                const auto value = static_cast<float>(number);
                if (!finite_component(value)) return 0;
                row[offsets[field] + k] = value;
            }
        }
        lua_pop(state, 3);
    }
    lua_settop(state, axes - 1);
    return 1;
}
#endif

int from_bytes(lua_State* state) {
    std::size_t length{};
    const auto* data = lua_type(state, 1) == LUA_TSTRING ? lua_tolstring(state, 1, &length) : nullptr;
    const auto count = length / sizeof(Row);
    if (!data || !count || count > max_joints || length % sizeof(Row)) return 0;
    auto buffer = push_buffer(state, count);
    std::memcpy(buffer.rows, data, length);
    for (std::size_t index = 0; index < count; ++index)
        for (const auto component : buffer.rows[index])
            if (!std::isfinite(component)) return 0;
    return 1;
}

// Validate the wrapper-owned list once when a binding starts. The caller keeps
// the original joint wrappers and uses this same list only for its current entry.
int validate_joints(lua_State* state, bool pack) {
    const auto& binding = bound(state);
    const auto count = lua_type(state, 1) == LUA_TTABLE ? lua_rawlen(state, 1) : 0;
    std::array<void*, max_joints> joints;
    if (binding.api->functions->get_tdb() != binding.database || !get_joints(state, joints, count)) return 0;
    try {
        for (std::size_t index = 0; index < count; ++index) {
            const auto managed = static_cast<REFrameworkManagedObjectHandle>(joints[index]);
            if (!binding.api->managed_object->is_managed_object(joints[index])
                || binding.api->managed_object->get_type_definition(managed) != binding.joint) return 0;
        }
    } catch (...) { return 0; }
    if (!pack) {
        lua_pushboolean(state, true);
        return 1;
    }
    // 只替换当前 plan 的私有指针表。绑定和原关节表由同一个 Lua 对象持有，
    // 不向全局登记，退出、换脸或移除接收部件时与对应 plan 一起释放。
    if (lua_type(state, 2) != LUA_TTABLE || lua_rawlen(state, 2) != count) return 0;
    auto* block = lua_newuserdatauv(state, count * sizeof(void*), 2);
    std::memcpy(block, joints.data(), count * sizeof(void*));
    luaL_setmetatable(state, list_type);
    lua_pushvalue(state, lua_upvalueindex(1));
    if (!lua_setiuservalue(state, -2, 1)) return 0;
    lua_pushvalue(state, 2);
    if (!lua_setiuservalue(state, -2, 2)) return 0;
    return 1;
}

int validate(lua_State* state) { return validate_joints(state, false); }
int pack_joints(lua_State* state) { return validate_joints(state, true); }

// A failed read may overwrite scratch space but is never published as an
// animation pose. The Lua caller swaps scratch and saved buffers on success.
int capture(lua_State* state) {
    const auto& binding = bound(state);
    const auto count = lua_type(state, 1) == LUA_TUSERDATA ? lua_rawlen(state, 1) / sizeof(void*)
        : lua_type(state, 1) == LUA_TTABLE ? lua_rawlen(state, 1) : 0;
    std::array<void*, max_joints> joints;
    if (binding.api->functions->get_tdb() != binding.database || !get_joints(state, joints, count)) return 0;
    auto buffer = get_buffer(state, 2);
    if (!buffer || buffer.length != count) {
        buffer = push_buffer(state, count);
    } else {
        lua_pushvalue(state, 2);
    }
#ifdef WMP_SKS_FIXED_CHANNELS
    // 三个通道实际占 3、4、3 个 float。固定长度便于内联拷贝，SDK 读取顺序不变。
#ifdef WMP_SKS_JOINT_CHANNELS
    FrameRead reader(binding,state);
#endif

    for (std::size_t index = 0; index < count; ++index) {
        auto* row = buffer.rows[index].data();
        auto* joint = joints[index];
#ifdef WMP_SKS_JOINT_CHANNELS
        const bool ready=reader.valid(binding,joint);
        if (!reader.get<0>(ready,binding, joint, row + offsets[0])
            || !reader.get<1>(ready,binding, joint, row + offsets[1])
#else
        if (!read_value<0>(binding, joint, row + offsets[0])
            || !read_value<1>(binding, joint, row + offsets[1])
#endif
#if defined(WMP_SKS_JOINT_CHANNELS) && defined(WMP_SKS_SCALE_CHANNEL)
            || !reader.get<2>(ready,binding,joint,row+offsets[2])) return 0;
#else
            || !read_value<2>(binding, joint, row + offsets[2])) return 0;
#endif
    }
#else
    for (std::size_t index = 0; index < count; ++index)
        for (std::size_t field = 0; field < offsets.size(); ++field)
            if (!read_value(binding, joints[index], field, buffer.rows[index].data() + offsets[field])) return 0;
#endif
    return 1;
}

// A native error after writes is distinct from an unsupported call. Restore
// attempts each field like the author's protected per-field loops.
int apply(lua_State* state) {
    const auto& binding = bound(state);
    const auto data = get_buffer(state, 2);
    const auto current = get_buffer(state, 3);
    const bool restore = lua_toboolean(state, 4) != 0;
    const bool test_current = lua_toboolean(state, 5) != 0;
    std::array<void*, max_joints> joints;
    if (!data || (!current && !lua_isnoneornil(state, 3)) || binding.api->functions->get_tdb() != binding.database
        || !get_joints(state, joints, data.length) || (current && current.length != data.length)) return 0;
#ifdef WMP_SKS_FIXED_CHANNELS
#ifdef WMP_SKS_JOINT_CHANNELS
#ifdef WMP_SKS_SUBMIT
    FrameRead reader(binding,state);
    PoseSubmission submission(reader);
#else
    FrameRead reader(binding,state,test_current);
#endif
#endif
    bool success = true;
    Outcome failure{};
    for (std::size_t index = 0; index < data.length; ++index) {
#ifdef WMP_SKS_JOINT_CHANNELS
#ifdef WMP_SKS_SUBMIT
        bool ready=test_current && reader.valid(binding,joints[index]);
        bool known=test_current;
#else
        const bool ready=test_current && reader.valid(binding,joints[index]);
#endif
#endif
        auto channel = [&]<std::size_t field>() {
            constexpr auto position = offsets[field];
            const auto* wanted = data.rows[index].data() + position;
            std::array<float, 4> observed;
            if (current && same_value<field>(wanted, current.rows[index].data() + position)) return true;
#ifdef WMP_SKS_JOINT_CHANNELS
            const bool observed_now = test_current && reader.get<field>(ready, binding, joints[index], observed.data());
#else
            const bool observed_now = test_current && read_value<field>(binding, joints[index], observed.data());
#endif
            if (observed_now && same_value<field>(wanted, observed.data())) return true;
#ifdef WMP_SKS_SUBMIT
            // 常规回放本次读不到关节时沿用原来的反射写入。恢复时逐项重试的语义不变。
            const auto result = (restore || !test_current || observed_now)
                ? submission.apply<field>(binding, joints[index], wanted, known, ready)
                : write_value<field>(binding, joints[index], wanted);
#else
            const auto result = write_value<field>(binding, joints[index], wanted);
#endif
            if (result.result == Result::written) return true;
            success = false;
            failure = result;
            return restore;
        };
        // 还原失败继续尝试后续通道。普通写入失败则立即报告，避免重复写入。
        if (!channel.template operator()<0>() || !channel.template operator()<1>()
            || !channel.template operator()<2>()) return portable_void_setter::finish(state, failure);
    }
#else
    bool success = true;
    for (std::size_t index = 0; index < data.length; ++index) {
        for (std::size_t field = 0; field < offsets.size(); ++field) {
            const auto position = offsets[field];
            const auto* wanted = data.rows[index].data() + position;
            std::array<float, 4> observed;
            if (current && same_value(wanted, current.rows[index].data() + position, field)) continue;
            if (test_current && read_value(binding, joints[index], field, observed.data())
                && same_value(wanted, observed.data(), field)) continue;
            const auto result = write_value(binding, joints[index], field, wanted);
            if (result.result == Result::written) continue;
            if (!restore) return portable_void_setter::finish(state, result);
            success = false;
        }
    }
#endif
    lua_pushboolean(state, success);
    return 1;
}

int at(lua_State* state) {
    const auto data = get_buffer(state, 1);
    const auto index = lua_isinteger(state, 2) ? lua_tointeger(state, 2) : 0;
    if (!data || index <= 0 || static_cast<std::size_t>(index) > data.length) return 0;
    for (const float part : data.rows[static_cast<std::size_t>(index - 1)]) lua_pushnumber(state, part);
    return 10;
}

int equal(lua_State* state) {
    const auto left = get_buffer(state, 1);
    const auto right = get_buffer(state, 2);
    const bool match = left && right && left.length == right.length
        && std::memcmp(left.rows, right.rows, left.length * sizeof(Row)) == 0;
    lua_pushboolean(state, match);
    return 1;
}

// Match the author's neutral-pose check, which compares vector components
// as Lua numbers. Bit equality is reserved for skipping redundant writes.
int near(lua_State* state) {
    const auto left = get_buffer(state, 1);
    const auto right = get_buffer(state, 2);
    const double epsilon = lua_type(state, 3) == LUA_TNUMBER ? lua_tonumber(state, 3) : -1;
    if (!left || !right || left.length != right.length || !std::isfinite(epsilon) || epsilon < 0) return 0;
    for (std::size_t index = 0; index < left.length; ++index) {
        const auto& a = left.rows[index];
        const auto& b = right.rows[index];
        for (std::size_t part = 0; part < a.size(); ++part) {
            if (std::abs(static_cast<double>(a[part]) - static_cast<double>(b[part])) > epsilon) {
                lua_pushboolean(state, false);
                return 1;
            }
        }
    }
    lua_pushboolean(state, true);
    return 1;
}

int bind(lua_State* state) {
    Binding binding{};
    binding.api = static_cast<const REFrameworkSDKData*>(lua_touserdata(state, lua_upvalueindex(1)));
    const auto* api = binding.api;
    if (!api->type_definition->get_valuetype_size || !api->managed_object
        || !api->managed_object->is_managed_object || !api->managed_object->get_type_definition) return 0;
    try {
        binding.database = api->functions->get_tdb();
        binding.joint = binding.database ? api->tdb->find_type(binding.database, "via.Joint") : nullptr;
        if (!exact_type(api, binding.joint, "via.Joint")) return 0;
        constexpr std::array reads{"get_LocalPosition", "get_LocalRotation", "get_LocalScale"};
        constexpr std::array writes{"set_LocalPosition", "set_LocalRotation", "set_LocalScale"};
        for (std::size_t field = 0; field < sizes.size(); ++field) {
            binding.read[field] = resolve_read(binding, reads[field], sizes[field]);
            binding.write[field] = portable_void_setter::resolve(api, binding.joint, writes[field],
                field == 1 ? "via.Quaternion" : "via.vec3");
            if (!binding.read[field] || !binding.write[field]) return 0;
        }
    } catch (...) { return 0; }
    luaL_newmetatable(state, list_type);
    lua_pop(state, 1);
    luaL_newmetatable(state, buffer_type);
    lua_pop(state, 1);
    ::new (lua_newuserdatauv(state, sizeof(Binding), 0)) Binding(binding);
    luaL_newmetatable(state, binding_type);
    lua_setmetatable(state, -2);
    const int methods_index = lua_gettop(state);
    lua_createtable(state, 0, 8);
    for (const auto& entry : std::array<std::pair<const char*, lua_CFunction>, 4>{
             {{"validate", validate}, {"capture", capture}, {"apply", apply}, {"pack_joints", pack_joints}}}) {
        lua_pushvalue(state, methods_index);
        lua_pushcclosure(state, entry.second, 1);
        lua_setfield(state, -2, entry.first);
    }
#ifdef WMP_SKS_VECTOR_PACK
    lua_pushcfunction(state, from_vectors);
    lua_setfield(state, -2, "from_vectors");
#endif
    lua_pushcfunction(state, from_bytes);
    lua_setfield(state, -2, "from_bytes");
    lua_pushcfunction(state, at);
    lua_setfield(state, -2, "at");
    lua_pushcfunction(state, equal);
    lua_setfield(state, -2, "equal");
    lua_pushcfunction(state, near);
    lua_setfield(state, -2, "near");
    return 1;
}

inline void add(lua_State* state, const REFrameworkSDKData* api) {
    lua_getglobal(state, "sks_void_setter");
    lua_pushlightuserdata(state, const_cast<REFrameworkSDKData*>(api));
    lua_pushcclosure(state, bind, 1);
    lua_setfield(state, -2, "bind_animated_pose_batch");
    lua_pop(state, 1);
}
}

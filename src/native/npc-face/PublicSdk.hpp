#pragma once
#include "CopyKernel.hpp"
#include "NativeBoundary.hpp"
#include "FacialName.hpp"
extern "C" {
#include <reframework/API.h>
}
#include <cstring>
#include <cstdint>
#include <limits>
#include <string_view>
#include <utility>

namespace wmp::npc_face {
using Object = REFrameworkManagedObjectHandle;
using Type = REFrameworkTypeDefinitionHandle;
using Method = REFrameworkMethodHandle;
using Field = REFrameworkFieldHandle;
struct Error : std::runtime_error {
    std::int64_t code;
    explicit Error(const char* message, std::int64_t value = -10) : std::runtime_error(message), code(value) {}
};
struct alignas(16) Result {
    union { std::array<std::uint8_t, 128> bytes{}; std::uint8_t byte; std::uint32_t dword; void* ptr; };
    bool exception_thrown{};
};
static_assert(sizeof(Result) == 144 && offsetof(Result, exception_thrown) == 128);

struct Methods {
    Type root{}, component{}, motion{}, secondary{}, go{}, transform{}, joint{}, string{}, array{}, vector{}, quaternion{};
    Method parts{}, owner{}, valid{}, transform_get{}, joints{}, length{}, at{}, name{}, by_name{};
    std::array<Method, 3> local{}, base{}, setters{};
    Field string_length{}, string_chars{};
    unsigned length_offset{}, chars_offset{};
};

inline bool available(const REFrameworkSDKData* s) {
    return s && s->functions && s->functions->get_tdb && s->tdb && s->tdb->find_type
        && s->type_definition && s->type_definition->find_method && s->type_definition->get_full_name
        && s->type_definition->is_derived_from && s->type_definition->is_valuetype
        && s->type_definition->get_valuetype_size && s->method && s->method->invoke
        && s->method->get_name && s->method->get_declaring_type && s->method->get_return_type
        && s->method->get_num_params && s->method->get_params && s->method->is_static
        && s->managed_object && s->managed_object->is_managed_object
        && s->managed_object->get_type_definition && s->managed_object->get_ref_count
        && s->managed_object->add_ref && s->managed_object->release && s->managed_object->get_size
        && s->type_definition->find_field && s->field && s->field->get_name
        && s->field->get_declaring_type && s->field->get_type && s->field->get_offset_from_base
        && s->field->is_static && s->field->is_literal && s->field->get_data_raw;
}
inline bool named(const REFrameworkSDKData* s, Type t, std::string_view name) {
    if (!t) return false;
    char buffer[256]{};
    unsigned size{};
    return s->type_definition->get_full_name(t, buffer, sizeof(buffer), &size) == REFRAMEWORK_ERROR_NONE
        && size == name.size() && std::string_view(buffer, size) == name;
}
inline Method method(const REFrameworkSDKData* s, Type owner, const char* name, Type result,
                     Type argument = nullptr, const char* signature = nullptr) {
    if (!owner) throw Error("missing_owner_type");
    auto m = s->type_definition->find_method(owner, signature ? signature : name);
    if (!m || !s->method->get_name(m) || std::string_view(s->method->get_name(m)) != name
        || s->method->is_static(m) || s->method->get_declaring_type(m) != owner
        || (result && s->method->get_return_type(m) != result)
        || s->method->get_num_params(m) != unsigned(argument != nullptr)) throw Error("method_shape");
    if (argument) {
        REFrameworkMethodParameter p{};
        unsigned count{};
        if (s->method->get_params(m, &p, sizeof(p), &count) != REFRAMEWORK_ERROR_NONE
            || count != 1 || p.t != argument) throw Error("parameter_shape");
    }
    return m;
}
inline Methods resolve(const REFrameworkSDKData* s) {
    if (!available(s)) throw Error("public_sdk_unavailable");
    auto db = s->functions->get_tdb();
    if (!db) throw Error("tdb_unavailable");
    auto find = [&](const char* n) {
        auto t = s->tdb->find_type(db, n);
        if (!named(s, t, n)) throw Error("type_shape");
        return t;
    };
    Methods m;
    m.root = find("app.CharacterEditRegionRoot"); m.component = find("via.Component");
    m.motion = find("via.motion.Motion"); m.secondary = find("via.motion.ChildSecondary");
    m.go = find("via.GameObject"); m.transform = find("via.Transform"); m.joint = find("via.Joint");
    m.string = find("System.String"); m.array = find("System.Array");
    m.vector = find("via.vec3"); m.quaternion = find("via.Quaternion");
    const auto i32 = find("System.Int32"), u32 = find("System.UInt32"), boolean = find("System.Boolean");
    const auto object = find("System.Object"), void_type = find("System.Void");
    const auto character = find("System.Char");
    if (s->type_definition->is_valuetype(m.string)
        || !s->type_definition->is_valuetype(i32) || s->type_definition->get_valuetype_size(i32) != 4
        || !s->type_definition->is_valuetype(character) || s->type_definition->get_valuetype_size(character) != 2)
        throw Error("string_scalar_shape", -30);
    auto string_field = [&](const char* name, Type type) {
        const auto field = s->type_definition->find_field(m.string, name);
        if (!field || !s->field->get_name(field) || std::string_view(s->field->get_name(field)) != name
            || s->field->get_declaring_type(field) != m.string || s->field->get_type(field) != type
            || s->field->is_static(field) || s->field->is_literal(field)) throw Error("string_field_shape", -30);
        return field;
    };
    m.string_length = string_field("_stringLength", i32);
    m.string_chars = string_field("_firstChar", character);
    m.length_offset = s->field->get_offset_from_base(m.string_length);
    m.chars_offset = s->field->get_offset_from_base(m.string_chars);
    if (!m.length_offset || m.length_offset > 4096 || m.length_offset % alignof(std::int32_t)
        || m.chars_offset != m.length_offset + sizeof(std::int32_t)
        || m.chars_offset % alignof(char16_t)) throw Error("string_field_layout", -30);
    for (auto type : {m.vector, m.quaternion}) {
        const auto size = s->type_definition->get_valuetype_size(type);
        if (!s->type_definition->is_valuetype(type)
            || (type == m.vector ? size != 12 && size != 16 : size != 16)) throw Error("pose_value_shape");
    }
    m.parts = method(s, m.root, "getPartsObject", m.go, u32, "getPartsObject(System.UInt32)");
    m.owner = method(s, m.component, "get_GameObject", m.go);
    m.valid = method(s, m.component, "get_Valid", boolean);
    m.transform_get = method(s, m.go, "get_Transform", m.transform);
    m.joints = method(s, m.transform, "get_Joints", nullptr);
    auto array_type = s->method->get_return_type(m.joints);
    if (!array_type || !s->type_definition->is_derived_from(array_type, m.array)) throw Error("joint_array_shape");
    m.length = method(s, m.array, "get_Length", i32);
    m.at = method(s, m.array, "GetValue", object, i32, "GetValue(System.Int32)");
    m.name = method(s, m.joint, "get_Name", m.string);
    m.by_name = method(s, m.transform, "getJointByName", m.joint, m.string, "getJointByName(System.String)");
    constexpr const char* local[]{"get_LocalPosition", "get_LocalRotation", "get_LocalScale"};
    constexpr const char* base[]{"get_BaseLocalPosition", "get_BaseLocalRotation", "get_BaseLocalScale"};
    constexpr const char* setter[]{"set_LocalPosition", "set_LocalRotation", "set_LocalScale"};
    for (unsigned i = 0; i < 3; ++i) {
        const auto type = i == 1 ? m.quaternion : m.vector;
        m.local[i] = method(s, m.joint, local[i], type);
        m.base[i] = method(s, m.joint, base[i], type);
        m.setters[i] = method(s, m.joint, setter[i], void_type, type);
    }
    return m;
}

// Six positive parent leases anchor one synchronous public-return traversal.
// Nonpositive returned Array/Joint/String objects are BORROWED only in that
// scope, matching REF's ephemeral-return rule; never add_ref or release them.
// No cross-call objects or pose cache. Uncertain credits still poison service.
class Host {
    const REFrameworkSDKData* s_;
    const Methods& m_;
    bool& poisoned_;
    std::array<Object, 16> pins_{};
    std::array<bool, 16> credits_{};
    std::size_t pin_count_{};
    bool parents_ready_{};
    Object source_{}, target_{}, array_{};
    std::pair<Object,bool> pop_pin() noexcept {
        const auto index = --pin_count_;
        const auto result = std::pair{pins_[index],credits_[index]};
        pins_[pin_count_] = nullptr;
        credits_[pin_count_] = false;
        return result;
    }
public:
    Host(const REFrameworkSDKData* s, const Methods& m, bool& poisoned) : s_(s), m_(m), poisoned_(poisoned) {}
    Host(const Host&) = delete;
    Host& operator=(const Host&) = delete;
    ~Host() {
        while (pin_count_) {
            const auto [object,credit] = pop_pin();
            if (credit) try { native([&] { s_->managed_object->release(object); return true; }); } catch (...) { poisoned_ = true; }
        }
    }
    Result invoke(Method method, Object object, void* argument = nullptr, bool has = false) {
        if (poisoned_) throw Error("service_poisoned", -2);
        Result result{};
        const auto code = native([&] { return s_->method->invoke(method, object, has ? &argument : nullptr,
            has ? sizeof(argument) : 0, &result, sizeof(result)); });
        if (code != REFRAMEWORK_ERROR_NONE || result.exception_thrown) throw Error("invoke_failed_no_retry", -40);
        return result;
    }
    bool is(Object o, Type expected) {
        if (!o || !native([&] { return s_->managed_object->is_managed_object(o); })) return false;
        auto t = native([&] { return s_->managed_object->get_type_definition(o); });
        return t && (t == expected || native([&] { return s_->type_definition->is_derived_from(t, expected); }));
    }
    Object hold(Object o, Type type, std::int64_t role = -20, bool public_return = false) {
        if (!is(o, type)) throw Error("object_type_changed", role);
        const auto count = native([&] { return s_->managed_object->get_ref_count(o); });
        const bool credit = count > 0 && count <= unsigned((std::numeric_limits<int>::max)());
        if (!credit && (!public_return || !parents_ready_
            || (type != m_.array && type != m_.joint && type != m_.string)))
            throw Error("nonpositive_without_parent_scope", role);
        if (pin_count_ == pins_.size()) throw Error("pin_capacity_exceeded", -41);
        pins_[pin_count_] = o;
        credits_[pin_count_++] = credit;
        if (credit) {
            try { native([&] { s_->managed_object->add_ref(o); return true; }); }
            catch (...) { pop_pin(); poisoned_ = true; throw; }
        }
        return o;
    }
    Object object(Method method, Object owner, Type type, void* argument = nullptr, bool has = false,
                  std::int64_t role = -20, bool public_return = false) {
        return hold(static_cast<Object>(invoke(method, owner, argument, has).ptr), type, role, public_return);
    }
    void prepare(Object root, Object receiver, Object face, Object part, std::uint32_t hash) {
        // Seven base pins plus at most three current-joint pins. Dynamic name
        // matching releases the preceding joint group before reading another.
        hold(root, m_.root, -20); hold(receiver, m_.component, -21);
        if (!is(receiver, m_.motion) && !is(receiver, m_.secondary)) throw Error("receiver_type", -21);
        hold(face, m_.go, -22); hold(part, m_.go, -23);
        if (face == part || invoke(m_.valid, receiver).byte != 1
            || invoke(m_.owner, receiver).ptr != part
            || invoke(m_.parts, root, reinterpret_cast<void*>(std::uintptr_t(935285574)), true).ptr != face
            || invoke(m_.parts, root, reinterpret_cast<void*>(std::uintptr_t(hash)), true).ptr != part)
            throw Error("actor_local_slot_changed", -33);
        source_ = object(m_.transform_get, face, m_.transform, nullptr, false, -24);
        target_ = object(m_.transform_get, part, m_.transform, nullptr, false, -25);
        if (invoke(m_.valid, source_).byte != 1 || invoke(m_.valid, target_).byte != 1) throw Error("invalid_transform", -33);
        parents_ready_ = true;
        array_ = object(m_.joints, source_, m_.array, nullptr, false, -26, true);
    }
    int count() { return static_cast<int>(invoke(m_.length, array_).dword); }
    void unpin_joints() {
        while (pin_count_ > 7) {
            const auto [o,credit] = pop_pin();
            if (credit) try { native([&] { s_->managed_object->release(o); return true; }); } catch (...) { poisoned_ = true; throw; }
        }
    }
    Object source(int index) {
        unpin_joints();
        auto o = static_cast<Object>(invoke(m_.at, array_, reinterpret_cast<void*>(std::intptr_t(index)), true).ptr);
        return o ? hold(o, m_.joint, -27, true) : nullptr;
    }
    Object name(Object joint) { return object(m_.name, joint, m_.string, nullptr, false, -28, true); }
    bool facial(Object name) {
        const auto base = reinterpret_cast<std::uintptr_t>(name);
        const auto size = native([&] { return s_->managed_object->get_size(name); });
        if (size < m_.chars_offset + sizeof(char16_t) || base > UINTPTR_MAX - size)
            throw Error("string_instance_size", -31);
        const auto length_data = native([&] { return s_->field->get_data_raw(m_.string_length, name, false); });
        if (reinterpret_cast<std::uintptr_t>(length_data) != base + m_.length_offset)
            throw Error("string_instance_offset", -31);
        const auto length = native([&] {
            std::int32_t value{};
            std::memcpy(&value, length_data, sizeof(value));
            return value;
        });
        if (length < 0) throw Error("negative_string_length", -31);
        if (length > 96) return false;
        const auto bytes = (static_cast<unsigned>(length) + 1) * sizeof(char16_t);
        if (bytes > size - m_.chars_offset) throw Error("string_payload_size", -31);
        const auto chars = native([&] { return s_->field->get_data_raw(m_.string_chars, name, false); });
        if (reinterpret_cast<std::uintptr_t>(chars) != base + m_.chars_offset) throw Error("string_instance_offset", -31);
        std::array<char16_t, 97> text{};
        native([&] { std::memcpy(text.data(), chars, bytes); return true; });
        if (text[static_cast<unsigned>(length)] != 0) throw Error("unterminated_string", -31);
        return facial_name(std::u16string_view(text.data(), static_cast<unsigned>(length)));
    }
    Object target(Object name) {
        auto o = static_cast<Object>(invoke(m_.by_name, target_, name, true).ptr);
        return o ? hold(o, m_.joint, -29, true) : nullptr;
    }
    Value read(Object joint, Property property, bool base) {
        const auto i = static_cast<unsigned>(property);
        const auto result = invoke(base ? m_.base[i] : m_.local[i], joint);
        Value value{};
        std::memcpy(value.data(), result.bytes.data(), i == 1 ? 16 : 12);
        return value;
    }
    void write(Object joint, Property property, const Value& value) {
        alignas(16) Value aligned = value;
        invoke(m_.setters[static_cast<unsigned>(property)], joint, aligned.data(), true);
    }
};
}

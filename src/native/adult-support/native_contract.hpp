#pragma once
#include <algorithm>
#include <initializer_list>
#include <string_view>
#include <reframework/API.h>
#include "arm_driver.hpp"
#include "resident_certificate.hpp"
#include "holder_witness.hpp"

namespace wmp_arm {
struct MetadataSdkError {};
inline REFrameworkMethodHandle method(const REFrameworkSDKData* s, const char* owner,
        const char* name, const char* returned, std::initializer_list<const char*> parameters,
        bool stat = false) {
    if (!s || !s->functions || !s->tdb || !s->method || !s->functions->get_tdb
        || !s->tdb->find_type || !s->tdb->find_method || !s->method->get_name
        || !s->method->get_declaring_type || !s->method->is_static || !s->method->get_return_type
        || !s->method->get_num_params || !s->method->get_params || !s->method->get_function) return nullptr;
    const auto db = s->functions->get_tdb();
    if (!db) throw MetadataSdkError{};
    const auto m = s->tdb->find_method(db, owner, name);
    const auto t = s->tdb->find_type(db, returned), o = s->tdb->find_type(db, owner);
    const std::string_view lookup(name);
    if (!m || !t || !o || !s->method->get_name(m)
        || std::string_view(s->method->get_name(m)) != lookup.substr(0, lookup.find('('))
        || s->method->get_declaring_type(m) != o || s->method->is_static(m) != stat
        || s->method->get_return_type(m) != t || s->method->get_num_params(m) != parameters.size()
        || !s->method->get_function(m)) return nullptr;
    std::array<REFrameworkMethodParameter, 2> actual{};
    unsigned n = 0;
    if (parameters.size() > actual.size()) return nullptr;
    if (s->method->get_params(m, actual.data(), sizeof(actual), &n) != REFRAMEWORK_ERROR_NONE)
        throw MetadataSdkError{};
    if (n != parameters.size()) return nullptr;
    unsigned i = 0;
    for (auto p : parameters) if (actual[i++].t != s->tdb->find_type(db, p)) return nullptr;
    return m;
}

// These masks remove instruction rel32/RIP displacements only. Member offsets,
// opcode bytes and control flow remain exact; no game-version/RVA allowlist.
template<class Memory, class Image> bool holder_code(const Memory& m, const Image& image,
        Address at, std::string_view bytes) {
    const auto base = image.module();
    if (at < base || !image.range(at - base, bytes.size(), true)
        || !image.pages(base, at, bytes.size(), true) || !span(m, at, bytes.size(), 1)) return false;
    for (size_t i = 0; i < bytes.size();) {
        const auto byte = static_cast<uint8_t>(bytes[i]);
        const bool rip = i + 7 <= bytes.size() && byte == 0x48
            && static_cast<uint8_t>(bytes[i + 1]) == 0x8b && static_cast<uint8_t>(bytes[i + 2]) == 0x05;
        const bool call = i + 5 <= bytes.size() && byte == 0xe8;
        const auto fixed = rip ? 3U : 1U;
        for (unsigned j = 0; j < fixed; ++j)
            if (forefoot::value<uint8_t>(at + i + j) != static_cast<uint8_t>(bytes[i + j])) return false;
        if (rip || call) {
            const auto end = at + i + fixed + 4;
            const auto delta = forefoot::value<int32_t>(at + i + fixed);
            if ((delta < 0 && uint64_t(-int64_t(delta)) > end)
                || (delta > 0 && end > UINTPTR_MAX - unsigned(delta))) return false;
            const auto target = Address(intptr_t(end) + delta);
            if (target < base || !image.range(target - base, 1, call)
                || !image.pages(base, target, 1, call)) return false;
            i += fixed + 4;
        } else ++i;
    }
    return true;
}
struct Capabilities {
    bool holder{}, resident{}, uncertain{};
    // Set only for clean absence of metadata used exclusively by the extra proof.
    // A failed signature/layout/witness is not permission to bypass that proof.
    bool fallback_allowed{};
};
template<class Memory, class Image> Capabilities capabilities(const REFrameworkSDKData* s,
        const Memory& m, const Image& image) noexcept {
    Capabilities out;
    try {
        if (!image.read() || !s || !s->functions || !s->functions->get_tdb
            || !s->tdb || !s->tdb->find_type || !s->tdb->find_method || !s->type_definition
            || !s->managed_object || !s->method || !s->method->get_num_params
            || !s->method->get_params || !s->method->get_return_type || !s->method->is_static) return out;
        if (!s->type_definition->get_size || !s->type_definition->get_parent_type
            || !s->type_definition->get_vm_obj_type || !s->managed_object->get_size
            || !s->method->get_name || !s->method->get_declaring_type || !s->method->get_function) {
            out.fallback_allowed = true;
            return out;
        }
        const auto db = s->functions->get_tdb();
        if (!db) throw MetadataSdkError{};
        const auto object = s->tdb->find_type(db, "System.Object");
        const auto base = s->tdb->find_type(db, "via.ResourceHolder");
        if (!object || !base) {
            out.fallback_allowed = true;
            return out;
        }
        const auto get = method(s, "via.motion.JointConstraintsLayer", "get_JointConstraintsAsset",
            "via.motion.JointConstraintsResourceHolder", {});
        const auto set = method(s, "via.motion.JointConstraintsLayer", "set_JointConstraintsAsset",
            "System.Void", {"via.motion.JointConstraintsResourceHolder"});
        if (!get || !set) return out;
        const auto holder = s->tdb->find_type(db, "via.motion.JointConstraintsResourceHolder");
        if (!holder || object == base || base == holder || object == holder
            || s->type_definition->get_size(object) != 16 || s->type_definition->get_size(base) != 24
            || s->type_definition->get_size(holder) != 24
            || s->type_definition->get_parent_type(holder) != base
            || s->type_definition->get_parent_type(base) != object) return out;
        for (auto t : {object, base, holder})
            if (s->type_definition->get_vm_obj_type(t) != REFRAMEWORK_VM_OBJ_TYPE_OBJECT) return out;
        if (!holder_code(m, image, reinterpret_cast<Address>(s->method->get_function(get)), wmp_arm_witness::JointConstraints::get.bytes)
            || !holder_code(m, image, reinterpret_cast<Address>(s->method->get_function(set)), wmp_arm_witness::JointConstraints::set.bytes)) return out;
        out.holder = true;
        const auto outputs = method(s, "via.motion.JointConstraintsLayer", "get_OutputTargetCount", "System.Int32", {});
        out.resident = outputs && wmp_arm_certificate::semantic_host(m, image,
            reinterpret_cast<Address>(s->method->get_function(outputs)));
    } catch (...) {
        out.resident = false;
        out.uncertain = true;
        out.fallback_allowed = false;
    }
    return out;
}
} // namespace wmp_arm

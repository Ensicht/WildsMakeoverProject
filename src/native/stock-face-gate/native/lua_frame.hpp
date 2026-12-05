#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <limits>
#include <string>
#include <type_traits>
#include <utility>
extern "C" {
#include <lobject.h>
#include <lstate.h>
}

namespace hc_binding_frame {
constexpr std::int64_t magic = 0x48434231;
constexpr std::size_t argument_count = 9;
constexpr std::size_t max_path_bytes = 1024;
using Scalars = std::array<std::int64_t, 7>;

static_assert(sizeof(void*) == 8 && sizeof(lua_Integer) == 8 && std::is_signed_v<lua_Integer>);
static_assert(sizeof(Value) == 8 && sizeof(TValue) == 16 && sizeof(StackValue) == 16);
static_assert(std::is_standard_layout_v<lua_State> && std::is_standard_layout_v<CallInfo>
    && std::is_standard_layout_v<StackValue> && std::is_standard_layout_v<TString>);
static_assert(offsetof(StackValue, val) == 0 && offsetof(TValue, value_) == 0);
static_assert(offsetof(TValue, tt_) == sizeof(Value));
static_assert(offsetof(Value, i) == 0 && offsetof(Value, gc) == 0);
static_assert(offsetof(TString, tt) == offsetof(GCObject, tt));
static_assert(LUAI_MAXSHORTLEN <= std::numeric_limits<lu_byte>::max());

// Memory::range(address, byte_count, write) certifies accessibility, not lifetime.
// The caller owns the active, non-concurrent Lua C frame/VM lifetime throughout.
template<class Memory> class Frame {
    const Memory& memory;
    struct View {
        std::uintptr_t state{}, ci{}, begin{}, top{}, limit{}, stack{}, stack_last{};
        bool operator==(const View&) const = default;
    } saved;
    struct Slot {
        std::uint64_t value{};
        lu_byte tag{};
        bool operator==(const Slot&) const = default;
    } function_slot;
    Scalars values{};
    std::string copied_path;
    std::uintptr_t string_pointer{};
    lu_byte string_tag{};
    bool parsed{};

    static constexpr auto frame_bytes = (argument_count + 1) * sizeof(StackValue);
    static constexpr auto value_offset = offsetof(StackValue, val) + offsetof(TValue, value_);
    static constexpr auto tag_offset = offsetof(StackValue, val) + offsetof(TValue, tt_);
    using StringUnion = decltype(TString::u);
    static constexpr auto long_length_offset = offsetof(TString, u) + offsetof(StringUnion, lnglen);

    bool covers(std::uintptr_t p, std::size_t n, bool write = false) const {
        return p && n && p <= std::numeric_limits<std::uintptr_t>::max() - n && memory.range(p, n, write);
    }
    template<class T> static T load(std::uintptr_t p) {
        T value{};
        std::memcpy(&value, reinterpret_cast<const void*>(p), sizeof(value));
        return value;
    }
    static Slot slot(std::uintptr_t p) {
        return {load<std::uint64_t>(p + value_offset), load<lu_byte>(p + tag_offset)};
    }
    static std::uintptr_t argument(const View& v, std::size_t index) {
        return v.begin + (index + 1) * sizeof(StackValue);
    }
    void clear() noexcept {
        parsed = false;
        saved = {}; function_slot = {}; values.fill(0); copied_path.clear();
        string_pointer = 0; string_tag = 0;
    }
    bool view(std::uintptr_t state, View& out) const {
        if (state % alignof(lua_State) || !covers(state, sizeof(lua_State))) return false;
        out.state = state;
        out.ci = reinterpret_cast<std::uintptr_t>(load<CallInfo*>(state + offsetof(lua_State, ci)));
        out.top = reinterpret_cast<std::uintptr_t>(load<StkId>(state + offsetof(lua_State, top)));
        out.stack = reinterpret_cast<std::uintptr_t>(load<StkId>(state + offsetof(lua_State, stack)));
        out.stack_last = reinterpret_cast<std::uintptr_t>(load<StkId>(state + offsetof(lua_State, stack_last)));
        if (out.ci % alignof(CallInfo) || !covers(out.ci, sizeof(CallInfo))) return false;
        out.begin = reinterpret_cast<std::uintptr_t>(load<StkId>(out.ci + offsetof(CallInfo, func)));
        out.limit = reinterpret_cast<std::uintptr_t>(load<StkId>(out.ci + offsetof(CallInfo, top)));
        if (!out.stack || out.stack % alignof(StackValue) || out.stack > out.begin || out.begin > out.top
            || out.top - out.begin != frame_bytes || out.top > out.limit || out.limit > out.stack_last
            || (out.begin - out.stack) % sizeof(StackValue) || (out.top - out.stack) % sizeof(StackValue)
            || (out.limit - out.stack) % sizeof(StackValue) || (out.stack_last - out.stack) % sizeof(StackValue)
            || !covers(out.begin, frame_bytes)) return false;
        return covers(argument(out, 8) + value_offset, sizeof(lua_Integer), true);
    }
    bool string_bytes(std::uintptr_t p, lu_byte tag, std::size_t& length, std::uintptr_t& data) const {
        if ((tag != ctb(LUA_VSHRSTR) && tag != ctb(LUA_VLNGSTR))
            || p % alignof(TString) || !covers(p, offsetof(TString, contents))) return false;
        const auto actual = load<lu_byte>(p + offsetof(TString, tt));
        if (ctb(actual) != tag || (actual != LUA_VSHRSTR && actual != LUA_VLNGSTR)) return false;
        if (actual == LUA_VSHRSTR) {
            length = load<lu_byte>(p + offsetof(TString, shrlen));
            if (length > LUAI_MAXSHORTLEN) return false;
        } else length = load<std::size_t>(p + long_length_offset);
        if (length > max_path_bytes) return false;
        // Header coverage above proves this addition cannot wrap; length is bounded.
        data = p + offsetof(TString, contents);
        return covers(data, length + 1) && load<char>(data + length) == '\0';
    }
public:
    explicit Frame(const Memory& m) : memory(m) {}
    const Scalars& args() const noexcept { return values; }
    const std::string& path() const noexcept { return copied_path; }

    bool parse(lua_State* state) noexcept {
        clear();
        try {
            View captured;
            if (!view(reinterpret_cast<std::uintptr_t>(state), captured)) return false;
            const auto function = slot(captured.begin);
            Scalars scalars{};
            for (std::size_t i = 0; i < scalars.size(); ++i) {
                const auto p = argument(captured, i);
                if (slot(p).tag != LUA_VNUMINT) return false;
                scalars[i] = static_cast<std::int64_t>(load<lua_Integer>(p + value_offset));
                if (scalars[i] < 0) return false;
            }
            const auto reserved = argument(captured, 8);
            if (scalars[0] != magic || slot(reserved).tag != LUA_VNUMINT
                || load<lua_Integer>(reserved + value_offset) != 0) return false;
            const auto text = slot(argument(captured, 7));
            std::size_t length{};
            std::uintptr_t data{};
            if (!string_bytes(text.value, text.tag, length, data)) return false;
            std::string copy(reinterpret_cast<const char*>(data), length);
            saved = captured;
            function_slot = function;
            values = scalars;
            copied_path = std::move(copy);
            string_pointer = text.value;
            string_tag = text.tag;
            parsed = true;
            if (stable()) return true;
        } catch (...) {}
        clear();
        return false;
    }

    bool stable() const noexcept {
        try {
            View current;
            if (!parsed || !view(saved.state, current) || current != saved
                || slot(current.begin) != function_slot) return false;
            for (std::size_t i = 0; i < values.size(); ++i) {
                const auto p = argument(current, i);
                if (slot(p).tag != LUA_VNUMINT || load<lua_Integer>(p + value_offset) != values[i]) return false;
            }
            const auto reserved = argument(current, 8);
            if (slot(reserved).tag != LUA_VNUMINT || load<lua_Integer>(reserved + value_offset) != 0) return false;
            const auto text = slot(argument(current, 7));
            if (text.value != string_pointer || text.tag != string_tag) return false;
            std::size_t length{};
            std::uintptr_t data{};
            return string_bytes(string_pointer, string_tag, length, data) && length == copied_path.size()
                && std::memcmp(reinterpret_cast<const void*>(data), copied_path.data(), length) == 0;
        } catch (...) { return false; }
    }

    int finish(std::int64_t result) const noexcept {
        if (!stable()) return 0;
        try {
            const auto target = argument(saved, 8) + value_offset;
            if (!covers(target, sizeof(lua_Integer), true)) return 0;
            const auto value = static_cast<lua_Integer>(result);
            std::memcpy(reinterpret_cast<void*>(target), &value, sizeof(value));
            return 1; // Reserved payload only; its integer tag and Lua top are unchanged.
        } catch (...) { return 0; }
    }
};
} // namespace hc_binding_frame

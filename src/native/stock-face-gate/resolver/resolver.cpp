#include "resolver.hpp"

#include <Zydis/Zydis.h>
#include <algorithm>
#include <array>
#include <cstring>
#include <limits>
#include <map>
#include <string_view>
#include <vector>

namespace wmp::stock_face {
namespace {
constexpr std::size_t max_body = 16384, max_stub = 1024;
bool fits(Address p, std::size_t n) { return p && n && n <= UINT64_MAX - p; }
bool aligned(Address p) { return p && !(p & 7); }
void trace(Diagnostic* d, const char* stage, Address at, Address value) {
    if (d && d->events.size() < 512) d->events.push_back({stage, at, value});
}
template<class T> std::optional<T> reject(Diagnostic* d, const char* reason, Address at) {
    if (d) { d->reason = reason; d->at = at; }
    return {};
}
struct Ins {
    Address ip{};
    ZydisDecodedInstruction d{};
    ZydisDecodedOperand o[ZYDIS_MAX_OPERAND_COUNT]{};
};
bool reg(const ZydisDecodedOperand& o, ZydisRegister r) {
    return o.type == ZYDIS_OPERAND_TYPE_REGISTER && o.reg.value == r;
}
bool mem(const ZydisDecodedOperand& o, ZydisRegister r, std::int64_t disp) {
    return o.type == ZYDIS_OPERAND_TYPE_MEMORY && o.mem.base == r &&
        o.mem.index == ZYDIS_REGISTER_NONE && o.mem.disp.value == disp;
}
bool mov(const Ins& i) { return i.d.mnemonic == ZYDIS_MNEMONIC_MOV; }
bool imm(const ZydisDecodedOperand& o, std::uint64_t v) {
    return o.type == ZYDIS_OPERAND_TYPE_IMMEDIATE && o.imm.value.u == v;
}
std::optional<Address> absolute(const Ins& i, const ZydisDecodedOperand& o) {
    ZyanU64 p{};
    if (!ZYAN_SUCCESS(ZydisCalcAbsoluteAddress(&i.d, &o, i.ip, &p))) return {};
    return p;
}
} // namespace

struct Resolver::Impl {
    const Memory& m;
    Module mod;
    bool valid{};
    struct Section { Address begin{}, end{}; std::uint32_t flags{}; };
    struct Fn { Address begin{}, end{}, unwind{}; std::size_t owner{}; };
    std::vector<Section> sections;
    std::vector<Fn> functions;
    ZydisDecoder decoder{};
    struct ProofRange { Address begin{}; std::size_t size{}; bool code{}; };
    template<class T> struct Cached { T value; std::vector<ProofRange> ranges; };
    mutable std::map<Address, Cached<FaceEvidence>> face_cache;
    mutable std::map<Address, Cached<Dispatch>> dispatch_cache;
    mutable std::map<Address, Cached<std::uint32_t>> capture_cache;
    mutable std::map<Address, Cached<bool>> accessor_cache;

    template<class T> bool get(Address p, T& v) const {
        return fits(p, sizeof(v)) && m.range(p, sizeof(v), Access::read) &&
            m.read(p, std::as_writable_bytes(std::span(&v, 1)));
    }
    bool in_module(Address p, std::size_t n) const {
        return fits(p, n) && p >= mod.base && n <= mod.size && p - mod.base <= mod.size - n;
    }
    bool section(Address p, std::size_t n, bool code) const {
        if (!in_module(p, n) || m.module(p) != mod || m.module(p + n - 1) != mod) return false;
        return std::any_of(sections.begin(), sections.end(), [&](const Section& s) {
            const bool exec = (s.flags & 0x20000000) != 0;
            return p >= s.begin && p < s.end && n <= s.end - p &&
                (s.flags & 0x40000000) && !(s.flags & 0x80000000) && exec == code &&
                m.range(p, n, code ? Access::code : Access::constant);
        });
    }
    Impl(const Memory& memory, Module module) : m(memory), mod(module) {
        ZydisDecoderInit(&decoder, ZYDIS_MACHINE_MODE_LONG_64, ZYDIS_STACK_WIDTH_64);
        if (!fits(mod.base, mod.size) || mod.size < 4096 || mod.size > 64 * 1024 * 1024) return;
        std::uint16_t mz{}, machine{}, count{}, optSize{}, magic{};
        std::uint32_t peOff{}, sig{}, image{}, dirs{}, pdata{}, pdataSize{};
        if (!get(mod.base, mz) || mz != 0x5a4d || !get(mod.base + 0x3c, peOff) ||
            peOff > 4096 || !in_module(mod.base + peOff, 264)) return;
        const Address pe = mod.base + peOff, opt = pe + 24;
        if (!get(pe, sig) || sig != 0x4550 || !get(pe + 4, machine) || machine != 0x8664 ||
            !get(pe + 6, count) || !count || count > 96 || !get(pe + 20, optSize) ||
            optSize < 144 || optSize > 4096 || !get(opt, magic) || magic != 0x20b ||
            !get(opt + 56, image) || image != mod.size || !get(opt + 108, dirs) || dirs < 4 ||
            !get(opt + 136, pdata) || !get(opt + 140, pdataSize) || !pdataSize ||
            pdataSize % 12 || pdataSize / 12 > 65536) return;
        const Address table = opt + optSize;
        if (!in_module(table, static_cast<std::size_t>(count) * 40)) return;
        for (unsigned i = 0; i < count; ++i) {
            std::uint32_t size{}, rva{}, flags{};
            const auto p = table + i * 40;
            if (!get(p + 8, size) || !get(p + 12, rva) || !get(p + 36, flags) ||
                !size || !in_module(mod.base + rva, size)) return;
            sections.push_back({mod.base + rva, mod.base + rva + size, flags});
        }
        std::sort(sections.begin(), sections.end(), [](auto a, auto b) { return a.begin < b.begin; });
        for (std::size_t i = 1; i < sections.size(); ++i)
            if (sections[i - 1].end > sections[i].begin) return;
        if (!section(mod.base + pdata, pdataSize, false)) return;
        Address previous{};
        for (unsigned i = 0; i < pdataSize / 12; ++i) {
            std::uint32_t begin{}, end{}, unwind{};
            const auto p = mod.base + pdata + i * 12;
            if (!get(p, begin) || !get(p + 4, end) || !get(p + 8, unwind) || begin >= end ||
                mod.base + begin < previous || !section(mod.base + begin, end - begin, true) ||
                !section(mod.base + unwind, 4, false)) return;
            functions.push_back({mod.base + begin, mod.base + end, mod.base + unwind, functions.size()});
            previous = mod.base + end;
        }
        // MSVC shrink-wrapping splits one callback into multiple RUNTIME_FUNCTION
        // records. Follow only explicit UNW_FLAG_CHAININFO triples, not adjacency.
        const auto owner = [&](std::size_t index) -> std::optional<std::size_t> {
            for (unsigned depth = 0; depth < 32; ++depth) {
                const auto& f = functions[index];
                std::uint8_t header{}, codes{};
                if (!get(f.unwind, header) || !get(f.unwind + 2, codes) || (header & 7) != 1) return {};
                const auto flags = header >> 3;
                if (flags & ~7) return {};
                if (!(flags & 4)) return index;
                if (flags != 4) return {};
                const auto offset = 4u + ((static_cast<unsigned>(codes) + 1) & ~1u) * 2;
                if (!section(f.unwind, offset + 12, false)) return {};
                std::uint32_t begin{}, end{}, unwind{};
                if (!get(f.unwind + offset, begin) || !get(f.unwind + offset + 4, end) ||
                    !get(f.unwind + offset + 8, unwind)) return {};
                const auto parent = std::lower_bound(functions.begin(), functions.end(), mod.base + begin,
                    [](const auto& a, Address b) { return a.begin < b; });
                if (parent == functions.end() || parent->begin != mod.base + begin ||
                    parent->end != mod.base + end || parent->unwind != mod.base + unwind) return {};
                index = static_cast<std::size_t>(parent - functions.begin());
            }
            return {};
        };
        for (std::size_t k = 0; k < functions.size(); ++k)
            functions[k].owner = owner(k).value_or(std::numeric_limits<std::size_t>::max());
        valid = true;
    }
    std::optional<Fn> function(Address p) const {
        const auto it = std::lower_bound(functions.begin(), functions.end(), p,
            [](auto f, auto a) { return f.begin < a; });
        if (it == functions.end() || it->begin != p || it->end - p > max_body) return {};
        return *it;
    }
    std::optional<Ins> decode(Address p, Address end) const {
        if (p >= end) return {};
        std::array<std::byte, ZYDIS_MAX_INSTRUCTION_LENGTH> bytes{};
        const auto n = static_cast<std::size_t>(std::min<Address>(bytes.size(), end - p));
        if (!fits(p, n) || !m.range(p, n, Access::code) || !m.read(p, std::span(bytes).first(n))) return {};
        Ins i{};
        i.ip = p;
        if (!ZYAN_SUCCESS(ZydisDecoderDecodeFull(&decoder, bytes.data(), n, &i.d, i.o))) return {};
        return i;
    }
    std::vector<Ins> body(Address p) const {
        const auto f = function(p);
        if (!f) return {};
        const auto root = static_cast<std::size_t>(std::lower_bound(functions.begin(), functions.end(), p,
            [](const auto& a, Address b) { return a.begin < b; }) - functions.begin());
        if (f->owner != root) return {};
        std::vector<Ins> out;
        std::size_t bytes{}, ranges{};
        for (const auto& part : functions) {
            if (part.owner != root) continue;
            bytes += static_cast<std::size_t>(part.end - part.begin);
            if (++ranges > 64 || bytes > max_body) return {};
            auto ip = part.begin;
            while (ip < part.end) {
                const auto i = decode(ip, part.end);
                if (!i) return {};
                out.push_back(*i);
                ip += i->d.length;
            }
        }
        return out;
    }
    bool fresh(const std::vector<ProofRange>& ranges) const {
        return !ranges.empty() && std::all_of(ranges.begin(), ranges.end(), [&](const auto& r) {
            return section(r.begin, r.size, r.code);
        });
    }
    std::vector<ProofRange> body_ranges(Address p) const {
        const auto it = std::lower_bound(functions.begin(), functions.end(), p,
            [](const auto& a, Address b) { return a.begin < b; });
        if (it == functions.end() || it->begin != p) return {};
        const auto root = static_cast<std::size_t>(it - functions.begin());
        if (it->owner != root) return {};
        std::vector<ProofRange> ranges;
        for (const auto& part : functions) if (part.owner == root)
            ranges.push_back({part.begin, static_cast<std::size_t>(part.end - part.begin), true});
        return ranges;
    }
    bool name(Address p, std::string_view s) const {
        std::array<char, 64> text{};
        return s.size() < text.size() && section(p, s.size() + 1, false) &&
            m.read(p, std::as_writable_bytes(std::span(text)).first(s.size() + 1)) &&
            std::string_view(text.data(), s.size()) == s && text[s.size()] == 0;
    }
    FaceEvidence evidence(Address p) const {
        if (!valid) return {};
        if (const auto it = face_cache.find(p); it != face_cache.end())
            return fresh(it->second.ranges) ? it->second.value : FaceEvidence{};
        const auto code = body(p);
        if (code.empty()) return {};
        constexpr std::array<std::string_view, 14> names{
            "get_GameObject", "get_Transform", "get_Joints", "get_Name", "getJointByName",
            "get_LocalPosition", "get_BaseLocalPosition", "set_LocalPosition",
            "get_LocalRotation", "get_BaseLocalRotation", "set_LocalRotation",
            "get_LocalScale", "get_BaseLocalScale", "set_LocalScale"};
        std::array<bool, names.size()> found{};
        unsigned adds{}, subs{};
        bool backedge{};
        auto ranges = body_ranges(p);
        for (const auto& i : code) {
            adds += i.d.mnemonic == ZYDIS_MNEMONIC_ADDPS;
            subs += i.d.mnemonic == ZYDIS_MNEMONIC_SUBPS;
            if (i.d.meta.category == ZYDIS_CATEGORY_COND_BR) {
                const auto t = absolute(i, i.o[0]);
                backedge |= t && *t >= p && *t < i.ip;
            }
            if (i.d.mnemonic != ZYDIS_MNEMONIC_LEA || i.d.operand_count_visible != 2 ||
                !mem(i.o[1], ZYDIS_REGISTER_RIP, i.o[1].mem.disp.value)) continue;
            const auto target = absolute(i, i.o[1]);
            if (!target) continue;
            for (std::size_t k = 0; k < names.size(); ++k)
                if (!found[k] && name(*target, names[k])) {
                    found[k] = true;
                    ranges.push_back({*target, names[k].size() + 1, false});
                }
        }
        unsigned mask{};
        for (unsigned k = 0; k < found.size(); ++k) if (found[k]) mask |= 1u << k;
        const FaceEvidence result{mask, adds, subs, backedge, true};
        if (mask == 0x3fff && adds >= 3 && subs >= 3 && backedge && fresh(ranges))
            face_cache.emplace(p, Cached<FaceEvidence>{result, std::move(ranges)});
        return result;
    }
    bool face(Address p) const {
        const auto e = evidence(p);
        return e.decoded && e.method_mask == 0x3fff && e.backedge && e.adds >= 3 && e.subs >= 3;
    }
    std::optional<Dispatch> dispatch(Address p) const {
        if (!valid) return {};
        if (const auto it = dispatch_cache.find(p); it != dispatch_cache.end())
            return fresh(it->second.ranges) ? std::optional(it->second.value) : std::nullopt;
        const auto c = body(p);
        // The admitted dispatcher shape proves entry alias, null-test, argc,
        // functor load, forwarding-wrapper argument and virtual DoCall(+16).
        std::optional<Dispatch> result;
        for (std::size_t j = 0; j + 5 < c.size(); ++j) {
            const auto& load = c[j];
            if (!mov(load) || !reg(load.o[0], ZYDIS_REGISTER_RCX) ||
                load.o[1].type != ZYDIS_OPERAND_TYPE_MEMORY || load.o[1].size != 64 ||
                load.o[1].mem.index != ZYDIS_REGISTER_NONE) continue;
            const auto alias = load.o[1].mem.base;
            const auto field = load.o[1].mem.disp.value;
            if (field < 8 || field > 512 || field % 8 ||
                c[j+1].d.mnemonic != ZYDIS_MNEMONIC_TEST || !reg(c[j+1].o[0], ZYDIS_REGISTER_RCX) ||
                !reg(c[j+1].o[1], ZYDIS_REGISTER_RCX) || c[j+2].d.mnemonic != ZYDIS_MNEMONIC_JZ ||
                !mov(c[j+3]) || !reg(c[j+3].o[0], ZYDIS_REGISTER_RAX) ||
                !mem(c[j+3].o[1], ZYDIS_REGISTER_RCX, 0) ||
                c[j+4].d.mnemonic != ZYDIS_MNEMONIC_LEA || !reg(c[j+4].o[0], ZYDIS_REGISTER_RDX) ||
                c[j+4].o[1].mem.base != ZYDIS_REGISTER_RSP ||
                c[j+5].d.mnemonic != ZYDIS_MNEMONIC_CALL || !mem(c[j+5].o[0], ZYDIS_REGISTER_RAX, 16)) continue;
            bool contiguous = true;
            for (std::size_t k = j; k < j + 5; ++k) contiguous &= c[k].ip + c[k].d.length == c[k+1].ip;
            if (!contiguous) continue;
            bool saved{}, guarded{}, wrapper{};
            std::optional<std::uint32_t> argc;
            for (std::size_t k = 0; k < j; ++k) {
                const auto& x = c[k];
                for (unsigned z = 0; z < x.d.operand_count; ++z)
                    if (reg(x.o[z], alias) && (x.o[z].actions & ZYDIS_OPERAND_ACTION_MASK_WRITE))
                        saved = mov(x) && reg(x.o[0], alias) && reg(x.o[1], ZYDIS_REGISTER_RCX);
                guarded |= x.d.mnemonic == ZYDIS_MNEMONIC_CMP &&
                    mem(x.o[0], ZYDIS_REGISTER_RCX, field) && imm(x.o[1], 0);
                if (mov(x) && reg(x.o[0], ZYDIS_REGISTER_EAX) &&
                    x.o[1].type == ZYDIS_OPERAND_TYPE_MEMORY && x.o[1].size == 32 &&
                    x.o[1].mem.base == ZYDIS_REGISTER_RCX &&
                    x.o[1].mem.index == ZYDIS_REGISTER_NONE && k + 1 < j &&
                    c[k+1].d.mnemonic == ZYDIS_MNEMONIC_INC && reg(c[k+1].o[0], ZYDIS_REGISTER_EAX)) {
                    const auto d = x.o[1].mem.disp.value;
                    if (d >= 8 && d <= 512 && d % 4 == 0) argc = static_cast<std::uint32_t>(d);
                }
                if (k + 2 < j && mov(x) && x.o[0].type == ZYDIS_OPERAND_TYPE_MEMORY &&
                    x.o[0].mem.base == ZYDIS_REGISTER_RSP &&
                    c[k+1].d.mnemonic == ZYDIS_MNEMONIC_LEA && reg(c[k+1].o[0], ZYDIS_REGISTER_RAX) &&
                    mem(c[k+1].o[1], ZYDIS_REGISTER_RSP, x.o[0].mem.disp.value) &&
                    mov(c[k+2]) && mem(c[k+2].o[0], ZYDIS_REGISTER_RSP, c[j+4].o[1].mem.disp.value) &&
                    reg(c[k+2].o[1], ZYDIS_REGISTER_RAX)) wrapper = true;
            }
            if (saved && guarded && wrapper && argc) {
                if (result) return {};
                result = Dispatch{static_cast<std::uint32_t>(field), *argc};
            }
        }
        if (result) {
            auto ranges = body_ranges(p);
            if (fresh(ranges)) dispatch_cache.emplace(p, Cached<Dispatch>{*result, std::move(ranges)});
        }
        return result;
    }
    std::optional<std::uint32_t> capture(Address p) const {
        if (!valid || !section(p, 1, true)) return {};
        if (const auto it = capture_cache.find(p); it != capture_cache.end())
            return fresh(it->second.ranges) ? std::optional(it->second.value) : std::nullopt;
        const auto begin = p;
        // Symbolic execution of a small straight-line leaf. DoCall receives
        // (this, union_args**); the tail target must be [this+8], RCX=*RDX.
        enum Value { unknown, self, argref, arg, fn };
        std::array<Value, ZYDIS_REGISTER_MAX_VALUE + 1> regs{};
        regs[ZYDIS_REGISTER_RCX] = self;
        regs[ZYDIS_REGISTER_RDX] = argref;
        for (unsigned k = 0; k < 12; ++k) {
            const auto x = decode(p, p + 15);
            if (!x || !section(p, x->d.length, true)) return {};
            const auto& i = *x;
            auto value = [&](const ZydisDecodedOperand& o) -> Value {
                if (o.type == ZYDIS_OPERAND_TYPE_REGISTER) return regs[o.reg.value];
                if (o.type != ZYDIS_OPERAND_TYPE_MEMORY || o.mem.index != ZYDIS_REGISTER_NONE || o.size != 64)
                    return unknown;
                if (regs[o.mem.base] == self && o.mem.disp.value == 8) return fn;
                if (regs[o.mem.base] == argref && o.mem.disp.value == 0) return arg;
                return unknown;
            };
            if (i.d.mnemonic == ZYDIS_MNEMONIC_JMP) {
                if (value(i.o[0]) == fn && regs[ZYDIS_REGISTER_RCX] == arg) {
                    std::vector<ProofRange> ranges{{begin, static_cast<std::size_t>(p + i.d.length - begin), true}};
                    if (fresh(ranges)) capture_cache.emplace(begin, Cached<std::uint32_t>{8, std::move(ranges)});
                    return 8;
                }
                return {};
            }
            if (i.d.mnemonic != ZYDIS_MNEMONIC_NOP) {
                if (!mov(i) || i.o[0].type != ZYDIS_OPERAND_TYPE_REGISTER || i.o[0].size != 64) return {};
                const auto dst = i.o[0].reg.value;
                if (dst != ZYDIS_REGISTER_RAX && dst != ZYDIS_REGISTER_RCX && dst != ZYDIS_REGISTER_RDX &&
                    dst != ZYDIS_REGISTER_R8 && dst != ZYDIS_REGISTER_R9 && dst != ZYDIS_REGISTER_R10 &&
                    dst != ZYDIS_REGISTER_R11) return {};
                const auto v = value(i.o[1]);
                if (v == unknown) return {};
                regs[i.o[0].reg.value] = v;
            }
            p += i.d.length;
        }
        return {};
    }
    bool accessor(Address p) const {
        if (const auto it = accessor_cache.find(p); it != accessor_cache.end())
            return fresh(it->second.ranges);
        if (!section(p, 5, true)) return false;
        const auto a = decode(p, p + 15);
        if (!a || !mov(*a) || !reg(a->o[0], ZYDIS_REGISTER_RAX) ||
            !mem(a->o[1], ZYDIS_REGISTER_RCX, 16)) return false;
        const auto b = decode(p + a->d.length, p + 16);
        const bool validAccessor = b && b->d.mnemonic == ZYDIS_MNEMONIC_RET;
        if (validAccessor) {
            std::vector<ProofRange> ranges{{p, static_cast<std::size_t>(a->d.length + b->d.length), true}};
            if (fresh(ranges)) accessor_cache.emplace(p, Cached<bool>{true, std::move(ranges)});
        }
        return validAccessor;
    }
    struct Thunk { Address entry{}, pre{}, post{}; std::size_t bytes{}; };
    std::optional<Thunk> thunk(Address p, Diagnostic* diagnostic = nullptr) const {
        if (!fits(p, max_stub) || m.module(p)) return reject<Thunk>(diagnostic, "jit.not_private_or_overflow", p);
        const auto begin = p;
        std::vector<std::pair<Address, Address>> calls;
        std::vector<Address> boundaries, branches;
        std::array<Address, ZYDIS_REGISTER_MAX_VALUE + 1> values{};
        std::array<bool, ZYDIS_REGISTER_MAX_VALUE + 1> originalTargets{};
        unsigned entryImmediates{};
        Address postSetup{}, originalEnd{};
        for (unsigned n = 0; n < 256 && p - begin < max_stub; ++n) {
            const auto x = decode(p, begin + max_stub);
            if (!x) return reject<Thunk>(diagnostic, "jit.decode_or_code_range", p);
            const auto& i = *x;
            trace(diagnostic, "jit.instruction", p, i.d.mnemonic);
            boundaries.push_back(p);
            if (i.d.mnemonic == ZYDIS_MNEMONIC_RET) {
                if (calls.size() != 3 || entryImmediates != 3 || !aligned(calls[0].first) ||
                    calls[0].first != calls[1].first || calls[1].first != calls[2].first ||
                    !accessor(calls[1].second) || !originalEnd || branches.size() > 1) {
                    trace(diagnostic, "jit.entry_immediate_count", p, entryImmediates);
                    trace(diagnostic, "jit.entry_call_count", p, calls.size());
                    trace(diagnostic, "jit.original_call_end", p, originalEnd);
                    trace(diagnostic, "jit.branch_count", p, branches.size());
                    if (calls.size() > 1) trace(diagnostic, "jit.accessor_valid", calls[1].second, accessor(calls[1].second));
                    return reject<Thunk>(diagnostic, "jit.ret_shape", p);
                }
                for (auto target : branches)
                    if (target < originalEnd || target > postSetup ||
                        !std::binary_search(boundaries.begin(), boundaries.end(), target))
                        return reject<Thunk>(diagnostic, "jit.branch_boundary_or_post_bypass", target);
                Address stub{};
                if (!get(calls[0].first, stub) || stub != begin) {
                    trace(diagnostic, "entry.first_value", calls[0].first, stub);
                    return reject<Thunk>(diagnostic, "entry.first_not_actual_stub", calls[0].first);
                }
                return Thunk{calls[0].first, calls[0].second, calls[2].second,
                    static_cast<std::size_t>(p + i.d.length - begin)};
            }
            if (i.d.mnemonic == ZYDIS_MNEMONIC_CALL) {
                bool accessorReturn{};
                std::optional<Address> target;
                if (i.o[0].type == ZYDIS_OPERAND_TYPE_IMMEDIATE) target = absolute(i, i.o[0]);
                else if (i.o[0].type == ZYDIS_OPERAND_TYPE_REGISTER) target = values[i.o[0].reg.value];
                else if (i.o[0].type == ZYDIS_OPERAND_TYPE_MEMORY && i.o[0].mem.base == ZYDIS_REGISTER_RIP) {
                    const auto literal = absolute(i, i.o[0]);
                    if (literal) trace(diagnostic, "jit.call_literal", p, *literal);
                    Address v{};
                    if (literal && *literal >= begin && *literal < begin + max_stub && get(*literal, v)) target = v;
                }
                const auto e = values[ZYDIS_REGISTER_RCX];
                trace(diagnostic, "jit.call_entry_rcx", p, e);
                trace(diagnostic, "jit.call_target", p, target.value_or(0));
                if (e) {
                    if (!target || !section(*target, 1, true)) return reject<Thunk>(diagnostic, "jit.entry_call_not_module_code", p);
                    if (calls.size() == 2 && !originalEnd) return reject<Thunk>(diagnostic, "jit.post_before_original_call", p);
                    calls.emplace_back(e, *target);
                    accessorReturn = calls.size() == 2 && accessor(*target);
                } else {
                    const bool proven = i.o[0].type == ZYDIS_OPERAND_TYPE_REGISTER &&
                        i.o[0].size == 64 && originalTargets[i.o[0].reg.value];
                    if (calls.size() != 2 || !proven || originalEnd) {
                        trace(diagnostic, "jit.entry_call_count", p, calls.size());
                        trace(diagnostic, "jit.original_target_proven", p, proven);
                        return reject<Thunk>(diagnostic, "jit.unknown_nonentry_call", p);
                    }
                    originalEnd = p + i.d.length;
                }
                // Volatile values cannot be carried across a native call.
                for (auto r : {ZYDIS_REGISTER_RAX, ZYDIS_REGISTER_RCX, ZYDIS_REGISTER_RDX,
                    ZYDIS_REGISTER_R8, ZYDIS_REGISTER_R9, ZYDIS_REGISTER_R10, ZYDIS_REGISTER_R11}) {
                    values[r] = 0; originalTargets[r] = false;
                }
                // Only the validated original accessor creates this symbolic
                // value. It may move to another GP register before invocation.
                originalTargets[ZYDIS_REGISTER_RAX] = accessorReturn;
            } else if (mov(i) && i.o[0].type == ZYDIS_OPERAND_TYPE_REGISTER && i.o[0].size == 64) {
                Address v{};
                bool originalTarget{};
                if (i.o[1].type == ZYDIS_OPERAND_TYPE_IMMEDIATE && i.o[1].size == 64) {
                    v = i.o[1].imm.value.u;
                    trace(diagnostic, "jit.mov64_immediate", p, v);
                    if (reg(i.o[0], ZYDIS_REGISTER_RCX)) {
                        ++entryImmediates;
                        if (entryImmediates == 3) postSetup = p;
                    }
                } else if (i.o[1].type == ZYDIS_OPERAND_TYPE_REGISTER && i.o[1].size == 64) {
                    v = values[i.o[1].reg.value];
                    originalTarget = originalTargets[i.o[1].reg.value];
                }
                values[i.o[0].reg.value] = v;
                originalTargets[i.o[0].reg.value] = originalTarget;
            } else {
                for (unsigned k = 0; k < i.d.operand_count; ++k)
                    if (i.o[k].type == ZYDIS_OPERAND_TYPE_REGISTER && (i.o[k].actions & ZYDIS_OPERAND_ACTION_MASK_WRITE)) {
                        const auto r = ZydisRegisterGetLargestEnclosing(ZYDIS_MACHINE_MODE_LONG_64, i.o[k].reg.value);
                        values[r] = 0;
                        originalTargets[r] = false;
                    }
            }
            if (i.d.mnemonic == ZYDIS_MNEMONIC_INT3 || i.d.mnemonic == ZYDIS_MNEMONIC_JMP)
                return reject<Thunk>(diagnostic, "jit.unconditional_jump_or_int3", p);
            // A pre-result branch may skip only the original, never the post.
            if (i.d.meta.category == ZYDIS_CATEGORY_COND_BR) {
                const auto t = absolute(i, i.o[0]);
                if (t) trace(diagnostic, "jit.branch_target", p, *t);
                if (!t || *t <= p || *t >= begin + max_stub || calls.size() != 1)
                    return reject<Thunk>(diagnostic, "jit.branch_outside_pre_original_window", p);
                branches.push_back(*t);
            }
            p += i.d.length;
        }
        return reject<Thunk>(diagnostic, "jit.bound_exhausted_without_ret", p);
    }
    std::optional<Slot> discover(Address receiver, Address expected, Address original, Diagnostic* diagnostic = nullptr) const {
        if (!valid || !aligned(receiver)) return reject<Slot>(diagnostic, "receiver.invalid_or_module_unsupported", receiver);
        Address vt{}, stub{};
        if (!get(receiver, vt) || !aligned(vt) || !fits(vt, 28 * 8)) return reject<Slot>(diagnostic, "receiver.vptr_read_or_alignment", receiver);
        trace(diagnostic, "receiver.vptr", receiver, vt);
        if (!get(vt + 27 * 8, stub)) return reject<Slot>(diagnostic, "receiver.slot27_read", vt + 27 * 8);
        trace(diagnostic, "receiver.slot27", vt + 27 * 8, stub);
        const auto t = thunk(stub, diagnostic);
        if (!t) return {};
        trace(diagnostic, "jit.entry", stub, t->entry);
        trace(diagnostic, "jit.pre", stub, t->pre);
        trace(diagnostic, "jit.post", stub, t->post);
        if (!m.range(t->entry, 8, Access::data)) return reject<Slot>(diagnostic, "entry.not_writable_nonexec", t->entry);
        const auto pre = dispatch(t->pre), post = dispatch(t->post);
        if (!pre) return reject<Slot>(diagnostic, "dispatcher.pre_shape_or_missing_bytes", t->pre);
        if (!post) return reject<Slot>(diagnostic, "dispatcher.post_shape_or_missing_bytes", t->post);
        trace(diagnostic, "dispatcher.pre_field", t->pre, pre->field);
        trace(diagnostic, "dispatcher.post_field", t->post, post->field);
        trace(diagnostic, "dispatcher.argc_field", t->post, post->argc);
        if (pre->field >= post->field || pre->argc != post->argc) return reject<Slot>(diagnostic, "dispatcher.inconsistent_layout", t->post);
        Address preFn{}, functor{};
        std::uint32_t argc{};
        if (!fits(t->entry, 520) || !get(t->entry + pre->field, preFn) || preFn ||
            !get(t->entry + post->argc, argc) || argc != 1 ||
            !get(t->entry + post->field, functor) || !aligned(functor) ||
            !m.range(functor, 16, Access::data)) {
            trace(diagnostic, "entry.pre_value", t->entry + pre->field, preFn);
            trace(diagnostic, "entry.argc_value", t->entry + post->argc, argc);
            trace(diagnostic, "entry.functor", t->entry + post->field, functor);
            return reject<Slot>(diagnostic, "entry.pre_argc_or_functor_data", t->entry);
        }
        trace(diagnostic, "entry.functor", t->entry + post->field, functor);
        Address fvt{}, doCall{}, cb{};
        if (!get(functor, fvt) || !aligned(fvt) || !section(fvt, 6 * 8, false)) return reject<Slot>(diagnostic, "functor.vtable_not_immutable_module_data", functor);
        trace(diagnostic, "functor.vtable", functor, fvt);
        for (unsigned k = 0; k < 6; ++k) {
            Address fp{};
            if (!get(fvt + k * 8, fp) || !section(fp, 1, true)) return reject<Slot>(diagnostic, "functor.vtable_method_not_module_code", fvt + k * 8);
        }
        if (!get(fvt + 16, doCall)) return reject<Slot>(diagnostic, "functor.docall_read", fvt + 16);
        trace(diagnostic, "functor.docall", fvt + 16, doCall);
        const auto offset = capture(doCall);
        if (!offset) return reject<Slot>(diagnostic, "functor.docall_pointer_abi_or_missing_bytes", doCall);
        if (!get(functor + *offset, cb)) return reject<Slot>(diagnostic, "functor.capture_read", functor + *offset);
        trace(diagnostic, "functor.capture", functor + *offset, cb);
        if (expected ? cb != expected : !face(cb)) {
            if (diagnostic) {
                const auto e = evidence(cb);
                trace(diagnostic, "face.method_mask", cb, e.method_mask);
                trace(diagnostic, "face.adds", cb, e.adds);
                trace(diagnostic, "face.subs", cb, e.subs);
                trace(diagnostic, "face.backedge", cb, e.backedge);
            }
            return reject<Slot>(diagnostic, "functor.callback_not_expected_stock_face", cb);
        }
        if (original && !face(original)) return reject<Slot>(diagnostic, "functor.saved_original_no_longer_stock_face", original);
        // Read again at the end. This detects ordinary control races, not ABA or
        // deallocation; parent must serialize bind/destruction and retain owners.
        Address now{}, nowStub{}, nowEntry{}, nowFunctor{}, nowVt{}, nowCb{};
        if (!get(receiver, now) || now != vt || !get(vt + 27 * 8, nowStub) || nowStub != stub ||
            !get(t->entry, nowEntry) || nowEntry != stub ||
            !get(t->entry + post->field, nowFunctor) || nowFunctor != functor ||
            !get(functor, nowVt) || nowVt != fvt || !get(functor + *offset, nowCb) || nowCb != cb)
            return reject<Slot>(diagnostic, "snapshot.final_identity_changed", receiver);
        if (diagnostic) { diagnostic->reason = "supported"; diagnostic->at = receiver; }
        return Slot{receiver, functor + *offset, original ? original : cb, t->entry, stub};
    }
};

Resolver::Resolver(const Memory& m, Module mod) : impl_(std::make_unique<Impl>(m, mod)) {}
Resolver::~Resolver() = default;
bool Resolver::supported() const noexcept { return impl_->valid; }
std::optional<Slot> Resolver::discover(Address receiver) const { return impl_->discover(receiver, 0, 0); }
Diagnostic Resolver::diagnose(Address receiver) const {
    Diagnostic result;
    result.slot = impl_->discover(receiver, 0, 0, &result);
    return result;
}
bool Resolver::revalidate(const Slot& s, Address expected) const {
    if (!expected || !s.original) return false;
    const auto fresh = impl_->discover(s.receiver, expected, s.original);
    return fresh && *fresh == s;
}
bool Resolver::face_body(Address p) const { return impl_->face(p); }
Resolver::FaceEvidence Resolver::face_evidence(Address p) const { return impl_->evidence(p); }
std::optional<Resolver::Dispatch> Resolver::dispatcher(Address p) const { return impl_->dispatch(p); }
std::optional<std::uint32_t> Resolver::function_pointer_capture(Address p) const { return impl_->capture(p); }
} // namespace wmp::stock_face

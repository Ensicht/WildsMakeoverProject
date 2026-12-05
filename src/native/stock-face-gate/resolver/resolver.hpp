#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <span>
#include <vector>

namespace wmp::stock_face {
using Address = std::uint64_t;
struct Module {
    Address base{};
    std::uint32_t size{};
    bool operator==(const Module&) const = default;
};
enum class Access { read, data, code, constant };

// Implementations must reject overflow, partial/guard/uncommitted ranges and
// catch read faults. No direct process dereferences are performed by Resolver.
// data = readable+writable+non-executable; constant = readable+non-writable+non-executable.
// code = readable+executable (JIT pages may also be writable). PE code must also
// belong to a non-writable executable section in the selected module.
struct Memory {
    virtual ~Memory() = default;
    virtual bool read(Address, std::span<std::byte>) const noexcept = 0;
    virtual bool range(Address, std::size_t, Access) const noexcept = 0;
    virtual std::optional<Module> module(Address) const noexcept = 0;
};

struct Slot {
    Address receiver{}, capture_address{}, original{};
    Address entry{}, thunk{};
    bool operator==(const Slot&) const = default;
};
struct DiagnosticEvent { const char* stage{}; Address address{}, value{}; };
struct Diagnostic {
    std::optional<Slot> slot;
    const char* reason{"not_run"};
    Address at{};
    std::vector<DiagnosticEvent> events;
};

// Construct once on the control path with the parent's explicitly selected
// original BoneSystem module, not a module inferred from an arbitrary callback.
class Resolver {
public:
    Resolver(const Memory&, Module);
    ~Resolver();
    Resolver(const Resolver&) = delete;
    Resolver& operator=(const Resolver&) = delete;
    bool supported() const noexcept;
    std::optional<Slot> discover(Address receiver) const;
    // Optional offline/control diagnostic. Uses the SAME acceptance predicates;
    // captures at most 512 events. Never run this in the gate/copy hot path.
    Diagnostic diagnose(Address receiver) const;
    // Control/lifecycle only, never from the copy/gate hot path. expected may
    // be the saved original or parent's gate. Ownership still needs CAS.
    bool revalidate(const Slot&, Address expectedCallback) const;

    // Read-only evidence helpers, also used by the bounded offline disk test.
    struct FaceEvidence { unsigned method_mask{}, adds{}, subs{}; bool backedge{}, decoded{}; };
    FaceEvidence face_evidence(Address) const;
    bool face_body(Address) const;
    struct Dispatch { std::uint32_t field{}, argc{}; };
    std::optional<Dispatch> dispatcher(Address) const;
    std::optional<std::uint32_t> function_pointer_capture(Address doCall) const;
private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
} // namespace wmp::stock_face

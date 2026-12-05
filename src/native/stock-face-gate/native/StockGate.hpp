#pragma once
#include <cstddef>
#include <cstdint>
#include <map>
#include <mutex>
#include <vector>

namespace wmp::stock_face {
using Address = std::uintptr_t;
using Callback = void (*)(void*);
struct Capture {
    Address receiver{}, location{}, original{};
    Address entry{}, thunk{};
    bool operator==(const Capture&) const = default;
};
enum class Result : int { unavailable = 0, ok = 1, invalid = -1, conflict = -2, capacity = -3 };
struct Decision { Callback original{}; bool allow{true}; };
struct Stats {
    std::uint64_t intercepted{}, forwarded{}, culled{}, conflicts{}, restored{}, forgotten{};
    std::size_t records{};
};

// Access owns fresh, control-time callback-slot proof and atomic data writes.
// No actor, pose, method or foreign container is retained by this policy.
template<class Access> class Gate {
    struct Record { Capture capture; std::uint64_t life{}; bool allowed{}; };
    Access& access_;
    Address callback_{};
    Callback fallback_{};
    std::map<Address, Record> records_;
    mutable std::mutex mutex_;
    Stats stats_;
    static constexpr std::size_t capacity = 512;
    static void increment(std::uint64_t& value) {
        if (value != UINT64_MAX) ++value;
    }
    bool restore(const Record& record) {
        if (access_.current(record.capture, record.capture.original)) return true;
        if (!access_.current(record.capture, callback_)
            || !access_.exchange(record.capture, callback_, record.capture.original)) {
            increment(stats_.conflicts); return false;
        }
        increment(stats_.restored); return true;
    }
public:
    Gate(Access& access, Callback callback) : access_(access),
        callback_(reinterpret_cast<Address>(callback)) {}
    Gate(const Gate&) = delete;
    Gate& operator=(const Gate&) = delete;

    Result attach(const Capture& capture, std::uint64_t life, bool allowed) {
        if (!capture.receiver || !capture.location || !capture.original || !life
            || !callback_ || capture.original == callback_) return Result::invalid;
        std::lock_guard lock(mutex_);
        const auto original = reinterpret_cast<Callback>(capture.original);
        if (fallback_ && fallback_ != original) return Result::conflict;
        const auto found = records_.find(capture.receiver);
        if (found != records_.end()) {
            auto& record = found->second;
            if (record.capture != capture || record.life != life
                || !access_.current(capture, callback_)) {
                increment(stats_.conflicts); return Result::conflict;
            }
            record.allowed = allowed; return Result::ok;
        }
        if (records_.size() == capacity) return Result::capacity;
        if (!access_.current(capture, capture.original)) return Result::conflict;
        // Publish policy before its pointer becomes callable. On a lost CAS,
        // remove only our new record; never overwrite a competing owner.
        records_.emplace(capture.receiver, Record{capture, life, allowed});
        if (!access_.exchange(capture, capture.original, callback_)) {
            records_.erase(capture.receiver);
            increment(stats_.conflicts); return Result::conflict;
        }
        fallback_ = original;
        return Result::ok;
    }
    Result allow(Address receiver, std::uint64_t life, bool allowed) {
        std::lock_guard lock(mutex_);
        const auto found = records_.find(receiver);
        if (found == records_.end() || found->second.life != life) return Result::invalid;
        // Permission updates touch our scalar state only. The registry owns
        // receiver retirement; foreign capture proof is needed for CAS, not
        // every distance refresh.
        found->second.allowed = allowed; return Result::ok;
    }
    Result detach(Address receiver, std::uint64_t life) {
        std::lock_guard lock(mutex_);
        const auto found = records_.find(receiver);
        if (found == records_.end()) return Result::ok;
        if (found->second.life != life) return Result::invalid;
        if (!restore(found->second)) {
            // Keep an unreachable/foreign capture untouched. Any already-entered
            // callback must pass through the original rather than freeze poses.
            found->second.allowed = true; return Result::conflict;
        }
        records_.erase(found); return Result::ok;
    }
    Result forget_retired(Address receiver, std::uint64_t life) {
        std::lock_guard lock(mutex_);
        const auto found = records_.find(receiver);
        if (found == records_.end()) return Result::ok;
        if (found->second.life != life) return Result::invalid;
        // A retired receiver cannot be revalidated or written. A late native
        // invocation still has the pinned original callback through fallback_.
        records_.erase(found);
        increment(stats_.forgotten);
        return Result::ok;
    }
    Result close() {
        std::lock_guard lock(mutex_);
        bool complete = true;
        for (auto it = records_.begin(); it != records_.end();) {
            if (restore(it->second)) it = records_.erase(it);
            else { it->second.allowed = true; ++it; complete = false; }
        }
        return complete ? Result::ok : Result::conflict;
    }
    void end_epoch() {
        close();
        std::lock_guard lock(mutex_);
        // The framework is destroying all script states/hooks. Drop obsolete
        // scalar identities even if the dependency already destroyed a capture.
        // An already-entered callback still has the native fallback, not a Lua VM.
        for (std::size_t i = 0; i < records_.size(); ++i) increment(stats_.forgotten);
        records_.clear();
    }
    Decision decide(Address receiver) {
        std::lock_guard lock(mutex_);
        increment(stats_.intercepted);
        const auto found = records_.find(receiver);
        if (found == records_.end()) {
            increment(stats_.forwarded); return {fallback_, true};
        }
        const auto& record = found->second;
        increment(record.allowed ? stats_.forwarded : stats_.culled);
        return {reinterpret_cast<Callback>(record.capture.original), record.allowed};
    }
    Stats snapshot() const {
        std::lock_guard lock(mutex_);
        auto result = stats_; result.records = records_.size(); return result;
    }
};
}

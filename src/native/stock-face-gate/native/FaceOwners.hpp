#pragma once
#include <algorithm>
#include <compare>
#include <cstdint>
#include <limits>
#include <mutex>
#include <span>
#include <vector>

namespace wmp::stock_face {
struct FaceIdentity {
    std::uint64_t source{}, mesh{};
    auto operator<=>(const FaceIdentity&) const = default;
};

// Only the main REFramework Lua state may publish. The private BoneSystem
// state can query identities; neither side acquires or retains native objects.
class FaceOwners {
    const void* publisher_{};
    std::vector<FaceIdentity> keys_;
    mutable std::mutex mutex_;
    std::int64_t revision_{1};
    void advance() {
        if (revision_ < std::numeric_limits<std::int64_t>::max()) ++revision_;
    }

public:
    static constexpr std::size_t capacity = 512;

    void created(const void* state) {
        std::lock_guard lock(mutex_);
        publisher_ = state;
        if (!keys_.empty()) {
            keys_.clear();
            advance();
        }
    }

    void destroyed(const void* state) {
        std::lock_guard lock(mutex_);
        if (publisher_ != state) return;
        publisher_ = nullptr;
        if (!keys_.empty()) {
            keys_.clear();
            advance();
        }
    }

    bool publish(const void* state, std::span<const FaceIdentity> next) {
        if (!state || next.size() > capacity) return false;
        for (const auto& key : next) {
            if (!key.source || !key.mesh || key.source == key.mesh) return false;
        }
        std::lock_guard lock(mutex_);
        if (state != publisher_) return false;
        std::vector<FaceIdentity> sorted(next.begin(), next.end());
        std::sort(sorted.begin(), sorted.end());
        sorted.erase(std::unique(sorted.begin(), sorted.end()), sorted.end());
        if (keys_ == sorted) return true;
        if (revision_ == std::numeric_limits<std::int64_t>::max()) return false;
        keys_.swap(sorted);
        advance();
        return true;
    }

    bool contains(FaceIdentity key) const {
        std::lock_guard lock(mutex_);
        return std::binary_search(keys_.begin(), keys_.end(), key);
    }

    struct Snapshot { std::int64_t revision; std::size_t entries; };
    Snapshot snapshot() const {
        std::lock_guard lock(mutex_);
        return {revision_, keys_.size()};
    }
};
}

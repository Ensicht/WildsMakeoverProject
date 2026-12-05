#pragma once
#include <cstdint>
namespace wmp::stock_face {
class ControlEpoch {
    const void* owner_{};
    bool sealed_{};
public:
    bool admit(const void* state) {
        if (!state || sealed_) return false;
        if (!owner_) owner_ = state;
        return owner_ == state;
    }
    void destroy() { sealed_ = true; }
    void created() { owner_ = nullptr; sealed_ = false; }
};
}

#pragma once

#ifdef HC_FACE_STREAM_TRIAL
#include <windows.h>
#include <array>
#include <cstdint>

namespace hc_hot_trace {
enum Kind : unsigned { MemoryQuery, StoreScope, StoreAuthorize, Count };
constexpr std::uint64_t stride=64;
struct Counter {
    std::uint64_t calls{},samples{},ticks{};
    Counter& operator+=(const Counter& other) {
        calls+=other.calls;samples+=other.samples;ticks+=other.ticks;return *this;
    }
};
struct Record {
    std::array<Counter,Count> counters{};
    Record& operator+=(const Record& other) {
        for(unsigned i=0;i<Count;++i) counters[i]+=other.counters[i];
        return *this;
    }
};
inline std::uint64_t now() {
    LARGE_INTEGER value{};QueryPerformanceCounter(&value);return value.QuadPart;
}
using Clock=std::uint64_t(*)();
class Capture {
    friend class Span;
    Record& record_;
    const std::uint64_t phase_;
    const Clock clock_;
    Capture* previous_;
    inline static thread_local Capture* active_{};
public:
    Capture(Record& record,std::uint64_t phase,Clock clock=now)
        :record_(record),phase_(phase),clock_(clock),previous_(active_) {active_=this;}
    Capture(const Capture&)=delete;
    ~Capture() {active_=previous_;}
};
// Exact call counts, one timed sample in 64. Rotating phase avoids sampling
// only the same loop position on each frame. These subsets can overlap and
// sample ticks must not be presented as complete CPU attribution.
class Span {
    Counter* counter_{};
    Clock clock_{};
    std::uint64_t begin_{};
public:
    explicit Span(Kind kind) {
        const auto active=Capture::active_;
        if(!active) return;
        auto& counter=active->record_.counters[kind];
        ++counter.calls;
        if(((counter.calls+active->phase_)&(stride-1))!=0) return;
        counter_=&counter;clock_=active->clock_;begin_=clock_();
    }
    Span(const Span&)=delete;
    ~Span() {
        if(!counter_) return;
        const auto end=clock_();++counter_->samples;
        if(end>=begin_) counter_->ticks+=end-begin_;
    }
};
} // namespace hc_hot_trace
#endif

#pragma once
#include <windows.h>
#include <array>
#include <cstdint>
#include <limits>
#include "hot_path_trace.hpp"

namespace hc_probe {
struct Memory {
private:
    struct Region {
        std::uintptr_t begin{},end{};
        DWORD mode{};
        bool permits(bool write) const {
            return write ? mode==PAGE_READWRITE || mode==PAGE_WRITECOPY
                || mode==PAGE_EXECUTE_READWRITE || mode==PAGE_EXECUTE_WRITECOPY : mode!=PAGE_EXECUTE;
        }
        bool contains(std::uintptr_t p,std::size_t n) const {return p>=begin && p<end && n<=end-p;}
    };
    static bool valid_range(std::uintptr_t p,std::size_t n) {
        return p && n && p<=std::numeric_limits<std::uintptr_t>::max()-n;
    }
    static bool query(std::uintptr_t p,Region& region) {
        MEMORY_BASIC_INFORMATION info{};
        SIZE_T queried{};
        {
#ifdef HC_FACE_STREAM_TRIAL
            hc_hot_trace::Span timing{hc_hot_trace::MemoryQuery};
#endif
            queried=VirtualQuery(reinterpret_cast<const void*>(p),&info,sizeof(info));
        }
        if(!queried || info.State!=MEM_COMMIT || (info.Protect&(PAGE_GUARD|PAGE_NOACCESS))) return false;
        const auto base=reinterpret_cast<std::uintptr_t>(info.BaseAddress);
        if(base>std::numeric_limits<std::uintptr_t>::max()-info.RegionSize) return false;
        region={base,base+info.RegionSize,info.Protect&0xff};return true;
    }
public:
    bool range(std::uintptr_t p,std::size_t n,bool write) const {
        Region region;
        return valid_range(p,n) && query(p,region) && region.permits(write) && region.contains(p,n);
    }

    // A short, synchronous, read-only section whose owners/buffers are held by
    // the caller. No SDK calls, native setters, allocation/protection changes
    // or asynchronous use inside it. End it before ANY such boundary. This is
    // a page-permission proof, never an object-lifetime or worker certificate.
    class ReadBatch {
        friend struct Memory;
        const Memory& memory_;
        mutable std::array<Region,8> regions_{};
        mutable unsigned used_{};
        explicit ReadBatch(const Memory& memory):memory_(memory) {}
    public:
        ReadBatch(const ReadBatch&)=delete;
        ReadBatch(ReadBatch&&)=delete;
        bool range(std::uintptr_t p,std::size_t n,bool write) const {
            if(write) return memory_.range(p,n,true);
            if(!valid_range(p,n)) return false;
            for(unsigned i=0;i<used_;++i) {
                const auto& region=regions_[i];
                if(p>=region.begin && p<region.end) return region.contains(p,n);
            }
            Region region;
            if(!query(p,region) || !region.permits(false) || !region.contains(p,n)) return false;
            if(used_<regions_.size()) regions_[used_++]=region;
            return true;
        }
    };
    ReadBatch read_batch() const {return ReadBatch{*this};}
};
} // namespace hc_probe

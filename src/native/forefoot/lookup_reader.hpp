#pragma once
#include "wmp_aim_reader.hpp"
#include "resolver_domains.hpp"

namespace wmp_lookup {
struct Plan {
    uintptr_t layer{}, owner{}, resource{}, data{}, kinds{}, sections{}, general{}, cache{}, hashes{};
    uint64_t cache_count{}, hash_count{};
    template<class Memory> bool stable(const Memory& m) const {
        using wmp_aim_semantics::span;
        return span(m,layer,1,0x78) && span(m,resource,1,0x68) && span(m,data,1,48)
            && span(m,sections,1,8) && forefoot::value<uintptr_t>(layer,0x10)==owner
            && forefoot::value<uintptr_t>(layer,0x20)==resource
            && forefoot::value<uintptr_t>(resource,0x60)==data
            && forefoot::value<uint8_t>(resource,0x39)
            && forefoot::value<uintptr_t>(data,16)==kinds && forefoot::value<uintptr_t>(data,32)==sections
            && forefoot::value<uintptr_t>(sections)==general
            && forefoot::value<uintptr_t>(layer,0x38)==cache && forefoot::value<uint64_t>(layer,0x40)==cache_count
            && forefoot::value<uintptr_t>(layer,0x68)==hashes && forefoot::value<uint64_t>(layer,0x70)==hash_count;
    }
};

// Called only after the unchanged 8fe reader returned31. No owner-domain work
// or extra SDK objects for an already-resolved, zero-Aim or unknown-family path.
template<class Memory> bool prepare(const Memory& m, uintptr_t layer, Plan& p) {
    using namespace wmp_aim_semantics;
    if (!span(m,layer,1,0x78)) return false;
    p.layer=layer; p.owner=forefoot::value<uintptr_t>(layer,0x10);
    p.resource=forefoot::value<uintptr_t>(layer,0x20);
    if (!span(m,p.resource,1,0x68)) return false;
    p.data=forefoot::value<uintptr_t>(p.resource,0x60);
    if (!span(m,p.data,1,48) || forefoot::value<uint32_t>(p.data)!=102
        || forefoot::value<uint32_t>(p.data,4)!=0x736e636a || forefoot::value<uint32_t>(p.data,40)!=1) return false;
    p.kinds=forefoot::value<uintptr_t>(p.data,16); p.sections=forefoot::value<uintptr_t>(p.data,32);
    if (!span(m,p.kinds,1,1) || !span(m,p.sections,1,8) || forefoot::value<uint8_t>(p.kinds)!=15) return false;
    p.general=forefoot::value<uintptr_t>(p.sections);
    if (!span(m,p.general,1,160) || !forefoot::value<uint16_t>(p.general,150)) return false;
    for (unsigned off:{132U,138U,140U,142U}) if (forefoot::value<uint16_t>(p.general,off)) return false;
    if (dispatch(m,p.general)!=Compatible || materials(m,p.general)!=Compatible) return false;
    const auto cached=CachedBindings<Memory>::from_layer(m,layer,forefoot::value<uint32_t>(p.general,128));
    const auto a=aims(m,p.general,cached);
    if (a.status!=UnknownSections || a.reason!=wmp_aim_semantics::Reason::MissingBinding) return false;
    p.cache=forefoot::value<uintptr_t>(layer,0x38); p.cache_count=forefoot::value<uint64_t>(layer,0x40);
    p.hashes=forefoot::value<uintptr_t>(layer,0x68); p.hash_count=forefoot::value<uint64_t>(layer,0x70);
    return true;
}

template<class Memory> int apply(const Memory& m, const Plan& p, uintptr_t part, uintptr_t component) {
    using namespace wmp_aim_semantics;
    Bindings<Memory> b(m,p.layer,forefoot::value<uint32_t>(p.general,128),part,component);
    if (!b.domains.host()) return b.domains.host_state==Domains<Memory>::Pending ? Pending : Invalid;
    const auto a=aims(m,p.general,b);
    int aim=a.status;
    if (a.reason==wmp_aim_semantics::Reason::MissingBinding) {
        if (!b.unproved && b.absent) aim=Compatible;
        else if (b.cold) aim=Pending;
    }
    int ordinary=Compatible;
    const auto n=forefoot::value<uint16_t>(p.general,134);
    const auto records=forefoot::value<uintptr_t>(p.general,8);
    if (n>2048 || !span(m,records,n,80)) ordinary=Invalid;
    else for (unsigned i=0;i<n;++i) if (foot(forefoot::value<uint32_t>(records+i*80ULL,36))) ordinary=FootWriter;
    int family=Compatible;
    for (unsigned off:{132U,138U,140U,142U}) if (forefoot::value<uint16_t>(p.general,off)) family=UnknownSections;
    const std::array<int,5> outcomes{ordinary,aim,family,dispatch(m,p.general),materials(m,p.general)};
    if (!p.stable(m)) return Invalid;
    for (int refusal:{FootWriter,Invalid,UnknownSections,Pending})
        if (std::find(outcomes.begin(),outcomes.end(),refusal)!=outcomes.end()) return refusal;
    if (!b.domains.stable()) return Invalid;
    return forefoot::value<uint16_t>(p.general,144) || forefoot::value<uint16_t>(p.general,146)
        || forefoot::value<uint16_t>(p.general,148) ? UncheckedSkin : Compatible;
}

// Pure reader entry for offline tests; native caller supplies typed pins/lock.
template<class Memory> int layer(const Memory& m, uintptr_t p, uintptr_t part=0, uintptr_t component=0) {
    using namespace wmp_aim_semantics;
    if (bool(part)!=bool(component)) return Invalid;
    const auto original=wmp_aim_reader::layer(m,p);
    if (original!=UnknownSections || !part) return original;
    Plan plan;
    return prepare(m,p,plan) ? wmp_lookup::apply(m,plan,part,component) : original;
}
}

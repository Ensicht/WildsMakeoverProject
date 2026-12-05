#pragma once

#include "NativeResourceIntegrity.hpp"
#include "ProcessResourcePublisher.hpp"
#include "PublicationStartup.hpp"
#include <nlohmann/json.hpp>
#include <bit>
#include <limits>

namespace wmp::static_npc::author_graph {
using Json = nlohmann::json;
namespace paths = publication::detail;

struct Material {
    Bytes visual, equipment;
    Digest visual_digest{}, equipment_digest{};
    std::string helper, appearance;
    std::vector<PrivateNativeResource> files;
    std::vector<std::string> original_paths;
    std::vector<std::string> source_members;
    Json dependencies, extra_slot, weapon;
    int32_t core{}, fixed_id{};
};

inline std::uint64_t le(std::span<const uint8_t> data, std::size_t at, std::size_t width) {
    if (width > 8 || at > data.size() || width > data.size() - at) return UINT64_MAX;
    std::uint64_t result = 0;
    for (std::size_t i = 0; i < width; ++i) result |= static_cast<std::uint64_t>(data[at+i]) << (8*i);
    return result;
}

inline std::string logical(std::string_view path) {
    std::string name = publication::normalized_path(path);
    const auto version = name.rfind('.');
    if (!name.starts_with("natives/stm/") || version == name.npos) return {};
    return name.substr(12, version - 12);
}

inline bool wide_at(std::span<const uint8_t> data, size_t at, std::string_view value) {
    if (value.empty() || at > data.size() || value.size()+1 > (data.size()-at)/2) return false;
    for (std::size_t i = 0; i < value.size(); ++i) {
        if (publication::pak::lower(static_cast<char>(data[at+2*i])) != publication::pak::lower(value[i]) ||
            data[at+2*i+1] != 0) return false;
    }
    return le(data, at + 2*value.size(), 2) == 0;
}

inline bool contains_path(std::span<const uint8_t> data, std::string_view path) {
    const auto name = logical(path);
    if (name.empty() || (name.size()+1)*2 > data.size()) return false;
    for (std::size_t at = 0; at + (name.size()+1)*2 <= data.size(); ++at)
        if (data[at+1] == 0 && publication::pak::lower(static_cast<char>(data[at])) == name.front() &&
            wide_at(data, at, name)) return true;
    return false;
}

struct User {
    std::span<const uint8_t> data;
    size_t rsz{}, info{}, count{}, externals{}, external_count{}, native_data{}, root{};

    explicit User(std::span<const uint8_t> raw) {
        if (raw.size() < 96 || std::memcmp(raw.data(), "USR\0", 4) != 0) return;
        const auto header = le(raw, 32, 8);
        if (header > raw.size()-56 || std::memcmp(raw.data()+header, "RSZ\0", 4) != 0 || le(raw, header+8, 4) != 1)
            return;
        const auto objects = le(raw, header+12, 4), ext = le(raw, header+16, 4);
        const auto types = le(raw, header+24, 8), values = le(raw, header+32, 8), names = le(raw, header+40, 8);
        if (types > raw.size()-header || names > raw.size()-header || values > raw.size()-header ||
            objects > (raw.size()-header-types)/8 || ext > (raw.size()-header-names)/16) return;
        const auto root_index = le(raw, header+48, 4);
        if (!objects || root_index != objects-1 || values < types+objects*8 || names < types+objects*8 ||
            values < names+ext*16) return;
        data = raw;
        rsz = static_cast<size_t>(header);
        info = rsz + static_cast<size_t>(types);
        count = static_cast<size_t>(objects);
        externals = rsz + static_cast<size_t>(names);
        external_count = static_cast<size_t>(ext);
        native_data = rsz + static_cast<size_t>(values);
        root = static_cast<size_t>(root_index);
    }

    bool type(size_t index, uint32_t hash, uint32_t crc) const {
        return index < count && le(data,info+8*index,4) == hash && le(data,info+8*index+4,4) == crc;
    }

    bool external(size_t index, uint32_t hash, std::string_view path) const {
        if (index >= count) return false;
        const auto value = logical(path);
        unsigned matches = 0, top_matches = 0;
        for (size_t i = 0; i < external_count; ++i) {
            const auto row = externals + i*16;
            const auto offset = le(data,row+8,8);
            if (le(data,row,4) == index && le(data,row+4,4) == hash &&
                offset <= native_data-rsz && wide_at(data.first(native_data),rsz+static_cast<size_t>(offset),value))
                ++matches;
        }
        const auto top = le(data,24,8), top_count = le(data,8,4);
        if (top > rsz || top_count > (rsz-top)/16) return false;
        for (size_t i = 0; i < top_count; ++i)
            if (le(data,top+16*i,4) == hash && wide_at(data.first(rsz),le(data,top+16*i+8,8),value))
                ++top_matches;
        return matches == 1 && top_matches == 1;
    }
};

inline bool visual_contract(std::span<const uint8_t> bytes, int32_t gender, int32_t core,
                            std::string_view equipment, std::string_view helper, std::string_view appearance,
                            size_t body_ref, size_t body_path) {
    User view(bytes);
    if (!view.type(view.root,0x8378476b,0xa4216f0c) || bytes.size()-view.native_data < 60) return false;
    const auto end = bytes.size();
    const auto model = le(bytes,end-28,4), equip = le(bytes,end-24,4), face = le(bytes,end-16,4);
    if (le(bytes,end-44,4) != static_cast<std::uint32_t>(gender) ||
        le(bytes,end-40,4) != static_cast<std::uint32_t>(core) ||
        !view.type(model,0x74e817e8,0x51efc752) ||
        !view.type(le(bytes,end-60,4),0xa3beef19,0x75948aa5) ||
        !view.type(equip,0x3b6381e0,0xa2536ace) || !view.external(equip,0x3b6381e0,equipment) ||
        !view.type(face,0x59b3daa0,0xff5f5a93) || !view.external(face,0x59b3daa0,appearance)) return false;
    if (body_ref < view.native_data || body_ref >= end-60 || body_path < view.native_data || body_path >= body_ref ||
        !view.type(le(bytes,body_ref,4),0xf53c28f9,0xa0e05e19)) return false;
    const auto value = logical(helper);
    return !value.empty() && le(bytes,body_path,4) == value.size()+1 &&
           wide_at(bytes.first(body_ref),body_path+4,value);
}

inline bool female_appearance(std::span<const uint8_t> bytes) {
    User appearance(bytes);
    return appearance.type(appearance.root,0x59b3daa0,0xff5f5a93) &&
           appearance.external_count == 0 &&
           appearance.type(le(bytes,bytes.size()-4,4),0x24314980,0xa15a3fed);
}

inline bool template_helper(std::span<const uint8_t> bytes) {
    constexpr uint32_t region = 765884413;
    if (bytes.size() < 48 || std::memcmp(bytes.data(), "PFB\0", 4) != 0) return false;
    for (size_t i = 0; i+4 <= bytes.size(); i += 2)
        if (le(bytes,i,4) == region) return true;
    return false;
}

inline std::optional<Bytes> author_equipment(std::span<const uint8_t> neutral, const EquipmentLayout& layout, const Outfit& slots) {
    auto result = assemble_equipment(neutral, layout, slots);
    if (result) (*result)[layout.unique] = 1;
    return result;
}

struct Armament { Json sixth_slot, weapon; };

// Layout offsets are certified from the digest-bound official carrier. The
// caller has already checked the whole staged USER against that same carrier
// with only the five outfit slots and _IsUnique changed.
inline std::optional<Armament> read_armament(std::span<const uint8_t> bytes, const AuthorArmamentLayout& layout) {
    if (layout.conditions < 48 || layout.conditions % 4 != 0 || layout.conditions_end > bytes.size() ||
        layout.conditions_end <= layout.conditions || (layout.conditions_end - layout.conditions) % 4 != 0)
        return {};
    const auto count = (layout.conditions_end - layout.conditions) / 4 - 1;
    if (le(bytes, layout.conditions, 4) != count) return {};
    const auto field = [&](uint32_t offset, uint32_t width) {
        return offset >= 48 && (width != 4 || offset % 4 == 0) && le(bytes, offset, width) != UINT64_MAX;
    };
    const auto& sixth = layout.sixth_slot;
    if (!field(sixth.enabled, 1) || le(bytes, sixth.enabled, 1) > 1 || !field(sixth.armor, 4) ||
        !field(sixth.sub, 4) || !field(layout.weapon_enabled, 1) || le(bytes, layout.weapon_enabled, 1) > 1 ||
        !field(layout.weapon_id, 4) || !field(layout.weapon_type, 4)) return {};
    const auto value = [&](uint32_t offset) {
        return std::bit_cast<int32_t>(static_cast<uint32_t>(le(bytes, offset, 4)));
    };
    auto conditions = Json::array();
    for (uint32_t i = 0; i < count; ++i) conditions.push_back(value(layout.conditions + 4 * (1 + i)));
    return Armament{Json::array({le(bytes, sixth.enabled, 1) == 1, value(sixth.armor), value(sixth.sub)}),
                    {{"instantiated", le(bytes, layout.weapon_enabled, 1) == 1}, {"id", value(layout.weapon_id)},
                     {"type", value(layout.weapon_type)}, {"custom_count", count}, {"conditions", std::move(conditions)}}};
}

inline bool matches_armament(const Armament& read, const Json& sixth, const Json& weapon) {
    if (!sixth.is_array() || sixth.size() != 3 || !sixth[0].is_boolean() ||
        !sixth[1].is_number_integer() || !sixth[2].is_number_integer() || sixth != read.sixth_slot ||
        !weapon.is_object()) return false;
    const auto match = [&](const char* key, bool boolean = false) {
        const auto item = weapon.find(key);
        return item != weapon.end() && (boolean ? item->is_boolean() : item->is_number_integer()) &&
               *item == read.weapon.at(key);
    };
    if (!match("instantiated", true) || !match("id") || !match("type") || !match("custom_count")) return false;
    if (const auto claim = weapon.find("conditions"); claim != weapon.end())
        return claim->is_array() &&
               std::all_of(claim->begin(), claim->end(), [](const auto& n) { return n.is_number_integer(); }) &&
               *claim == read.weapon.at("conditions");
    return true;
}

inline std::optional<std::string> read_author_file(const std::filesystem::path& root,
                                                  const std::filesystem::path& relative, size_t limit) {
    if (!no_redirected_ancestors(root,relative)) return {};
    const auto path = extended_resource_path(root / relative);
    return path ? publication::read_log_prefix(*path,limit) : std::nullopt;
}

inline std::optional<Bytes> read_member(const std::filesystem::path& root, const std::string& base, const Json& record) {
    const auto& value = record.at("sha256").get_ref<const std::string&>();
    const auto hash = parse_digest(value);
    const auto& member = record.at("member").get_ref<const std::string&>();
    const auto size = record.at("size").get<int64_t>();
    if (!hash || member != "blobs/" + value + ".bin" || size < 48 || size > 64 * 1024 * 1024) return {};
    const auto relative = base + "/" + member;
    const auto bytes = read_author_file(root,relative,static_cast<size_t>(size));
    if (!bytes || bytes->size() != static_cast<size_t>(size)) return {};
    Bytes raw(bytes->begin(),bytes->end());
    return sha256(raw) == *hash ? std::optional(std::move(raw)) : std::nullopt;
}

inline bool private_group_closed(const Material& material, std::string_view equipment) {
    if (!contains_path(material.visual, equipment)) return false;
    std::vector<bool> linked(material.files.size());
    std::vector<size_t> frontier;
    for (size_t i = 0; i < material.files.size(); ++i) {
        if (contains_path(material.visual, material.files[i].path)) {
            linked[i] = true;
            frontier.push_back(i);
        }
    }
    for (size_t read = 0; read < frontier.size(); ++read) {
        const auto& file = material.files[frontier[read]];
        const auto normalized = publication::normalized_path(file.path);
        if (!normalized.ends_with(".user.3") && !normalized.ends_with(".pfb.18") && !normalized.ends_with(".mdf2.45"))
            continue;
        for (size_t i = 0; i < material.files.size(); ++i) {
            if (!linked[i] && contains_path(file.bytes, material.files[i].path)) {
                linked[i] = true;
                frontier.push_back(i);
            }
        }
    }
    return frontier.size() == material.files.size();
}

inline bool owns_private_references(std::span<const uint8_t> bytes, const Material& material,
                                    std::string_view equipment) {
    constexpr std::string_view prefix = "gamedesign/npc/character/wmpstatic/private/";
    const auto gear = logical(equipment);
    std::vector<std::string> known{gear};
    for (const auto& file : material.files) known.push_back(logical(file.path));
    for (size_t pos = 0; pos + prefix.size()*2 <= bytes.size(); ++pos) {
        if (publication::pak::lower(static_cast<char>(bytes[pos])) != prefix.front() || bytes[pos+1]) continue;
        bool starts = true;
        for (size_t i = 1; i < prefix.size(); ++i)
            if (bytes[pos+2*i+1] || publication::pak::lower(static_cast<char>(bytes[pos+2*i])) != prefix[i]) {
                starts = false;
                break;
            }
        if (starts && std::none_of(known.begin(),known.end(),[&](const auto& path) { return wide_at(bytes,pos,path); }))
            return false;
    }
    return true;
}

inline bool texture_leaf(std::string_view path) {
    const auto parts = paths::segments(path);
    if (parts.size() < 4 || parts[0] != "natives" || parts[1] != "stm" ||
        std::find(parts.begin(),parts.end(),"wmpstatic") != parts.end()) return false;
    const auto name = std::string_view(parts.back());
    const auto at = name.rfind(".tex.");
    if (at == name.npos || at == 0 || at+5 == name.size()) return false;
    return std::all_of(name.begin()+at+5,name.end(),[](char ch) { return ch >= '0' && ch <= '9'; });
}

inline bool verified_texture_references(const std::filesystem::path& root,
                                        const std::string& base, const Material& material) {
    std::unordered_set<std::string> seen;
    for (const auto& dependency : material.dependencies) {
        const auto path = publication::normalized_path(dependency.at("path").get_ref<const std::string&>());
        if (!seen.insert(path).second) return false;
        if (dependency.at("provider") != "engine_reference") continue;
        if (!texture_leaf(path) || dependency.at("proof") != "unchanged_texture_reference" ||
            std::any_of(material.source_members.begin(),material.source_members.end(),[&](const auto& prior) {
               return publication::normalized_path(prior) == path;
            }) ||
            std::any_of(material.original_paths.begin(),material.original_paths.end(),[&](const auto& prior) {
               return publication::normalized_path(prior) == path;
            })) return false;
        const auto direct = std::any_of(material.files.begin(),material.files.end(),[&](const auto& file) {
            const auto name = publication::normalized_path(file.path);
            return name.ends_with(".mdf2.45") && contains_path(file.bytes,path);
        });
        if (direct) continue;
        const auto witnesses = dependency.find("referrers");
        if (witnesses == dependency.end() || !witnesses->is_array()) return false;
        bool proved = false;
        for (const auto& referrer : *witnesses) {
            const auto owner = publication::normalized_path(referrer.at("path").get_ref<const std::string&>());
            if (!owner.ends_with(".mdf2.45") || std::none_of(material.dependencies.begin(),material.dependencies.end(),
                [&](const auto& row) { return row.at("path") == owner && row.at("provider") != "engine_reference" &&
                                              row.at("sha256") == referrer.at("sha256"); })) continue;
            const auto content = read_member(root,base,referrer);
            if (content && paths::authored_type(owner,*content) && contains_path(*content,path)) { proved = true; break; }
        }
        if (!proved) return false;
    }
    return true;
}

struct DependencyReads {
    size_t loose_files{}, loose_bytes{}, stock_slices{}, stock_bytes{}, deduplicated{}, texture_refs{};
};

class DependencyCache {
    std::map<std::string,bool> results_;
public:
    DependencyReads reads;
    bool empty() const { return results_.empty(); }

    template<class VerifyStock>
    bool verify(const std::filesystem::path& root, const Json& dependency, VerifyStock verify_stock) {
        if (dependency.at("provider") == "engine_reference") {
            ++reads.texture_refs;
            return true;
        }
        const auto [cached,added] = results_.try_emplace(dependency.dump(),false);
        if (!added) { ++reads.deduplicated; return cached->second; }
        try {
            const auto normalized = publication::normalized_path(dependency.at("path").get_ref<const std::string&>());
            const auto parts = paths::segments(normalized);
            const auto* hash = dependency.at("sha256").get_ptr<const Json::string_t*>();
            const auto digest = hash ? parse_digest(*hash) : std::nullopt;
            if (parts.size() < 4 || parts[0] != "natives" || parts[1] != "stm" || !digest ||
                std::find(parts.begin(),parts.end(),"wmpstatic") != parts.end()) return false;
            const auto path = extended_resource_path(root / normalized);
            if (!path) return false;
            if (GetFileAttributesW(path->c_str()) != INVALID_FILE_ATTRIBUTES) {
                const auto file = read_author_file(root,normalized,64 * 1024 * 1024);
                if (!file) return false;
                ++reads.loose_files;
                reads.loose_bytes += file->size();
                cached->second = sha256({reinterpret_cast<const uint8_t*>(file->data()),file->size()}) == digest;
                return cached->second;
            }
            const auto error = GetLastError();
            if ((error != ERROR_FILE_NOT_FOUND && error != ERROR_PATH_NOT_FOUND) ||
                dependency.at("provider") != "official_pak" || dependency.at("proof") != "official_range") return false;
            const auto& stock = dependency.at("source");
            cached->second = verify_stock(stock);
            if (cached->second) {
                ++reads.stock_slices;
                reads.stock_bytes += stock.at("packed_bytes").get<size_t>();
            }
            return cached->second;
        } catch (const std::exception&) {
            return false;
        }
    }
};
} // namespace wmp::static_npc::author_graph

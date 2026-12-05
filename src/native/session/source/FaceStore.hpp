#pragma once

#include <cstdint>
#include <map>
#include <limits>
#include <mutex>
#include <new>
#include <optional>
#include <stdexcept>
#include <string>
#include <string_view>
#include <nlohmann/json.hpp>

namespace wmp::static_npc {

namespace face_origin {
using Json = nlohmann::json;

inline bool personal_source(std::string_view source) {
    if (source == "local") return true;
    if (!source.starts_with("saved:")) return false;
    const auto slot = source.substr(6);
    if (slot.empty() || slot.size() > 2 || slot.front() == '0') return false;
    unsigned value = 0;
    for (const char digit : slot) {
        if (digit < '0' || digit > '9') return false;
        value = value * 10 + static_cast<unsigned>(digit - '0');
    }
    return value <= 36;
}

inline bool timestamp(const Json& value) { return value.is_number_integer() && (value.is_number_unsigned() ? value.get<uint64_t>() > 0 : value.get<int64_t>() > 0); }
inline bool role_slot(const Json& value) { return value.is_number_integer() && (value.is_number_unsigned() ? value.get<uint64_t>() <= 2 : value.get<int64_t>() >= 0 && value.get<int64_t>() <= 2); }

inline std::optional<int32_t> gender_identity(const Json& value) {
    if (!value.is_number_integer()) return {};
    if (value.is_number_unsigned() &&
        value.get<uint64_t>() > static_cast<uint64_t>(std::numeric_limits<int32_t>::max())) return {};
    const auto n = value.get<int64_t>();
    if (n < std::numeric_limits<int32_t>::min() || n > std::numeric_limits<int32_t>::max()) return {};
    return static_cast<int32_t>(n);
}

inline bool valid_resolution(const Json& packet, std::string_view source) {
    const auto resolution = packet.find("resolution");
    if (resolution != packet.end() && (*resolution != "verified_stock" && *resolution != "managed_capture" &&
        (*resolution != "previous_session_cache" || !personal_source(source)))) return false;
    if (const auto appearance = packet.find("appearance_sha256"); appearance != packet.end()) {
        const auto* hash = appearance->get_ptr<const Json::string_t*>();
        if (resolution == packet.end() || *resolution != "managed_capture" || personal_source(source) ||
            !packet.contains("gender_identity") || !hash || hash->size() != 64) return false;
        for (const char c : *hash) {
            if (!(c >= '0' && c <= '9') && !(c >= 'a' && c <= 'f')) return false;
        }
    }
    const auto observed = packet.find("source_observed_at"), role = packet.find("source_role_slot");
    if (observed == packet.end() && role == packet.end()) return true;
    return personal_source(source) && (resolution == packet.end() || *resolution != "verified_stock") &&
        (observed == packet.end() || timestamp(*observed)) && (role == packet.end() || role_slot(*role));
}

inline bool female_graph(const Json& graph) {
    constexpr std::string_view wrapper_type = "app.user_data.CharacterEditAppearance";
    constexpr std::string_view root_type = "app.characteredit.protagonist.cXXAppearance";
    if (!graph.is_array() || graph.size() < 2 || graph.size() > 512) return false;
    const auto& wrapper = graph.back();
    const auto& root = graph[graph.size() - 2];
    if (!wrapper.is_object() || !root.is_object() || wrapper.value("type", "") != wrapper_type || root.value("type", "") != root_type)
        return false;
    const auto fields = wrapper.find("fields");
    if (fields == wrapper.end() || !fields->is_object() || fields->size() != 1) return false;
    const auto reference = fields->find("_Appearance");
    return reference != fields->end() && reference->is_number_integer() && *reference == graph.size() - 1;
}
}

// Process lifetime, first capture per canonical identity. Map entries never
// change or move, so a caller can copy the view into Lua after both locks drop.
class FaceStore {
public:
    static constexpr size_t max_receipt_bytes = 128 * 1024;
    static constexpr size_t max_entries = 1024;
    static constexpr size_t max_bytes = 16 * 1024 * 1024;

    const char* get(std::string_view actor, std::optional<std::string_view> candidate,
                    uint32_t expected_seed, std::string_view& out) {
        out = {};
        if (!valid_actor(actor)) return "invalid_static_face_identity";
        std::lock_guard lock(mutex_);
        if (const auto existing = receipts_.find(actor); existing != receipts_.end()) {
            out = existing->second;
            return nullptr;
        }
        if (!candidate) return "face_not_frozen";
        if (candidate->empty() || candidate->size() > max_receipt_bytes) return "invalid_face_size";
        if (receipts_.size() >= max_entries || candidate->size() > max_bytes - bytes_) return "face_store_full";
        try {
            if (!valid_receipt(*candidate, actor, expected_seed)) return "invalid_static_face_receipt";
            const auto entry = receipts_.try_emplace(std::string(actor), *candidate);
            bytes_ += entry.first->second.size();
            out = entry.first->second;
            return nullptr;
        } catch (const std::bad_alloc&) {
            return "face_allocation_failed";
        } catch (const std::exception&) {
            return "invalid_static_face_receipt";
        }
    }

private:
    using Json = nlohmann::json;
    std::mutex mutex_;
    std::map<std::string, std::string, std::less<>> receipts_;
    size_t bytes_ = 0;

    static bool valid_actor(std::string_view actor) {
        if (actor.size() != 13 || !actor.starts_with("NPC") || actor[6] != '_' || actor[9] != '_')
            return false;
        for (size_t i = 3; i < actor.size(); ++i) {
            if (i != 6 && i != 9 && (actor[i] < '0' || actor[i] > '9')) return false;
        }
        return true;
    }

    static std::string_view field_string(const Json& object, const char* name) {
        const auto field = object.find(name);
        if (field == object.end()) return {};
        const auto* value = field->get_ptr<const Json::string_t*>();
        return value ? std::string_view(*value) : std::string_view{};
    }

    static bool accepted_source(std::string_view source) {
        if (face_origin::personal_source(source)) return true;
        if (source.starts_with("npc:")) return valid_actor(source.substr(4));
        return source.size() == 9 && source.starts_with("preset:") &&
            ((source[7] == '1' && source[8] >= '3' && source[8] <= '9') ||
             (source[7] == '2' && source[8] >= '0' && source[8] <= '4'));
    }

    static bool valid_receipt(std::string_view bytes, std::string_view actor, uint32_t seed) {
        if (bytes.find('\0') != bytes.npos) return false;
        const auto depth_limit = [](int depth, Json::parse_event_t, Json&) {
            if (depth > 8) throw std::length_error("face receipt depth");
            return true;
        };
        const auto packet = Json::parse(bytes.begin(), bytes.end(), depth_limit);
        const auto source = field_string(packet, "source");
        if (!packet.is_object() || !face_origin::valid_resolution(packet, source) ||
            field_string(packet, "schema") != "wmp.static-face.v1" ||
            field_string(packet, "actor") != actor || !accepted_source(source) ||
            packet.size() != 5u + packet.contains("resolution") + packet.contains("source_observed_at") +
                packet.contains("source_role_slot") + packet.contains("gender_identity") +
                packet.contains("appearance_sha256") ||
            (packet.contains("gender_identity") && !face_origin::gender_identity(packet.at("gender_identity"))))
            return false;
        const auto receipt_seed = packet.find("seed");
        if (receipt_seed == packet.end() || !receipt_seed->is_number_integer() || *receipt_seed != seed) return false;
        const auto graph = packet.find("graph");
        return graph != packet.end() && face_origin::female_graph(*graph);
    }
};

} // namespace wmp::static_npc

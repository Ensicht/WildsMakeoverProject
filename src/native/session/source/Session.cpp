// The process owns only plain data. No Lua state, character, loader or resource
// pointer is stored with the selection; Lua VMs can be destroyed independently.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <bcrypt.h>
#include <reframework/API.h>
#include <lua.hpp>
#include <nlohmann/json.hpp>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_set>
#include "GlobalFrameScope.hpp"
#include "NativeBindings.hpp"
#ifdef WMP_ALMA_CARRIER_QUALIFICATION
#include "AlmaTemplates.generated.hpp"
#include "EmbeddedAlma.generated.hpp"
#include "AlmaCarrierLease.hpp"
#else
#include <atomic>
#include "FaceStore.hpp"
#include "GlobalTemplates.hpp"
#include "NativeFaceTemplates.generated.hpp"
#include "LegacyStage.hpp"
#include "LegacyNativeRoute.hpp"
#include "ProcessResourcePublisher.hpp"
#include "UninstallClient.hpp"
extern "C" int wmp_lifetimeguard_external_status(lua_State* state);
#include "UninstallInterlock.hpp"
#include "PublicationStartup.hpp"
#include "OfficialPakInventory.generated.hpp"
#include "PackedFootGeometry.hpp"
#include "BaselineResources.hpp"
#include "EarlyArmorCatalog.hpp"
#include "SharedCatalogRelays.generated.hpp"
#include "SettlementPrefabs.generated.hpp"
#include "ParentRelays.generated.hpp"
#include "CompositeParentRelays.generated.hpp"
#include "NativeFacePreserve.generated.hpp"
#include "IndependentCore.generated.hpp"
#include "SharedOppositeFaces.generated.hpp"
#include "EarlyFaceSources.hpp"
#include "PersonalFaceCache.hpp"
#include <shlobj.h>
#undef small // The Windows RPC macro collides with the small-body material member.
#include "StartupFileIndex.hpp"
#pragma comment(lib, "shell32.lib")
#include "AuthorGraphNative.hpp"
#include "RuntimeSizeMaterial.hpp"
#include "SmallWyverianMaterial.hpp"
#include "HunterHeads.generated.hpp"
#include "FemaleFaceRecipients.generated.hpp"
#include "EarlyStaticHost.hpp"
#endif

namespace {
using Json = nlohmann::json;
using namespace wmp::static_npc;

enum class Stage { empty, selected, frozen, active, failed
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
    , published
#endif
};
struct Materials {
#ifdef WMP_ALMA_CARRIER_QUALIFICATION
    std::array<Bytes, alma.size()> equipment;
#else
    std::array<Bytes, global_templates.size()> equipment;
    std::array<const LegacyStage*, global_templates.size()> legacy{};
    std::array<const author_graph::Material*, global_templates.size()> authors{};
    std::array<std::optional<face_material::Generated>, global_templates.size()> faces;
    std::array<const face_preserve::Route*, global_templates.size()> preserved{};
    std::array<const runtime_size::Material*, global_templates.size()> sizes{};
    std::array<const small_wyverian::Material*, global_templates.size()> small{};
    Json face_sources;
    std::string face_generation;
#endif
    std::string coverage;
    std::string plan_sha256;
    size_t count = 0;
    int64_t build_microseconds = 0;
};
struct Session {
    std::mutex mutex;
    Stage stage = Stage::empty;
    const char* mode = nullptr;
    const char* outfit_source = nullptr;
    uint32_t seed = 0;
    std::string inputs;
    std::string plan;
    std::unique_ptr<const Materials> materials;
    const char* material_failure = nullptr;
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
    FaceStore faces;
    std::mutex personal_cache_mutex;
    struct InitialPersonalCache {
        std::string bytes;
        Digest digest{};
        const char* error = nullptr;
    };
    std::optional<InitialPersonalCache> initial_personal_cache;
    Json frozen_full_personal;
    std::array<face_material::Stage, global_templates.size()> staged_faces;
    std::array<std::unique_ptr<const LegacyStage>, global_templates.size()> staged_legacy;
    std::array<std::unique_ptr<const author_graph::Material>, global_templates.size()> staged_authors;
    std::unique_ptr<publication::ProcessResourcePublisher> publisher;
    baseline::Resources baselines;
    std::string publication;
    const char* publication_failure = nullptr;
    std::string startup_timing;
    unsigned startup_timing_writes = 0;
#endif
    char reason[257]{};
};
Session session;
const REFrameworkPluginFunctions* ref = nullptr;
const REFrameworkSDKData* sdk = nullptr;
constexpr size_t max_plan_bytes = 8 * 1024 * 1024;
constexpr const char* stages[] = {"empty", "selected", "frozen", "active", "failed"
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
    , "published"
#endif
};
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
std::atomic_bool initial_lua_seen = false;
static uninstall::SessionGuard* active_installation{};
#endif

int error_result(lua_State* state, const char* code) {
    lua_pushnil(state);
    lua_pushstring(state, code);
    return 2;
}

std::string_view argument(lua_State* state, int index) {
    if (lua_type(state, index) != LUA_TSTRING) return {};
    size_t length = 0;
    const char* value = lua_tolstring(state, index, &length);
    return {value, length};
}

const char* select_mode(const char* requested, const char*& effective, uint32_t& seed) {
    std::lock_guard<std::mutex> guard(session.mutex);
    if (session.stage == Stage::empty) {
        uint32_t random = 0;
        do {
            if (BCryptGenRandom(nullptr, reinterpret_cast<PUCHAR>(&random), sizeof(random),
                                BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0) return "seed_unavailable";
            random &= 0x7fffffffU;
        } while (!random);
        // Lua's package.loadlib releases its references on state close. Keep
        // this sole process owner alive even during a gap without a Lua VM.
        HMODULE retained = nullptr;
        if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                                reinterpret_cast<LPCWSTR>(&session), &retained)) return "owner_unavailable";
        session.mode = requested;
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
        // 仅在卷明确不支持静态入口时沿用运行时装配。保持用户原有的选择和配置。
        if (active_installation && active_installation->diagnosis().runtime_only) session.mode = "dynamic";
#endif
        session.seed = random;
        session.stage = Stage::selected;
    }
    effective = session.mode;
    seed = session.seed;
    return nullptr;
}

int start(lua_State* state) {
    const auto value = argument(state, 1);
    if (lua_gettop(state) != 1 || (value != "static" && value != "dynamic"))
        return error_result(state, "invalid_mode");
    const char* mode = nullptr;
    uint32_t seed = 0;
    if (const char* failure = select_mode(value == "static" ? "static" : "dynamic", mode, seed))
        return error_result(state, failure);
    lua_pushstring(state, mode);
    lua_pushinteger(state, seed);
    return 2;
}

// Use the installation paths rather than leftover AVM configuration files.
bool installed_at(const wchar_t* relative) {
    wchar_t image[MAX_PATH]{};
    const DWORD length = GetModuleFileNameW(nullptr, image, MAX_PATH);
    if (!length || length >= MAX_PATH) return false;
    try {
        std::error_code error;
        const auto file = std::filesystem::path(image).parent_path() / relative;
        return std::filesystem::is_regular_file(file, error);
    } catch (const std::exception&) {
        return false;
    }
}

int outfit_source(lua_State* state) {
    const auto requested = argument(state, 1);
    if (!requested.empty() && requested != "avm" && requested != "saved")
        return error_result(state, "invalid_outfit_source");
    std::lock_guard<std::mutex> guard(session.mutex);
    if (!session.outfit_source) {
        const bool avm = requested == "avm" || (requested.empty()
            && installed_at(L"reframework/autorun/ArmorVariantManager.lua"));
        session.outfit_source = avm ? "avm" : "saved";
    }
    lua_pushstring(state, session.outfit_source);
    return 1;
}

int skeleton_installed(lua_State* state) {
    const auto provider = argument(state, 1);
    const wchar_t* file = nullptr;
    if (provider == "bonesystem") file = L"reframework/plugins/BoneSystem.dll";
    else if (provider == "ubs") file = L"reframework/plugins/UnifiedBonesystem.dll";
    if (!file) return error_result(state, "unknown_skeleton_provider");
    lua_pushboolean(state, installed_at(file));
    return 1;
}

const char* publish_status() {
    if (session.stage == Stage::empty) return "not_started";
    if (std::strcmp(session.mode, "static") != 0) return "dynamic_mode";
    return session.stage == Stage::selected ? nullptr : "already_published";
}

bool is_json_object(std::string_view bytes) {
    const auto first = bytes.find_first_not_of(" \t\r\n");
    return first != bytes.npos && bytes[first] == '{' && bytes.find('\0') == bytes.npos &&
           Json::accept(bytes.begin(), bytes.end());
}

const char* freeze(std::string_view bytes) {
    {
        std::lock_guard<std::mutex> guard(session.mutex);
        if (const char* failure = publish_status()) return failure;
    }
    if (bytes.empty() || bytes.size() > max_plan_bytes) return "invalid_plan_size";
    try {
        // Preserve the exact JSON, including large integer IDs.
        if (!is_json_object(bytes)) return "invalid_plan_json";
        std::string owned(bytes);
        std::lock_guard<std::mutex> guard(session.mutex);
        if (const char* failure = publish_status()) return failure;
        session.plan.swap(owned);
        session.stage = Stage::frozen;
        return nullptr;
    } catch (const std::bad_alloc&) {
        return "plan_allocation_failed";
    } catch (const std::exception&) {
        return "invalid_plan_json";
    }
}

#ifndef WMP_ALMA_CARRIER_QUALIFICATION
std::string hex_digest(const Digest&);
#endif

const char* capture_inputs(std::string_view bytes, std::string_view& captured) {
    std::lock_guard<std::mutex> guard(session.mutex);
    if (!session.mode) return "not_started";
    if (std::strcmp(session.mode, "static") != 0) return "dynamic_mode";
    if (session.inputs.empty()) {
        if (session.stage != Stage::selected) return "not_selected";
        if (bytes.empty() || bytes.size() > max_plan_bytes) return "invalid_inputs_size";
        try {
            if (!is_json_object(bytes)) return "invalid_inputs_json";
            session.inputs.assign(bytes);
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
            // The first read at Lua static-input collection is authoritative.
            // Discard the raw cache after binding its selected full rows.
            if (session.initial_personal_cache) {
                const auto& initial = *session.initial_personal_cache;
                if (!initial.error) {
                    try {
                        session.frozen_full_personal = personal_face::frozen_full_sources(
                            bytes, initial.bytes, hex_digest(initial.digest));
                    } catch (const std::exception&) {}
                }
                session.initial_personal_cache.reset();
            }
#endif
        } catch (const std::bad_alloc&) {
            return "inputs_allocation_failed";
        } catch (const Json::exception&) {
            return "invalid_inputs_json";
        }
    }
    captured = session.inputs;
    return nullptr;
}

int inputs(lua_State* state) {
    if (lua_gettop(state) != 1 || lua_type(state, 1) != LUA_TSTRING) return error_result(state, "inputs_string_required");
    std::string_view captured;
    if (const char* failure = capture_inputs(argument(state, 1), captured)) return error_result(state, failure);
    lua_pushlstring(state, captured.data(), captured.size());
    return 1;
}

int publish(lua_State* state) {
    if (lua_gettop(state) != 1 || lua_type(state, 1) != LUA_TSTRING) return error_result(state, "plan_string_required");
    if (const char* failure = freeze(argument(state, 1))) return error_result(state, failure);
    lua_pushboolean(state, true);
    return 1;
}

char lower_ascii(char ch) {
    return ch >= 'A' && ch <= 'Z' ? static_cast<char>(ch - 'A' + 'a') : ch;
}

#ifdef WMP_ALMA_CARRIER_QUALIFICATION
size_t alma_state(std::string_view asset) {
    for (size_t i = 0; i < alma.size(); ++i) {
        if (std::equal(asset.begin(), asset.end(), alma[i].source_visual.begin(), alma[i].source_visual.end(),
                       [](char a, char b) { return lower_ascii(a) == lower_ascii(b); })) return i;
    }
    return alma.size();
}
#else
const GlobalStateTemplate* find_template(std::string_view asset) {
    const auto less = [](std::string_view a, std::string_view b) {
        return std::lexicographical_compare(a.begin(), a.end(), b.begin(), b.end(),
                                            [](char left, char right) { return lower_ascii(left) < lower_ascii(right); });
    };
    const auto found = std::lower_bound(global_templates.begin(), global_templates.end(), asset,
                                       [&](const GlobalStateTemplate& row, std::string_view key) {
                                           return less(row.asset, key);
                                       });
    return found != global_templates.end() && !less(asset, found->asset) ? &*found : nullptr;
}
#endif

std::string asset_key(std::string key) {
    for (auto& ch : key) {
        ch = lower_ascii(ch);
        if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') ||
              ch == '_' || ch == '/' || ch == '.' || ch == '-')) return {};
    }
    if (!key.starts_with("natives/stm/gamedesign/npc/character/") || !key.ends_with(".user.3") ||
        key.find("//") != key.npos || key.find("..") != key.npos ||
        key.find("visualsetting", key.rfind('/')) == key.npos) return {};
    return key;
}

bool valid_npc(std::string_view id) {
    if (id.size() != 13 || !id.starts_with("NPC") || id[6] != '_' || id[9] != '_') return false;
    for (size_t i = 3; i < id.size(); ++i) {
        if (i != 6 && i != 9 && (id[i] < '0' || id[i] > '9')) return false;
    }
    return true;
}

bool slot_number(const Json& input, int32_t maximum, int32_t& result) {
    if (!input.is_number_integer()) return false;
    if (input.is_number_unsigned() && input.get<uint64_t>() > static_cast<uint64_t>(maximum)) return false;
    const auto number = input.get<int64_t>();
    if (number < 0 || number > maximum) return false;
    result = static_cast<int32_t>(number);
    return true;
}

bool read_slots(const Json& pairs, Outfit& outfit) {
    if (!pairs.is_array() || pairs.size() != outfit.size()) return false;
    for (size_t i = 0; i < outfit.size(); ++i) {
        const auto& pair = pairs[i];
        if (!pair.is_array() || pair.size() != 2 || !slot_number(pair[0], 999, outfit[i][0]) ||
            !slot_number(pair[1], 999, outfit[i][1])) return false;
    }
    return true;
}

std::string hex_digest(const Digest& digest) {
    constexpr std::string_view digits = "0123456789abcdef";
    std::string hex;
    hex.reserve(digest.size() * 2);
    for (auto byte : digest) {
        hex += digits[byte >> 4];
        hex += digits[byte & 15];
    }
    return hex;
}

#ifndef WMP_ALMA_CARRIER_QUALIFICATION
bool matches_face_target(const GlobalStateTemplate& item, const face_material::Template& face) {
    return face.asset == item.asset && face.npc == item.npc && face.canonical == item.canonical &&
           face.private_equipment == item.private_equipment && face.native_core == item.core &&
           face.original_visual == item.original_visual_digest;
}

const face_material::Template* find_face_template(const GlobalStateTemplate& item,
                                                 std::span<const face_material::Template> templates) {
    if (!item.source_visual.empty() || !item.parents.empty()) return nullptr;
    const auto match = std::find_if(templates.begin(), templates.end(), [&](const auto& face) {
        return matches_face_target(item, face);
    });
    return match == templates.end() ? nullptr : &*match;
}

const face_material::Template* find_hunter_head(const GlobalStateTemplate& item) {
    const auto& templates = hunter_heads::templates;
    const auto match = std::find_if(templates.begin(), templates.end(), [&](const auto& face) {
        return matches_face_target(item, face);
    });
    return match == templates.end() ? nullptr : &*match;
}

const face_material::Template* find_small_hunter_head(const small_wyverian::Material& small) {
    const auto head = small.armor_gender == 1 ? hunter_heads::prefab : hunter_heads::male_prefab;
    const auto& templates = hunter_heads::small_templates;
    const auto match = std::find_if(templates.begin(), templates.end(), [&](const auto& face) {
        return face.asset == small.asset && face.npc == small.actor && face.private_equipment == small.equipment
            && face.original_visual == small.original_digest && face.hunter_face_prefab == head;
    });
    return match == templates.end() ? nullptr : &*match;
}

inline constexpr std::string_view default_male_face = "preset:1";

const char* materialize_face(Materials& built, size_t index, const face_material::Template& face, Json& state) {
    if (built.face_generation.empty()) {
        Digest random{};
        if (BCryptGenRandom(nullptr, random.data(), static_cast<ULONG>(random.size()),
                            BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0) return "face_generation_unavailable";
        built.face_generation = hex_digest(random).substr(0, 32);
    }
    auto& generated = built.faces[index];
    generated = face_material::build(face, built.face_generation);
    if (!generated) return "face_visual_generation_failed";
    state["private_face"] = generated->face;
    state["face_generation"] = built.face_generation;
    state["face_fixed_id"] = face.fixed_id;
    state["face_template_equipment"] = face.private_equipment;
    state["face_template_path"] = face.private_face;
    state["face_template_visual_sha256"] = hex_digest(face.redirected_visual);
    state["source_visual_sha256"] = hex_digest(face.original_visual);
    if (!face.hunter_face_prefab.empty()) state["hunter_face_prefab"] = face.hunter_face_prefab;
    return nullptr;
}

const shared_actor_faces::Entry* find_shared_actor_face(const GlobalStateTemplate& item) {
    if (item.source_visual.empty() || item.parents.empty()) return nullptr;
    for (const auto& entry : shared_actor_faces::entries) {
        const auto& face = entry.face;
        if (entry.source == item.source_visual && entry.parents.size() == item.parents.size() &&
            std::equal(entry.parents.begin(), entry.parents.end(), item.parents.begin(), [](const auto& record,const auto& parent) {
                return record.source == parent.source && record.destination == parent.destination &&
                    record.original == parent.original_digest && record.redirected == parent.redirected_digest;
            }) &&
            face.asset == item.asset && face.npc == item.npc && face.canonical == item.canonical &&
            face.private_equipment == item.private_equipment && face.native_core == item.core &&
            face.original_visual == item.original_visual_digest) return &entry;
    }
    return nullptr;
}

const face_preserve::Route* find_preserve_template(const GlobalStateTemplate& item) {
    const auto matches = [&](const auto& route) {
        return item.source_visual.empty() && item.asset == route.asset && item.npc == route.npc &&
            item.canonical == route.canonical && item.core == route.native_core &&
            item.original_visual_digest == route.original_visual && item.private_equipment == route.equipment;
    };
    for (const auto& route : face_preserve::independent_routes) if (matches(route)) return &route;
    for (const auto& route : face_preserve::routes) if (matches(route)) return &route;
    return nullptr;
}

bool legacy_source(const Json& source) {
    if (!source.is_object() || source.size() != 2) return false;
    const auto kind = source.find("kind"), sha = source.find("sha256");
    if (kind == source.end() || (*kind != "legacy_uniform" && *kind != "legacy_authored" && *kind != "author_graph") ||
        sha == source.end())
        return false;
    const auto* hash = sha->get_ptr<const Json::string_t*>();
    return hash && hash->size() == 64 && std::all_of(hash->begin(), hash->end(), [](char ch) {
        return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f');
    });
}

std::string_view materialize_state(const GlobalStateTemplate* item, const Json& row, int32_t gender,
                                   const Outfit& slots, Materials& built, Json& state) {
    if (item && item->npc.empty()) return item->reason;
    if (item && (item->npc != row.at("npc").get_ref<const std::string&>() ||
        (item->canonical != row.at("canonical").get_ref<const std::string&>() &&
         item->npc != row.at("canonical").get_ref<const std::string&>()))) return "native_template_identity_mismatch";
    if (item && (item->source_visual.empty() != !row.contains("source_visual") ||
        (!item->source_visual.empty() && asset_key(row.at("source_visual").get<std::string>()) !=
         asset_key(std::string(item->source_visual))))) return "shared_source_visual_mismatch";
    if (const auto source = row.find("material_source"); source != row.end()) {
        state["material_source"] = *source;
        const auto index = item ? static_cast<size_t>(item - global_templates.data()) : global_templates.size();
        if (source->at("kind") == "author_graph") {
            if (index >= global_templates.size() || !session.staged_authors[index]) return "author_graph_staging_unverified";
            const auto& material = *session.staged_authors[index];
            state["private_equipment"] = item->private_equipment;
            state["equipment_sha256"] = hex_digest(material.equipment_digest);
            state["visual_sha256"] = hex_digest(material.visual_digest);
            state["equipment_route"] = "scoped_author_graph";
            state["body_assembly"] = "retained_author_helper";
            state["expected_unique"] = true;
            state["helper_uri"] = material.helper;
            state["author_appearance"] = material.appearance;
            state["author_fixed_id"] = material.fixed_id;
            state["native_core"] = material.core;
            state["author_extra_slot"] = material.extra_slot;
            state["author_weapon"] = material.weapon;
            auto members = Json::array();
            for (const auto& file : material.files)
                members.push_back({{"path",file.path},{"sha256",hex_digest(file.digest)}});
            state["author_files"] = std::move(members);
            built.authors[index] = &material;
            built.equipment[index] = material.equipment;
            return {};
        }
        if (index < global_templates.size() && session.staged_legacy[index]) {
            const auto& staged = *session.staged_legacy[index];
            state["private_equipment"] = item->private_equipment;
            state["equipment_sha256"] = hex_digest(staged.equipment_digest);
            state["visual_sha256"] = hex_digest(staged.visual_digest);
            state["equipment_route"] = staged.auxiliary.empty() ? "legacy_prepared_pair" : "legacy_prepared_group";
            if (!staged.auxiliary.empty()) {
                auto members = Json::array();
                for (const auto& file : staged.auxiliary)
                    members.push_back({{"path", file.path}, {"sha256", hex_digest(file.digest)}});
                state["legacy_auxiliary"] = std::move(members);
            }
            state["legacy_extra_slot"] = staged.extra_slot;
            state["legacy_weapon"] = staged.weapon;
            state["legacy_weapon_value"] = staged.weapon_value;
            if (staged.native_route) {
                state["legacy_native_route"] = "cross_gender_preserve_native";
                state["legacy_native_face_uri"] = staged.native_route->face;
                state["legacy_native_fixed_id"] = staged.native_route->fixed_id;
            }
            state["face_route"] = "preserve_native";
            state["native_core"] = item->core;
            state["requires_runtime_size"] = item->requires_runtime_size;
            built.equipment[index] = staged.equipment;
            built.legacy[index] = &staged;
            return {};
        }
        return source->at("kind") == "legacy_authored" ? "legacy_authored_publication_unverified" :
                                                          "legacy_equivalence_unverified";
    }
    if (!item) return "native_template_state_unlisted";
    const auto index = static_cast<size_t>(item - global_templates.data());
    const auto head_visibility = row.find("native_head_visible");
    const bool has_face_sources = built.face_sources.is_array() && !built.face_sources.empty();
    const bool hunter_head_required = row.value("hunter_face_required", false);
    const bool wants_hunter_head = gender == 1 && has_face_sources && (hunter_head_required ||
        (head_visibility != row.end() && head_visibility->is_boolean() && *head_visibility == true));
    if (const auto* small = small_wyverian::find(*item, gender, hunter_head_required)) {
        auto equipment = assemble_equipment(small_wyverian::neutral, small_wyverian::layout, slots);
        if (!equipment || sha256(small->visual) != small->visual_digest) return "small_wyverian_template_unverified";
        const auto digest = sha256(*equipment);
        if (!digest) return "material_hash_failed";
        const auto* head = hunter_head_required || (wants_hunter_head && small->native_gender == 0) ?
            find_small_hunter_head(*small) : nullptr;
        if (hunter_head_required && !head) return "small_wyverian_hunter_face_unavailable";
        if (head) {
            if (const auto* failure = materialize_face(built, index, *head, state)) return failure;
            if (gender == 1) state["independent_full_stock_donor"] = true;
            else state["fixed_face_source"] = default_male_face;
            state["native_voice_route"] = head->native_voice_route;
        }
        const auto& generated = built.faces[index];
        state["private_equipment"] = generated ? std::string_view(generated->equipment) : small->equipment;
        state["equipment_sha256"] = hex_digest(*digest);
        state["visual_sha256"] = hex_digest(generated ? generated->visual_digest : small->visual_digest);
        state["equipment_route"] = "new_neutral_carrier";
        state["neutral_equipment_sha256"] = hex_digest(small_wyverian::layout.digest);
        state["body_assembly"] = "empty_direct_body";
        state["expected_unique"] = false;
        state["face_route"] = generated ? "process_private_face" : "preserve_native_small_wyverian";
        state["native_core"] = small->core;
        state["small_wyverian"] = {{"native_gender", small->native_gender}, {"fixed_id", small->fixed_id},
            {"face", small->face}, {"appearance", small->appearance}, {"body_size", small->body},
            {"size_override", small->size_override}, {"size_value", small->size}};
        built.small[index] = small;
        built.equipment[index] = std::move(*equipment);
        return {};
    }
    if (item->status != "structural") return item->reason;
    if (item->layout.body != EquipmentBody::empty_direct_body) return "retained_helper_publication_unverified";
    const auto* preserve = gender == 1 && item->gender == 0 ? find_preserve_template(*item) : nullptr;
    const auto* shared_face = gender == 1 && item->gender == 0 ? find_shared_actor_face(*item) : nullptr;
    const bool has_independent_head = (preserve && preserve->keep_native_head) || (shared_face && shared_face->has_visible_head);
    const auto* hunter_face = wants_hunter_head && has_independent_head ? find_hunter_head(*item) : nullptr;
    if (shared_face && shared_face->has_visible_head) {
        const auto intent = row.find("native_head_hidden");
        if (intent != row.end() && !intent->is_boolean()) return "native_head_visibility_unverified";
        const bool hidden = intent != row.end() && *intent == true;
        if ((!hidden || !has_face_sources) && !hunter_face) preserve = &shared_face->visible;
        state["native_head_hidden"] = hidden;
        state["shared_native_head_policy"] = hunter_face ? "selected_visible_donor" :
            preserve ? "native_head_preserved" : "selected_donor_with_native_head_hidden";
    }

    const auto age_visibility = row.find("native_head_hidden");
    const auto* retained_age = age_visibility == row.end() ? nullptr : runtime_size::find(*item, gender, true);
    if (retained_age && !age_visibility->is_boolean()) return "native_age_visibility_unverified";
    const bool hidden_age_head = retained_age && *age_visibility == true;
    const face_material::Template* age_face = nullptr;
    if (retained_age && has_face_sources && (hidden_age_head || hunter_head_required)) {
        age_face = find_face_template(*item, runtime_size::age_selected_faces);
        if (!age_face) return "native_age_selected_face_template_unavailable";
    }
    if (!retained_age && gender != item->gender) {
        if (gender != 1 || item->gender != 0) return item->opposite_reason;
        built.preserved[index] = preserve;
    }
    const face_material::Template* independent_face = nullptr;
    if (preserve && preserve->keep_native_head) {
        const auto head_hidden = row.find("native_head_hidden");
        if (head_hidden != row.end() && !head_hidden->is_boolean()) return "native_head_visibility_unverified";
        const bool hidden = head_hidden != row.end() && *head_hidden == true;
        if (hunter_face) independent_face = hunter_face;
        else if (hidden && has_face_sources) {
            independent_face = find_face_template(*item, face_preserve::independent_faces);
            if (!independent_face) return "independent_hidden_face_template_unavailable";
        }
        state["native_head_hidden"] = hidden;
        state["independent_head_policy"] = hunter_face ?
            (hunter_head_required ? "selected_hunter_donor" : "selected_visible_donor") :
            independent_face ? "selected_donor_hidden_driver" : hidden ? "native_driver_hidden" : "original_native_face";
        if (independent_face && independent_face->whole_stock_donor)
            state["independent_full_stock_donor"] = true;
        state["retained_head_package_policy"] = preserve->package_policy;
        state["retained_head_package"] = preserve->native_package;
        if (!preserve->independent_core.empty()) state["independent_core_prefab"] = preserve->independent_core;
        if (!preserve->appearance.empty()) state["preserved_native_appearance_uri"] = preserve->appearance;
        state["preserved_native_size_enabled"] = preserve->native_size_enabled;
        if (preserve->param_pack != "null") state["preserved_param_pack_overwrite"] = Json::parse(preserve->param_pack);
        state["historical_female_input"] = preserve->historical_female_input;
        state["independent_armament"] = Json::parse(preserve->armament);
    }
    if ((!retained_age && !preserve && gender != item->gender) || independent_face || age_face || hunter_face) {
        for (const auto& denied : face_preserve::independent_withheld) {
            if (denied.asset == item->asset && denied.npc == item->npc &&
                denied.reason == "native_independent_core_override_empty") return denied.reason.data();
        }
        const auto* face = hunter_face ? hunter_face : age_face ? age_face : independent_face ? independent_face :
            shared_face ? &shared_face->face : find_face_template(*item, native_face_templates);
        if (!face) {
            const auto* candidate = find_face_template(*item, native_face_qualification_templates);
            if (!candidate) return item->opposite_reason;
            state["face_qualification"] = {{"status", "offline_reviewed"}, {"fixed_id", candidate->fixed_id},
                {"native_core", candidate->native_core}, {"selected_core", candidate->female_core},
                {"native_voice_route", candidate->native_voice_route},
                {"official_input_count", candidate->inputs.size() + 1},
                {"required", {"verified_native_parent_and_resource_winner", "atomic_private_and_public_publication",
                              "target_first_lookup_timing", "native_instance_face_readback", "original_voice_route_identity"}}};
            return "face_candidate_qualification_required";
        }
        if (shared_face && (face == &shared_face->face || face == hunter_face) && face->whole_stock_donor)
            state["shared_full_stock_donor"] = true;
        if (const auto* failure = materialize_face(built, index, *face, state)) return failure;
    }
    const auto& generated = built.faces[index];
    const auto* size = retained_age ? retained_age : runtime_size::find(*item, gender);
    built.sizes[index] = size;
    const auto visual_digest = generated ? std::optional(generated->visual_digest) :
        sha256(preserve ? preserve->visual : size ? size->visual : item->visual);
    if (!visual_digest || (!generated && visual_digest !=
            (preserve ? preserve->visual_digest : size ? size->visual_digest : item->visual_digest)))
        return "visual_template_hash_mismatch";
    auto equipment = assemble_equipment(item->neutral, item->layout, slots);
    if (!equipment) return "equipment_template_failed";
    const auto equipment_digest = sha256(*equipment);
    if (!equipment_digest) return "material_hash_failed";
    state["private_equipment"] = generated ? std::string_view(generated->equipment) : item->private_equipment;
    state["equipment_sha256"] = hex_digest(*equipment_digest);
    state["visual_sha256"] = hex_digest(*visual_digest);
    state["neutral_equipment_sha256"] = hex_digest(item->layout.digest);
    state["equipment_route"] = item->equipment_route;
    state["body_assembly"] = "empty_direct_body";
    state["expected_unique"] = false;
    state["face_route"] = generated ? "process_private_face" : "preserve_native";
    if (generated) state["native_voice_route"] = generated->model->native_voice_route;
    state["native_core"] = generated ? generated->model->female_core : preserve ? preserve->selected_core : item->core;
    if (preserve) {
        state["face_route"] = "preserve_native_opposite_core";
        state["preserved_native_face_uri"] = preserve->face;
        state["preserved_native_fixed_id"] = preserve->fixed_id;
        state["preserved_native_size"] = preserve->native_size;
    }
    state["requires_runtime_size"] = item->requires_runtime_size && !preserve && !size;
    if (retained_age) {
        const auto& head = retained_age->retained_head;
        if (!age_face) state["face_route"] = "preserve_native_age_head";
        state["retained_native_age"] = {{"fixed_id", retained_age->fixed_id}, {"face", head.face},
            {"appearance", head.appearance}, {"appearance_type", head.appearance_type}, {"body_size", retained_age->body},
            {"size_override", retained_age->has_projection() || head.original_size_override}, {"size_value", retained_age->override_size},
            {"head_hidden", hidden_age_head}, {"selected_face", age_face != nullptr}};
    }
    if (size && size->has_projection()) {
        state["runtime_size"] = {{"fixed_id", size->fixed_id}, {"skeleton_type", size->skeleton},
            {"baseline", size->baseline}, {"adult_baseline", size->adult}, {"body_size", size->body},
            {"height", size->height}, {"scale", size->scale}, {"override", size->override_size}};
    }
    if (!item->source_visual.empty()) {
        auto parents = Json::array();
        for (const auto& parent : item->parents)
            parents.push_back({{"source", parent.source}, {"destination", parent.destination},
                {"original_sha256", hex_digest(parent.original_digest)}, {"sha256", hex_digest(parent.redirected_digest)}});
        state["shared_parents"] = std::move(parents);
    }
    if (gender == 1 && item->gender == 1 && has_face_sources && row.value("female_face_pool", false)) {
        const auto candidate = std::find_if(std::begin(female_face::templates), std::end(female_face::templates),
            [&](const auto& face) { return matches_face_target(*item, face) && face.recipient_base_visual == *visual_digest; });
        if (candidate != std::end(female_face::templates) && !materialize_face(built, index, *candidate, state)) {
            // The verified base outfit stays available when the optional
            // face has no donor or its additional stock inputs have changed.
            state["base_equipment"] = state["private_equipment"];
            state["base_visual_sha256"] = state["visual_sha256"];
            state["same_gender_face"] = true;
            state["face_recipient_identity"] = candidate->recipient_identity;
            const auto& variant = *built.faces[index];
            state["private_equipment"] = variant.equipment;
            state["visual_sha256"] = hex_digest(variant.visual_digest);
        }
    }
    built.equipment[index] = std::move(*equipment);
    return {};
}
#endif

const char* generate_materials(std::string_view plan_bytes, std::unique_ptr<const Materials>& result) {
    const auto start_time = std::chrono::steady_clock::now();
    try {
        const auto plan = Json::parse(plan_bytes);
        if (plan.at("schema") != "wmp.static-plan.v1" || !plan.at("states").is_array())
            return "invalid_material_plan";
        const auto digest = sha256({reinterpret_cast<const uint8_t*>(plan_bytes.data()), plan_bytes.size()});
        if (!digest) return "material_hash_failed";
        auto built = std::make_unique<Materials>();
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
        built->face_sources = plan.value("face_sources", Json::array());
#endif
        auto states = Json::array();
        size_t unsupported = 0, retained = 0;
        std::unordered_set<std::string> seen;
        for (const auto& row : plan.at("states")) {
            const auto& asset = row.at("asset").get_ref<const std::string&>();
            const auto& npc = row.at("npc").get_ref<const std::string&>();
            const auto& canonical = row.at("canonical").get_ref<const std::string&>();
            const auto key = asset_key(asset);
            if (key.empty() || !valid_npc(npc) || !valid_npc(canonical) || !seen.insert(key).second)
                return "invalid_material_plan";
#ifdef WMP_ALMA_CARRIER_QUALIFICATION
            const size_t i = alma_state(key);
            if (i < alma.size() && (npc != "NPC102_00_001" || canonical != npc)) return "invalid_material_plan";
#endif
            Json state{{"asset", asset}, {"npc", npc}, {"canonical", canonical}};
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
            if (row.contains("source_visual")) state["source_visual"] = row.at("source_visual").get_ref<const std::string&>();
            const auto* item = find_template(key);
            if (item) {
                state["template_status"] = item->status;
                state["original_visual_sha256"] = hex_digest(item->original_visual_digest);
                if (!item->reason.empty()) state["template_reason"] = item->reason;
            }
            const auto source = row.find("material_source");
            const bool invalid_source = source != row.end() && !legacy_source(*source);
#endif
            if (row.contains("reason")) state["reason"] = row.at("reason").get_ref<const std::string&>();
            if (row.contains("outfit")) {
                const auto& outfit = row.at("outfit").get_ref<const std::string&>();
                int32_t gender;
                Outfit slots;
                if (outfit.empty() || outfit.find('\0') != outfit.npos || !slot_number(row.at("gender"), 1, gender) ||
                    !read_slots(row.at("slots"), slots)) return "invalid_material_plan";
                state["outfit"] = outfit;
                state["gender"] = gender;
                state["slots"] = slots;
#ifdef WMP_ALMA_CARRIER_QUALIFICATION
                if (i < alma.size()) {
                    auto equipment = assemble_equipment(embedded_alma[i].neutral, alma[i].layout, slots);
                    if (!equipment) return "equipment_template_failed";
                    const auto equipment_digest = sha256(*equipment);
                    const auto visual_digest = sha256(embedded_alma[i].visual);
                    if (!equipment_digest || !visual_digest) return "material_hash_failed";
                    state["status"] = "materialized";
                    state["private_equipment"] = alma[i].private_equipment;
                    state["equipment_sha256"] = hex_digest(*equipment_digest);
                    state["visual_sha256"] = hex_digest(*visual_digest);
                    built->equipment[i] = std::move(*equipment);
                    ++built->count;
                } else {
                    state["status"] = "unsupported";
                    ++unsupported;
                }
#else
                const auto failure = invalid_source ? std::string_view("invalid_material_source") :
                    materialize_state(item, row, gender, slots, *built, state);
                if (failure.empty()) {
                    state["status"] = "materialized";
                    ++built->count;
                } else {
                    state["status"] = "unsupported";
                    state["material_reason"] = failure;
                    ++unsupported;
                }
#endif
            } else {
                if (row.contains("slots") || row.contains("gender")) return "invalid_material_plan";
                state["status"] = "retained";
                ++retained;
            }
            states.push_back(std::move(state));
        }
        built->plan_sha256 = hex_digest(*digest);
#ifdef WMP_ALMA_CARRIER_QUALIFICATION
        built->coverage = Json{{"schema", "wmp.static-coverage.v1"}, {"plan_sha256", built->plan_sha256},
                              {"materialized", built->count}, {"unsupported", unsupported}, {"retained", retained},
                              {"states", std::move(states)}}.dump();
#else
        built->coverage = Json{{"schema", "wmp.static-coverage.v1"}, {"plan_sha256", built->plan_sha256},
                              {"template_index_sha256", global_template_index_sha256},
                              {"shared_template_index_sha256", shared_template_index_sha256},
                              {"materialized", built->count}, {"unsupported", unsupported}, {"retained", retained},
                              {"states", std::move(states)}}.dump();
#endif
        built->build_microseconds = std::chrono::duration_cast<std::chrono::microseconds>(
            std::chrono::steady_clock::now() - start_time).count();
        result = std::move(built);
        return nullptr;
    } catch (const std::bad_alloc&) {
        return "material_allocation_failed";
    } catch (const Json::exception&) {
        return "invalid_material_plan";
    }
}

const char* materialize_once(const Materials*& result) {
    std::lock_guard<std::mutex> guard(session.mutex);
    if (!session.mode) return "not_started";
    if (std::strcmp(session.mode, "static") != 0) return "dynamic_mode";
    if (!session.materials && !session.material_failure) {
        if (session.stage != Stage::frozen) return "plan_not_frozen";
        session.material_failure = generate_materials(session.plan, session.materials);
    }
    result = session.materials.get();
    return session.material_failure;
}

int materialize(lua_State* state) {
    if (lua_gettop(state) != 0) return error_result(state, "unexpected_arguments");
    const Materials* materials = nullptr;
    if (const char* failure = materialize_once(materials)) return error_result(state, failure);
    lua_pushlstring(state, materials->coverage.data(), materials->coverage.size());
    return 1;
}

int material(lua_State* state) {
    const auto asset = argument(state, 1);
    if (lua_gettop(state) != 1 || asset.empty()) return error_result(state, "asset_string_required");
#ifdef WMP_ALMA_CARRIER_QUALIFICATION
    const auto i = alma_state(asset);
#endif
    const Materials* materials;
    {
        std::lock_guard<std::mutex> guard(session.mutex);
        materials = session.materials.get();
    }
    if (!materials) return error_result(state, "materials_not_ready");
#ifdef WMP_ALMA_CARRIER_QUALIFICATION
    if (i >= alma.size() || materials->equipment[i].empty()) return error_result(state, "asset_not_materialized");
    const auto& equipment = materials->equipment[i];
    const auto path = alma[i].private_equipment;
    const auto visual = embedded_alma[i].visual;
#else
    const auto* item = find_template(asset);
    if (!item) return error_result(state, "asset_not_materialized");
    const auto index = static_cast<size_t>(item - global_templates.data());
    const auto& equipment = materials->equipment[index];
    if (equipment.empty()) return error_result(state, "asset_not_materialized");
    const auto& generated = materials->faces[index];
    const auto* small = materials->small[index];
    const auto path = generated ? std::string_view(generated->equipment) : small ? small->equipment : item->private_equipment;
    const auto* legacy = materials->legacy[index];
    const auto* preserve = materials->preserved[index];
    const auto* author = materials->authors[index];
    const auto* size = materials->sizes[index];
    const auto visual = generated ? std::span<const uint8_t>(generated->visual) :
                        legacy ? std::span<const uint8_t>(legacy->visual) :
                        author ? std::span<const uint8_t>(author->visual) : preserve ? preserve->visual :
                        size ? size->visual : small ? small->visual : item->visual;
#endif
    lua_pushlstring(state, reinterpret_cast<const char*>(equipment.data()), equipment.size());
    lua_pushlstring(state, path.data(), path.size());
    lua_pushlstring(state, reinterpret_cast<const char*>(visual.data()), visual.size());
    return 3;
}

#ifdef WMP_ALMA_CARRIER_QUALIFICATION
const char* verify_alma_lease() {
    using namespace wmp::static_npc::qualification;
    std::lock_guard<std::mutex> guard(session.mutex);
    if (!session.mode) return "not_started";
    if (!ref || !ref->log_info) return "ref_log_unavailable";
    static bool attempted = false;
    static const char* verdict = nullptr;
    static HANDLE lease = nullptr;
    if (attempted) return verdict;
    uint64_t birth = 0;
    const DWORD pid = process_identity(birth);
    if (!pid) return "process_identity_failed";
    const bool dynamic = std::strcmp(session.mode, "dynamic") == 0;
    if (!dynamic && (session.stage != Stage::frozen || !session.materials)) return "materials_not_ready";
    attempted = true;
    try {
        wchar_t image[MAX_PATH];
        const DWORD length = GetModuleFileNameW(nullptr, image, MAX_PATH);
        if (!length || length >= MAX_PATH) return verdict = "game_path_failed";
        const fs::path executable(std::wstring_view(image, length));
        if (_wcsicmp(executable.filename().c_str(), L"MonsterHunterWilds.exe") != 0)
            return verdict = "game_path_failed";
        const auto root = executable.parent_path();
        if (!carrier_matches(root)) {
            verdict = "carrier_missing_or_changed";
        } else if (dynamic) {
            const auto attributes = GetFileAttributesW((root / character_root / L"WMPs").c_str());
            if (attributes != INVALID_FILE_ATTRIBUTES || GetLastError() != ERROR_FILE_NOT_FOUND)
                verdict = "existing_private_path";
        } else if (session.materials->count != alma.size()) {
            verdict = "incomplete_alma_materials";
        } else {
            verdict = attach(root, session.materials->equipment, pid, birth, lease);
        }
    } catch (const std::exception&) {
        verdict = "private_path_exception";
    }
    if (verdict) {
        ref->log_info("WMP_ALMA_CARRIER blocked pid=%lu born=%llu reason=%s", pid, birth, verdict);
    } else if (dynamic) {
        ref->log_info("WMP_ALMA_CARRIER neutral pid=%lu born=%llu carrier=%s", pid, birth, carrier_sha256);
    } else {
        ref->log_info("WMP_ALMA_CARRIER ready pid=%lu born=%llu plan=%s", pid, birth,
                      session.materials->plan_sha256.c_str());
    }
    return verdict;
}

int lease_alma(lua_State* state) {
    if (lua_gettop(state) != 0) return error_result(state, "unexpected_arguments");
    if (const char* failure = verify_alma_lease()) return error_result(state, failure);
    lua_pushboolean(state, 1);
    return 1;
}
#else
struct EarlyArmorMount {
    std::string receipt;
    const char* error = nullptr;
};

EarlyArmorMount read_early_armor_mount() {
    namespace fs = std::filesystem;
    wchar_t image[MAX_PATH];
    const auto n = GetModuleFileNameW(nullptr, image, MAX_PATH);
    if (n == 0 || n >= MAX_PATH) return {{}, "early_catalog_process_identity_unavailable"};
    const fs::path exe{std::wstring_view(image, n)};
    if (_wcsicmp(exe.filename().c_str(), L"MonsterHunterWilds.exe") != 0)
        return {{}, "early_catalog_requires_game_executable"};
    try {
        const auto start = std::chrono::steady_clock::now();
        if (const auto* failure = early_armor::verify(exe.parent_path())) return {{}, failure};
        const auto elapsed = std::chrono::duration_cast<std::chrono::microseconds>(
            std::chrono::steady_clock::now() - start).count();
        // Combine the immutable registration scalars with this process's mount
        // receipt. No resource creation or game object lookup is involved.
        std::string receipt;
        receipt.reserve(early_armor::scalar_bytes + 160);
        for (const auto fragment : early_armor::scalar_catalog) receipt.append(fragment);
        receipt.pop_back();
        auto details = Json{{"steam_build", early_armor::steam_build}, {"verification_us", elapsed}}.dump();
        receipt.append(",").append(details.substr(1));
        return {std::move(receipt), nullptr};
    } catch (const std::exception&) {
        return {{}, "early_catalog_mount_io_failed"};
    }
}

int early_catalog(lua_State* state) {
    if (lua_gettop(state) != 0) return error_result(state, "unexpected_arguments");
    static const auto proof = read_early_armor_mount();
    if (proof.error) return error_result(state, proof.error);
    lua_pushlstring(state, proof.receipt.data(), proof.receipt.size());
    return 1;
}

bool effective_legacy_dependency(const std::filesystem::path& root, const LegacyDependency& dep,
                                 publication::StoredRangeCache& stock) {
    using namespace publication;
    const auto path = root / dep.path;
    const auto file = GetFileAttributesW(path.c_str());
    if (file != INVALID_FILE_ATTRIBUTES) {
        const auto raw = no_redirected_ancestors(root, dep.path) ? read_log_prefix(path, 64 * 1024 * 1024) : std::nullopt;
        if (!raw || sha256({reinterpret_cast<const uint8_t*>(raw->data()), raw->size()}) != dep.digest) return false;
    } else {
        const auto failure = GetLastError();
        if (failure != ERROR_FILE_NOT_FOUND && failure != ERROR_PATH_NOT_FOUND) return false;
        const auto proof = std::find_if(legacy_stock_proofs.begin(), legacy_stock_proofs.end(), [&](const auto& item) {
            return item.path == dep.path && item.digest == dep.digest;
        });
        if (proof == legacy_stock_proofs.end() || !stock.verify(proof->path,
                {proof->archive, proof->offset, proof->stored_bytes, proof->stored_digest})) return false;
    }
    const auto key = pak::key(dep.path);
    pak::Conflicts conflicts;
    return stock.root_is_current() && !pak::scan(root, {key}, global_official_paks, conflicts, stock.verified()) &&
        !conflicts.custom.contains(key) && !conflicts.changed.contains(key);
}

const char* stage_legacy_pair(std::string_view descriptor, std::string_view gear, std::string_view visual,
                              std::span<const std::string_view> payloads) {
    if (descriptor.empty() || descriptor.size() > 128 * 1024 || gear.size() < 48 || gear.size() > 128 * 1024 ||
        visual.size() < 48 || visual.size() > 128 * 1024 ||
        std::memcmp(gear.data(), "USR\0", 4) != 0 || std::memcmp(visual.data(), "USR\0", 4) != 0)
        return "invalid_legacy_pair_size_or_magic";
    std::lock_guard<std::mutex> guard(session.mutex);
    if (session.stage != Stage::frozen || session.material_failure) return "legacy_plan_not_frozen";
    try {
        const auto record = Json::parse(descriptor);
        if (record.at("schema") != "wmp.legacy-stage.v1" || record.at("kind") != "legacy_uniform")
            return "unsupported_legacy_material_kind";
        const auto key = asset_key(record.at("asset").get<std::string>());
        const auto* item = find_template(key);
        const auto& actor = record.at("npc").get_ref<const std::string&>();
        const auto& canonical = record.at("canonical").get_ref<const std::string&>();
        const auto selected = record.find("native_route");
        const legacy_native::Route* native_route = nullptr;
        if (selected != record.end()) {
            if (*selected != "cross_gender_preserve_native") return "unsupported_legacy_native_route";
            native_route = legacy_native::find(key, record.at("archive_sha256").get_ref<const std::string&>());
            if (!native_route || !legacy_native::matches(*native_route, record)) return "legacy_native_route_unverified";
        }
        if (!item || item->status != "structural" || item->npc.empty() || !item->source_visual.empty() || actor != item->npc ||
            (canonical != item->canonical && canonical != item->npc) ||
            (native_route ? item->gender != 0 || item->core != native_route->core : record.at("gender") != item->gender) ||
            record.at("native_visual_sha256") != hex_digest(item->original_visual_digest) ||
            publication::normalized_path(record.at("private_equipment").get_ref<const std::string&>()) !=
                publication::normalized_path(item->private_equipment)) return "legacy_template_identity_mismatch";
        const auto plan = Json::parse(session.plan);
        const auto& states = plan.at("states");
        const auto planned = std::find_if(states.begin(), states.end(), [&](const Json& row) {
            return row.contains("asset") && asset_key(row.at("asset").get<std::string>()) == key;
        });
        if (planned == states.end() || !planned->contains("material_source")) return "legacy_plan_source_mismatch";
        const auto& source = planned->at("material_source");
        if (!legacy_source(source) || source.at("kind") != "legacy_uniform" || source.at("sha256") != record.at("archive_sha256") ||
            planned->at("npc") != record.at("npc") || planned->at("canonical") != record.at("canonical") ||
            planned->at("outfit") != record.at("outfit") || planned->at("gender") != record.at("gender") ||
            planned->at("slots") != record.at("slots")) return "legacy_plan_source_mismatch";
        const auto gear_bytes = std::span(reinterpret_cast<const uint8_t*>(gear.data()), gear.size());
        const auto visual_bytes = std::span(reinterpret_cast<const uint8_t*>(visual.data()), visual.size());
        const auto gear_digest = sha256(gear_bytes);
        const auto visual_digest = sha256(visual_bytes);
        if (!gear_digest || !visual_digest || record.at("equipment_sha256") != hex_digest(*gear_digest) ||
            record.at("visual_sha256") != hex_digest(*visual_digest) ||
            !paired_visual_reference(visual_bytes, item->private_equipment)) return "legacy_pair_hash_or_reference_mismatch";
        const auto& dependencies = record.at("dependencies");
        if (!dependencies.is_array() || dependencies.size() != 5) return "legacy_effective_dependencies_unverified";
        const auto& extra = record.at("extra_slot");
        const auto& weapon = record.at("weapon");
        if (!extra.is_array() || extra.size() != 3 || !extra[0].is_boolean() || !extra[1].is_number_integer() ||
            !extra[2].is_number_integer() || !weapon.is_object() || !weapon.at("_IsInstantiate").is_boolean() ||
            !weapon.at("_WpType").is_number_integer() || !weapon.at("_WeaponID").is_number_integer() ||
            weapon.at("_CustomPartsConditionList") != 0) return "invalid_legacy_equipment_metadata";
        const auto* weapon_proof = legacy_weapon_proof(*gear_digest);
        if (!weapon_proof || weapon.at("_IsInstantiate") != weapon_proof->instantiated ||
            weapon.at("_WeaponID") != weapon_proof->id || weapon.at("_WpType") != weapon_proof->type_index ||
            weapon.at("_CustomPartsConditionList") != weapon_proof->condition_count)
            return "legacy_typed_weapon_proof_unavailable";
        auto staged = std::make_unique<LegacyStage>();
        const auto members = record.find("auxiliary");
        if (members != record.end()) {
            if (!members->is_array() || members->size() != payloads.size() || payloads.size() < 2 || payloads.size() > 8)
                return "invalid_legacy_auxiliary_group";
            const auto owner = publication::detail::segments(item->private_equipment);
            bool prefab = false, mdf = false;
            for (size_t i = 0; i < payloads.size(); ++i) {
                const auto& member = (*members)[i];
                const auto& path = member.at("path").get_ref<const std::string&>();
                const auto digest = parse_digest(member.at("sha256").get_ref<const std::string&>());
                const auto bytes = std::span(reinterpret_cast<const uint8_t*>(payloads[i].data()), payloads[i].size());
                const auto nodes = publication::detail::segments(path);
                if (!digest || !publication::detail::check_auxiliary(owner, nodes, {path, bytes, *digest}, i))
                    return "legacy_auxiliary_identity_or_hash_invalid";
                const bool is_prefab = path.ends_with(".pfb.18");
                if (member.at("kind") != (is_prefab ? "prefab" : "mdf")) return "legacy_auxiliary_kind_mismatch";
                prefab |= is_prefab;
                mdf |= !is_prefab;
                staged->auxiliary.push_back({path, Bytes(bytes.begin(), bytes.end()), *digest});
            }
            if (!prefab || !mdf) return "invalid_legacy_auxiliary_group";
        } else if (!payloads.empty()) return "invalid_legacy_auxiliary_group";
        std::unordered_set<std::string> seen;
        for (size_t i = 0; i < dependencies.size(); ++i) {
            const auto& dep = dependencies[i];
            const auto& path = dep.at("path").get_ref<const std::string&>();
            const auto digest = parse_digest(dep.at("sha256").get_ref<const std::string&>());
            if (!exact_legacy_dependency(path) || !digest || !seen.insert(path).second)
                return "legacy_effective_dependencies_unverified";
            staged->dependencies[i] = {path, *digest};
        }
        const auto index = static_cast<size_t>(item - global_templates.data());
        if (const auto& previous = session.staged_legacy[index]) {
            const auto same_aux = std::equal(previous->auxiliary.begin(), previous->auxiliary.end(),
                staged->auxiliary.begin(), staged->auxiliary.end(), [](const auto& a, const auto& b) {
                    return a.path == b.path && a.digest == b.digest;
                });
            return previous->equipment_digest == gear_digest && previous->visual_digest == visual_digest && same_aux ? nullptr :
                "legacy_pair_already_staged";
        }
        if (session.materials) return "legacy_materialization_already_started";
        staged->equipment.assign(gear_bytes.begin(), gear_bytes.end());
        staged->visual.assign(visual_bytes.begin(), visual_bytes.end());
        staged->equipment_digest = *gear_digest;
        staged->visual_digest = *visual_digest;
        staged->extra_slot = extra;
        staged->weapon = weapon;
        staged->weapon_value = Json{{"instantiated", weapon_proof->instantiated}, {"id", weapon_proof->id},
                                    {"type", weapon_proof->type_value}, {"custom_count", weapon_proof->condition_count}};
        staged->native_route = native_route;
        session.staged_legacy[index] = std::move(staged);
        return nullptr;
    } catch (const std::bad_alloc&) {
        return "legacy_staging_allocation_failed";
    } catch (const Json::exception&) {
        return "invalid_legacy_stage_record";
    }
}

int stage_legacy(lua_State* state) {
    const auto argc = lua_gettop(state);
    if ((argc != 3 && argc != 4) || lua_type(state, 1) != LUA_TSTRING || lua_type(state, 2) != LUA_TSTRING ||
        lua_type(state, 3) != LUA_TSTRING) return error_result(state, "legacy_pair_strings_required");
    std::array<std::string_view, 8> payloads;
    size_t count = 0;
    if (argc == 4) {
        if (lua_type(state, 4) != LUA_TTABLE) return error_result(state, "legacy_auxiliary_array_required");
        count = lua_rawlen(state, 4);
        if (count < 2 || count > payloads.size()) return error_result(state, "invalid_legacy_auxiliary_group");
        lua_pushnil(state);
        size_t entries = 0;
        while (lua_next(state, 4) != 0) {
            const auto index = lua_tointeger(state, -2);
            if (!lua_isinteger(state, -2) || index < 1 || static_cast<uint64_t>(index) > count || lua_type(state, -1) != LUA_TSTRING)
                return error_result(state, "legacy_auxiliary_array_required");
            payloads[static_cast<size_t>(index) - 1] = argument(state, -1);
            ++entries;
            lua_pop(state, 1);
        }
        if (entries != count) return error_result(state, "legacy_auxiliary_array_required");
    }
    if (const auto* failure = stage_legacy_pair(argument(state, 1), argument(state, 2), argument(state, 3),
                                                std::span(payloads).first(count)))
        return error_result(state, failure);
    lua_pushboolean(state, 1);
    return 1;
}

const char* stage_author_state(std::string_view asset) {
    std::lock_guard<std::mutex> guard(session.mutex);
    if (session.stage != Stage::frozen || session.materials || session.material_failure) return "author_graph_plan_not_open";
    try {
        const auto key = asset_key(std::string(asset));
        const auto* item = find_template(key);
        if (!item || item->status != "structural" || !item->source_visual.empty() ||
            item->requires_runtime_size || item->gender != 0 || item->core < 1 || item->core > 4)
            return "author_graph_source_structure_unverified";
        const auto index = static_cast<size_t>(item-global_templates.data());
        if (session.staged_authors[index]) return nullptr;
        const auto plan = Json::parse(session.plan);
        const auto& states = plan.at("states");
        const auto planned = std::find_if(states.begin(),states.end(),[&](const Json& row) {
            return asset_key(row.at("asset").get<std::string>()) == key;
        });
        if (planned == states.end() || !planned->contains("material_source")) return "author_graph_plan_source_mismatch";
        const auto& origin = planned->at("material_source");
        if (!legacy_source(origin) || origin.at("kind") != "author_graph" || planned->at("gender") != 1)
            return "author_graph_plan_source_mismatch";
        const auto& archive = origin.at("sha256").get_ref<const std::string&>();
        const auto base = "reframework/data/WildsMakeoverProject/AuthorGraphs/" + archive;
        publication::StartupAccess startup;
        if (const auto* failure = publication::inspect_startup(startup,{})) return failure;
        const auto relative = base + "/manifest.json";
        const auto text = author_graph::read_author_file(startup.root,relative,8 * 1024 * 1024);
        if (!text) return "author_graph_manifest_unavailable";
        const auto manifest = Json::parse(*text);
        const auto& candidates = manifest.at("states");
        if (manifest.at("schema") != "wmp.author-equipment.v1" || manifest.at("archive_sha256") != archive ||
            !candidates.is_array() || candidates.size() > global_templates.size())
            return "invalid_author_graph_manifest";
        const Json* record = nullptr;
        for (const auto& candidate : candidates) {
            if (asset_key(candidate.at("asset").get<std::string>()) != key) continue;
            if (record) return "author_graph_duplicate_state";
            record = &candidate;
        }
        if (!record || record->at("npc") != planned->at("npc") || record->at("canonical") != planned->at("canonical") ||
            record->at("npc").get_ref<const std::string&>() != item->npc ||
            record->at("canonical").get_ref<const std::string&>() != item->canonical ||
            record->at("outfit") != planned->at("outfit") || record->at("gender") != 1 ||
            record->at("unique") != true ||
            record->at("core") != item->core + 4 || record->at("slots") != planned->at("slots") ||
            record->at("source_visual_sha256") != hex_digest(item->original_visual_digest) ||
            record->at("source_equipment_sha256") != hex_digest(item->layout.digest) ||
            publication::normalized_path(record->at("equipment").get_ref<const std::string&>()) !=
                publication::normalized_path(item->private_equipment))
            return "author_graph_state_or_equipment_mismatch";
        Outfit slots{};
        const auto& pairs = planned->at("slots");
        if (!pairs.is_array() || pairs.size() != slots.size()) return "invalid_author_graph_slots";
        for (size_t i=0; i<slots.size(); ++i) {
            if (!pairs[i].is_array() || pairs[i].size() != 2 || !pairs[i][0].is_number_integer() || !pairs[i][1].is_number_integer())
                return "invalid_author_graph_slots";
            slots[i] = {pairs[i][0].get<int32_t>(),pairs[i][1].get<int32_t>()};
        }
        auto staged = std::make_unique<author_graph::Material>();
        staged->helper = record->at("helper").get<std::string>();
        staged->appearance = record->at("appearance").get<std::string>();
        staged->core = record->at("core").get<int32_t>();
        staged->fixed_id = record->at("fixed_id").get<int32_t>();
        if (std::none_of(std::begin(parent_relay::native_owners),std::end(parent_relay::native_owners),[&](const auto& owner) {
                return owner.asset == item->asset && owner.npc == item->npc && owner.fixed_id == staged->fixed_id;
            })) return "author_graph_fixed_id_unverified";
        const auto& visual = record->at("visual");
        auto visual_bytes = author_graph::read_member(startup.root,base,visual);
        if (!visual_bytes) return "author_graph_visual_unreadable";
        if (!author_graph::visual_contract(*visual_bytes,1,staged->core,item->private_equipment,
                staged->helper,staged->appearance,visual.at("body_layout").at("prefab_ref_offset").get<size_t>(),
                visual.at("body_layout").at("prefab_path_offset").get<size_t>())) return "author_graph_visual_structure_mismatch";
        staged->visual = std::move(*visual_bytes);
        const auto visual_digest = sha256(staged->visual);
        if (!visual_digest) return "author_graph_resource_hash_failed";
        staged->visual_digest = *visual_digest;
        const auto& resources = record->at("resources");
        const auto owner = publication::detail::segments(item->private_equipment);
        if (!resources.is_array() || resources.size() < 4 || resources.size() > 100) return "invalid_author_graph_resources";
        bool helper = false, appearance = false, equip = false;
        size_t total_bytes = staged->visual.size();
        for (const auto& resource : resources) {
            const auto& path = resource.at("path").get_ref<const std::string&>();
            const auto normalized = publication::normalized_path(path);
            const auto& role = resource.at("role").get_ref<const std::string&>();
            auto raw = author_graph::read_member(startup.root,base,resource);
            if (!raw || raw->size() > 64 * 1024 * 1024 - total_bytes) return "author_graph_resource_unreadable";
            total_bytes += raw->size();
            const auto digest = sha256(*raw);
            if (!digest) return "author_graph_resource_hash_failed";
            if (role == "equipment") {
                if (equip || normalized != publication::normalized_path(item->private_equipment) ||
                    author_graph::author_equipment(item->neutral,item->layout,slots) != raw)
                    return "author_graph_original_armament_not_preserved";
                equip = true;
                staged->equipment = std::move(*raw);
                staged->equipment_digest = *digest;
                continue;
            }
            if (!publication::detail::check_author_member(owner,publication::detail::segments(path),
                    {path,*raw,*digest},staged->files.size())) return "author_graph_private_path_or_type_mismatch";
            if (normalized == publication::normalized_path(staged->helper)) {
                if (helper || !author_graph::template_helper(*raw)) return "author_graph_helper_template_missing";
                helper = true;
            }
            if (normalized == publication::normalized_path(staged->appearance)) {
                if (appearance || !author_graph::female_appearance(*raw)) return "author_graph_character_edit_type_mismatch";
                appearance = true;
            }
            staged->files.push_back({path,std::move(*raw),*digest});
        }
        if (!helper || !appearance || !equip || !author_graph::private_group_closed(*staged,item->private_equipment) ||
            !author_graph::owns_private_references(staged->visual,*staged,item->private_equipment))
            return "author_graph_private_closure_unverified";
        for (const auto& resource : staged->files)
            if (!author_graph::owns_private_references(resource.bytes,*staged,item->private_equipment))
                return "author_graph_foreign_private_reference";
        staged->original_paths = record->at("source_paths").get<std::vector<std::string>>();
        staged->source_members = manifest.at("source_members").get<std::vector<std::string>>();
        const auto original_visual = publication::normalized_path(item->asset);
        if (staged->original_paths.empty() || staged->original_paths.size() > 128 || staged->source_members.empty() ||
            std::none_of(staged->original_paths.begin(),staged->original_paths.end(),[&](const auto& path) {
                return publication::normalized_path(path) == original_visual;
            })) return "author_graph_legacy_paths_missing";
        staged->dependencies = record->at("dependencies");
        const auto armament = author_graph::read_armament(staged->equipment, item->author_armament);
        if (!armament) return "author_graph_armament_layout_unverified";
        if (!author_graph::matches_armament(*armament, record->at("sixth_slot"), record->at("weapon")))
            return "author_graph_armament_mismatch";
        staged->extra_slot = armament->sixth_slot;
        staged->weapon = armament->weapon;
        if (!staged->dependencies.is_array() || staged->dependencies.empty())
            return "author_graph_dependencies_unverified";
        if (!author_graph::verified_texture_references(startup.root,base,*staged))
            return "author_graph_texture_reference_unverified";
        session.staged_authors[index] = std::move(staged);
        return nullptr;
    } catch (const std::exception&) {
        return "author_graph_stage_failed";
    }
}

int stage_author(lua_State* state) {
    const auto asset = argument(state,1);
    if (lua_gettop(state) != 1 || asset.empty()) return error_result(state,"author_graph_asset_required");
    if (const auto* failure = stage_author_state(asset)) return error_result(state,failure);
    lua_pushboolean(state,1);
    return 1;
}

int verify_legacy_dependency(lua_State* state) {
    if (lua_gettop(state) != 2) return error_result(state, "legacy_dependency_arguments_required");
    const auto path = argument(state, 1);
    const auto digest = parse_digest(argument(state, 2));
    if (!exact_legacy_dependency(path) || !digest) return error_result(state, "legacy_dependency_identity_invalid");
    try {
        publication::StartupAccess startup;
        if (const auto* failure = publication::inspect_startup(startup, {})) return error_result(state, failure);
        publication::StoredRangeCache stock(startup.root, global_official_paks);
        if (!effective_legacy_dependency(startup.root, {std::string(path), *digest}, stock))
            return error_result(state, "legacy_effective_dependency_mismatch");
    } catch (const std::exception&) {
        return error_result(state, "legacy_dependency_io_exception");
    }
    lua_pushboolean(state, 1);
    return 1;
}

bool effective_author_range(publication::StoredRangeCache& cache, std::string_view path, const Json& source) {
    const auto& archive = source.at("archive").get_ref<const std::string&>();
    const auto stored = parse_digest(source.at("stored_sha256").get_ref<const std::string&>());
    const auto exact = std::find_if(early_armor::directories.begin(),early_armor::directories.end(),
      [&](const auto& item) { return item.archive == archive; });
    return stored && exact != early_armor::directories.end() && cache.verify(path,
        {archive, source.at("offset").get<uint64_t>(), source.at("packed_bytes").get<uint64_t>(), *stored});
}

const parent_relay::Route* relay_for(std::string_view asset) {
    const auto entry = std::find_if(std::begin(parent_relay::routes), std::end(parent_relay::routes),
        [&](const auto& route) { return route.asset == asset; });
    return entry == std::end(parent_relay::routes) ? nullptr : &*entry;
}

bool relay_face_owner(const GlobalStateTemplate& state, const face_material::Generated& generated,
                      int32_t fixed_id) {
    const auto* source = generated.model;
    return source && source->fixed_id == fixed_id && source->asset == state.asset &&
        source->npc == state.npc && source->canonical == state.canonical &&
        source->original_visual == state.original_visual_digest && source->private_equipment == state.private_equipment;
}

struct CompositeRelaySelection {
    const composite_relay::Cohort* route{};
    const composite_relay::State* state{};
    uint8_t bit{};
};

bool supports_prepared_setup(size_t index) {
    const auto& materials = *session.materials;
    return !materials.legacy[index] && !materials.authors[index] && !materials.small[index];
}

const composite_relay::Variant* composite_variant(const composite_relay::Cohort& route, unsigned mask) {
    if (!mask || mask > route.variants.size() || route.variants[mask - 1].mask != mask) return nullptr;
    return &route.variants[mask - 1];
}

std::vector<CompositeRelaySelection> composite_relay_picks(
        const publication::StartupAccess& startup, bool initial,
        std::span<const face_material::Generated* const> selected_faces,
        std::vector<const char*>& withheld, std::vector<const char*>& closed_entrances,
        std::vector<std::vector<std::string_view>>& setup_dependencies, publication::StoredRangeCache& stock) {
    using publication::normalized_path;
    std::vector<CompositeRelaySelection> picks(global_templates.size());
    for (const auto& route : composite_relay::routes) {
        const auto directory = (startup.root / std::filesystem::path(route.states.front().asset)).parent_path();
        const auto attributes = GetFileAttributesW(directory.c_str());
        if (attributes == INVALID_FILE_ATTRIBUTES || !(attributes & FILE_ATTRIBUTE_DIRECTORY) ||
                (attributes & FILE_ATTRIBUTE_REPARSE_POINT)) continue;
        const auto observed = [&](std::string_view resource) {
            return startup.observed.contains(normalized_path(resource));
        };
        const auto& parents = route.variants.back().parents;
        const auto parent_seen = [&](bool partner) {
            return std::any_of(parents.begin(), parents.end(), [&](const auto& parent) {
                return parent.partner == partner && (observed(parent.source) || observed(parent.path));
            });
        };
        const bool common_lookup = parent_seen(false), partner_lookup = parent_seen(true);
        std::optional<bool> stock_verified;
        for (size_t n = 0; n < route.states.size(); ++n) {
            const auto& state = route.states[n];
            const auto entry = std::find_if(global_templates.begin(), global_templates.end(),
                [&](const auto& row) { return row.asset == state.asset; });
            if (entry == global_templates.end()) continue;
            const auto i = static_cast<size_t>(std::distance(global_templates.begin(), entry));
            if (session.materials->equipment[i].empty() || session.materials->legacy[i] ||
                (!route.catalog.empty() && (selected_faces[i] || session.materials->authors[i] ||
                                           session.materials->preserved[i] || session.materials->small[i] ||
                                           session.materials->sizes[i]))) continue;
            const auto* preserve = session.materials->preserved[i];
            const auto* face = selected_faces[i];
            if (face && !relay_face_owner(*entry, *face, route.fixed_id)) {
                withheld[i] = "composite_parent_relay_face_owner_unverified";
                continue;
            }
            if (preserve && (!preserve->keep_native_head || preserve->fixed_id != route.fixed_id)) continue;
            if (entry->npc != route.npc || entry->original_visual_digest != state.stock_visual ||
                     entry->private_equipment != state.equipment || !entry->source_visual.empty() ||
                     !entry->parents.empty() || (session.materials->authors[i] &&
                         session.materials->authors[i]->fixed_id != route.fixed_id))
                withheld[i] = "composite_parent_relay_actor_unverified";
            else {
                if (!stock_verified) {
                    std::vector<std::string_view> paths(route.stock_paths.begin(), route.stock_paths.end());
                    for (const auto& member : route.states) paths.push_back(member.asset);
                    if (!route.catalog.empty()) paths.push_back(route.catalog);
                    stock_verified = stock.verify(route.stock, paths);
                }
                if (!*stock_verified) withheld[i] = "composite_parent_relay_stock_unverified";
                else if (!initial || common_lookup || (state.partner && partner_lookup) ||
                         observed(state.asset) || observed(state.visual)) {
                    const auto* reason = initial ? "composite_parent_relay_lookup_already_observed" :
                        "composite_parent_relay_initial_preparation_closed";
                    if (!supports_prepared_setup(i)) withheld[i] = reason;
                    else {
                        closed_entrances[i] = reason;
                        for (const auto path : route.stock_paths)
                            if (path != state.asset) setup_dependencies[i].push_back(path);
                    }
                } else picks[i] = {&route, &state, static_cast<uint8_t>(1u << n)};
            }
        }
    }
    return picks;
}

struct CompositeRelayInputs {
    struct VariantStorage {
        std::vector<publication::ParentResource> parents;
        std::vector<std::string_view> sources;
    };
    std::vector<std::string_view> basis;
    std::vector<VariantStorage> storage;
    std::vector<publication::RelayCohortVariant> owned_variants;
};

void prepare_composite_relays(std::span<publication::Resource> requests, std::span<const size_t> request_indices,
        std::span<const CompositeRelaySelection> picks, std::vector<CompositeRelayInputs>& inputs) {
    inputs.reserve(composite_relay::routes.size());
    for (const auto& route : composite_relay::routes) {
        size_t leader = std::string_view::npos;
        unsigned available = 0;
        for (size_t i = 0; i < picks.size(); ++i) {
            if (picks[i].route != &route || request_indices[i] >= requests.size()) continue;
            if (leader == std::string_view::npos) leader = request_indices[i];
            available |= picks[i].bit;
        }
        if (!available) continue;
        auto& input = inputs.emplace_back();
        for (const auto& member : route.states) input.basis.push_back(member.asset);
        input.storage.reserve(route.variants.size());
        for (const auto& variant : route.variants) {
            if ((variant.mask & available) != variant.mask) continue;
            auto& backing = input.storage.emplace_back();
            for (const auto& parent : variant.parents)
                backing.parents.push_back({{parent.path, parent.bytes, parent.digest}, parent.private_owned,
                                          parent.source});
            const bool partner = std::any_of(variant.parents.begin(), variant.parents.end(),
                                            [](const auto& parent) { return parent.partner; });
            for (const auto source : route.stock_paths) {
                if ((!partner && (source.starts_with("natives/STM/GameDesign/NPC/Partner/") ||
                                  source.find("/NpcPartnerPackages_") != std::string_view::npos)) ||
                    std::any_of(route.states.begin(), route.states.end(), [&](const auto& member) {
                        return member.asset == source || member.gear == source;
                    }) || std::any_of(variant.parents.begin(), variant.parents.end(), [&](const auto& parent) {
                        return parent.path == source || (parent.private_owned && parent.source == source);
                    })) continue;
                backing.sources.push_back(source);
            }
            input.owned_variants.push_back({static_cast<uint8_t>(variant.mask), backing.parents, backing.sources});
        }
        requests[leader].relay_cohort_members = input.basis;
        requests[leader].relay_cohort_variants = input.owned_variants;
    }
}

const char* publish_files(bool initial_preparation, const face_material::LiveFaceTypes& live_types) {
    using namespace publication;
    const auto started = std::chrono::steady_clock::now();
    const auto elapsed = [](auto from, auto to) {
        return std::chrono::duration_cast<std::chrono::microseconds>(to - from).count();
    };
    const auto& equipment = session.materials->equipment;
    std::unordered_set<std::string> wanted;
    for (size_t i = 0; i < global_templates.size(); ++i) {
        if (!equipment[i].empty()) {
            wanted.insert(normalized_path(global_templates[i].asset));
            if (const auto* catalog = shared_catalog::find(global_templates[i].asset))
                for (const auto path : catalog->lookups) wanted.insert(normalized_path(path));
            if (const auto* route = relay_for(global_templates[i].asset)) {
                wanted.insert(normalized_path(route->visual));
                wanted.insert(normalized_path(route->parent));
            }
            const auto& face = session.materials->faces[i];
            const auto* small = session.materials->small[i];
            wanted.insert(normalized_path(face ? std::string_view(face->equipment) :
                                         small ? small->equipment : global_templates[i].private_equipment));
            if (face) wanted.insert(normalized_path(face->face));
            if (const auto* legacy = session.materials->legacy[i])
                for (const auto& file : legacy->auxiliary) wanted.insert(normalized_path(file.path));
            if (const auto* author = session.materials->authors[i])
                for (const auto& file : author->files) wanted.insert(normalized_path(file.path));
            for (const auto& parent : global_templates[i].parents) {
                wanted.insert(normalized_path(parent.source));
                wanted.insert(normalized_path(parent.destination));
            }
        }
    }
    for (const auto& route : composite_relay::routes) {
        if (std::none_of(route.states.begin(), route.states.end(), [&](const auto& state) {
                return wanted.contains(normalized_path(state.asset));
            })) continue;
        for (const auto& entry : route.states) wanted.insert(normalized_path(entry.visual));
        for (const auto& parent : route.variants.back().parents) {
            wanted.insert(normalized_path(parent.source));
            wanted.insert(normalized_path(parent.path));
        }
    }
    for (const auto& route : settlement_prefab::routes) wanted.insert(normalized_path(route.path));
    StartupAccess startup;
    const auto inspect_started = std::chrono::steady_clock::now();
    if (const char* failure = inspect_startup(startup, wanted)) return failure;
    const auto requests_started = std::chrono::steady_clock::now();
    if (!global_template_owners_verified) return "source_ownership_unverified";
    std::vector<Resource> requests;
    std::vector<std::vector<Companion>> companions(global_templates.size());
    std::vector<std::vector<ParentResource>> parents(global_templates.size());
    std::vector<const parent_relay::Route*> relays(global_templates.size());
    std::vector<const shared_catalog::Route*> catalog_relays(global_templates.size());
    StoredRangeCache stock(startup.root, global_official_paks);
    std::array<std::optional<bool>, std::size(shared_catalog::bands)> catalog_stock;
    std::vector<std::string_view> catalog_paths;
    const auto verify_catalog_band = [&](std::size_t ordinal) {
        auto& verified = catalog_stock[ordinal];
        if (!verified) {
            if (catalog_paths.empty()) {
                for (const auto& route : shared_catalog::routes) {
                    catalog_paths.push_back(route.source);
                    catalog_paths.insert(catalog_paths.end(), route.sources.begin(), route.sources.end());
                    catalog_paths.insert(catalog_paths.end(), route.lookups.begin(), route.lookups.end());
                }
            }
            verified = stock.verify_any(shared_catalog::bands[ordinal], catalog_paths);
        }
        return *verified;
    };
    std::vector<std::vector<std::string_view>> face_dependencies(global_templates.size());
    std::vector<std::vector<std::string_view>> author_source_paths(global_templates.size());
    std::vector<std::vector<std::string_view>> author_dependencies(global_templates.size());
    std::vector<std::vector<std::string_view>> size_relay_dependencies(global_templates.size());
    std::vector<std::vector<std::string_view>> setup_dependencies(global_templates.size());
    std::vector<size_t> registry_to_request(global_templates.size(), std::string_view::npos);
    std::vector<const char*> withheld(global_templates.size());
    std::vector<const char*> closed_entrances(global_templates.size());
    requests.reserve(session.materials->count);
    std::optional<bool> legacy_native_inputs;
    std::map<Digest, std::optional<face_material::PublishedFace>> prepared_faces;
    std::vector<const face_material::Generated*> selected_faces(global_templates.size());
    for (size_t i = 0; i < global_templates.size(); ++i) {
        const auto& candidate = session.materials->faces[i];
        if (!candidate) continue;
        const auto& model = *candidate->model;
        if (!model.recipient_graph.empty()) {
            if (session.staged_faces[i].face.empty()) continue;
            const auto& item = global_templates[i];
            auto& dependencies = face_dependencies[i];
            if (early_face::recipient_dependencies(stock, model, female_face::stock,
                    dependencies, item.source_visual.empty() ? item.asset : item.source_visual)
                || !early_face::verified_stored(stock, hunter_heads::prefab_path, hunter_heads::stock)) {
                dependencies.clear();
                continue;
            }
        }
        selected_faces[i] = &*candidate;
    }
    const auto composite = composite_relay_picks(startup, initial_preparation, selected_faces, withheld,
        closed_entrances, setup_dependencies, stock);
    author_graph::DependencyCache author_sources;
    const auto& author_reads = author_sources.reads;
    for (size_t i = 0; i < global_templates.size(); ++i) {
        if (equipment[i].empty() || withheld[i]) continue;
        const auto& item = global_templates[i];
        const auto* face = selected_faces[i];
        const auto* legacy = session.materials->legacy[i];
        const auto* preserve = session.materials->preserved[i];
        const auto* author = session.materials->authors[i];
        const auto& group = composite[i];
        const bool setup_input = supports_prepared_setup(i);
        const auto close_entrance = [&](const char* reason) {
            if (setup_input) {
                if (!closed_entrances[i]) closed_entrances[i] = reason;
                return false;
            }
            withheld[i] = reason;
            return true;
        };
        const auto* catalog = shared_catalog::find(item.asset);
        if (catalog) {
            catalog_relays[i] = catalog;
            if (!initial_preparation || std::any_of(catalog->lookups.begin(), catalog->lookups.end(), [&](const auto key) {
                    return startup.observed.contains(normalized_path(key));
                })) {
                if (close_entrance(initial_preparation ? "shared_catalog_lookup_already_observed" :
                        "shared_catalog_initial_preparation_closed")) continue;
            }
            const auto* authored_face = (face || preserve) ? find_shared_actor_face(item) : nullptr;
            // A hunter-head variant is generated from the same sealed actor
            // and source VisualSetting. Its template has a distinct address.
            const bool catalog_face = authored_face && authored_face->catalog &&
                (!face || face->model == &authored_face->face ||
                 (authored_face->has_visible_head && face->model == find_hunter_head(item))) &&
                (!preserve || preserve == &authored_face->visible);
            const bool pooled_face = face && !face->model->recipient_graph.empty() && matches_face_target(item, *face->model);
            if (((face || preserve) && !catalog_face && !pooled_face) || author || legacy || group.route || item.npc != catalog->npc ||
                item.source_visual != catalog->source || item.original_visual_digest != catalog->visual_digest ||
                item.private_equipment != catalog->equipment ||
                !std::all_of(catalog->stock.begin(), catalog->stock.end(), [&](const auto ordinal) {
                    return verify_catalog_band(ordinal);
                })) {
                withheld[i] = "shared_catalog_stock_or_material_unverified";
                continue;
            }
        }
        const auto* route = (group.route || closed_entrances[i]) ? nullptr : relay_for(item.asset);
        if (face && route && (route->variant >= 0 || !item.source_visual.empty())) route = nullptr;
        if (route) {
            const auto public_parent = (startup.root / std::filesystem::path(item.asset)).parent_path();
            const auto attr = GetFileAttributesW(public_parent.c_str());
            if (attr == INVALID_FILE_ATTRIBUTES || !(attr & FILE_ATTRIBUTE_DIRECTORY) ||
                (attr & FILE_ATTRIBUTE_REPARSE_POINT)) route = nullptr;
        }
        if (face && route && !relay_face_owner(item, *face, route->fixed_id)) {
            withheld[i] = "parent_relay_face_owner_unverified";
            continue;
        }
        if (route) {
            relays[i] = route;
            if (!initial_preparation || startup.observed.contains(normalized_path(route->parent)) ||
                startup.observed.contains(normalized_path(route->visual)) ||
                (face && startup.observed.contains(normalized_path(route->asset)))) {
                if (startup.observed.contains(normalized_path(route->visual))) {
                    withheld[i] = "private_visual_lookup_already_observed";
                    continue;
                }
                if (close_entrance(initial_preparation ? "parent_relay_lookup_already_observed" :
                        "parent_relay_initial_preparation_closed")) continue;
            }
            std::vector<std::string_view> paths{route->asset, route->visual, route->parent};
            paths.insert(paths.end(), route->sources.begin(), route->sources.end());
            if (item.npc != route->npc || item.original_visual_digest != route->visual_digest ||
                item.private_equipment != route->equipment || !stock.verify(route->stock, paths)) {
                withheld[i] = "parent_relay_stock_or_material_unverified";
                continue;
            }
        }
        const auto* size = session.materials->sizes[i];
        if (item.requires_runtime_size && !preserve && !size) {
            withheld[i] = "runtime_size_unverified";
            continue;
        }
        std::span<const std::string_view> retained_size_sources;
        if (size) {
            if (!initial_preparation || group.route ||
                (route && (route->variant >= 0 || size->fixed_id != route->fixed_id || size->asset != route->asset ||
                           size->actor != route->npc || size->source_digest != route->visual_digest))) {
                withheld[i] = "runtime_size_initial_route_unverified";
                continue;
            }
            if (!runtime_size::verify(stock, *size)) {
                withheld[i] = "runtime_size_official_inputs_changed";
                continue;
            }
            retained_size_sources = size->dependencies;
        }
        const auto* small = session.materials->small[i];
        if (size && route) {
            if (route->stock.size() < 2 || !runtime_size::remaining_relay_sources(
                    *size, route->sources, route->stock.subspan(2), size_relay_dependencies[i])) {
                withheld[i] = "runtime_size_relay_stock_conflict";
                continue;
            }
            retained_size_sources = std::span<const std::string_view>(size_relay_dependencies[i]);
        }
        if (small) {
            if (!initial_preparation || route || group.route || !item.source_visual.empty()) {
                withheld[i] = "small_wyverian_initial_direct_route_unverified";
                continue;
            }
            if (!small_wyverian::verify(stock, *small)) {
                withheld[i] = "small_wyverian_official_inputs_changed";
                continue;
            }
        }
        if (startup.observed.contains(normalized_path(item.asset))) {
            if (!item.source_visual.empty()) {
                withheld[i] = "private_visual_lookup_already_observed";
                continue;
            }
            if ((!face || setup_input) && close_entrance("target_lookup_already_observed")) continue;
        }
        if (startup.observed.contains(normalized_path(face ? std::string_view(face->equipment) :
                                                    small ? small->equipment : item.private_equipment)) ||
            (face && startup.observed.contains(normalized_path(face->face))) ||
            (legacy && std::any_of(legacy->auxiliary.begin(), legacy->auxiliary.end(), [&](const auto& file) {
                return startup.observed.contains(normalized_path(file.path));
            }))) {
            withheld[i] = "target_lookup_already_observed";
            continue;
        }
        if (std::any_of(item.parents.begin(), item.parents.end(), [&](const auto& parent) {
                return startup.observed.contains(normalized_path(parent.source)) ||
                       startup.observed.contains(normalized_path(parent.destination));
            }) && close_entrance("target_lookup_already_observed")) continue;
        if (preserve) {
            if (!initial_preparation) {
                withheld[i] = "preserved_native_initial_preparation_closed";
                continue;
            }
            std::vector<std::string_view> paths(preserve->effective_sources.begin(), preserve->effective_sources.end());
            paths.push_back(item.source_visual.empty() ? item.asset : item.source_visual);
            if (!stock.verify(preserve->stock, paths)) {
                withheld[i] = "preserved_native_stock_changed";
                continue;
            }
        }
        if (author) {
            if (!initial_preparation || std::any_of(author->files.begin(),author->files.end(),[&](const auto& file) {
                    return startup.observed.contains(normalized_path(file.path));
                })) {
                withheld[i] = "author_graph_initial_preparation_or_lookup_closed";
                continue;
            }
            bool valid = true;
            auto& dependencies = author_dependencies[i];
            for (const auto& dependency : author->dependencies) {
                if (!valid) break;
                valid = author_sources.verify(startup.root,dependency,[&](const auto& source) {
                    return effective_author_range(stock, dependency.at("path").get_ref<const std::string&>(), source);
                });
                if (dependency.at("provider") != "engine_reference")
                    dependencies.push_back(dependency.at("path").get_ref<const std::string&>());
            }
            if (!valid || dependencies.empty()) {
                withheld[i] = "author_graph_effective_dependencies_unverified";
                continue;
            }
        }
        const face_material::PublishedFace* published_face = nullptr;
        if (face) {
            if (session.staged_faces[i].face.empty()) {
                withheld[i] = session.materials->face_sources.is_array() && !session.materials->face_sources.empty() ?
                    "face_sources_pending" : "face_sources_empty";
                continue;
            }
            const auto& staged = session.staged_faces[i];
            const auto [wire, inserted] = prepared_faces.try_emplace(staged.digest);
            if (inserted) wire->second = face_material::prepare_face_for_game(staged, live_types);
            if (!wire->second) {
                withheld[i] = "face_game_serialized_layout_incompatible";
                continue;
            }
            published_face = &*wire->second;
            auto& dependencies = face_dependencies[i];
            if (preserve && preserve->keep_native_head) {
                // The actual official package, stock head and owner were verified above.
                dependencies.assign(preserve->effective_sources.begin(), preserve->effective_sources.end());
            } else if (small && !face->model->hunter_face_prefab.empty()) {
                dependencies.assign(small->dependencies.begin(), small->dependencies.end());
            } else if (face->model->whole_stock_donor && item.source_visual.empty()) {
                if (!size || size->retained_head.face.empty()) {
                    withheld[i] = "native_age_face_recipient_unverified";
                    continue;
                }
                // The retained head belongs to the verified size template. Use those
                // stock inputs for the face lease even when the donor is a capture.
                dependencies.assign(retained_size_sources.begin(), retained_size_sources.end());
                retained_size_sources = {};
            } else if (!face->model->recipient_graph.empty()) {
                // Optional recipients were validated before choosing the base
                // or generated VisualSetting for this process.
            } else if (const auto* failure = early_face::recipient_dependencies(
                           stock, *face->model,
                           item.source_visual.empty() ? std::span<const face_material::StoredSource>(native_face_stock) :
                               std::span<const face_material::StoredSource>(shared_actor_faces::stock),
                           dependencies, item.source_visual)) {
                withheld[i] = failure;
                continue;
            }
            if (!face->model->hunter_face_prefab.empty()) {
                const auto path = face->model->hunter_face_prefab == hunter_heads::male_prefab ?
                    hunter_heads::male_prefab_path : hunter_heads::prefab_path;
                if (!early_face::verified_stored(stock, path, hunter_heads::stock)) {
                    withheld[i] = "hunter_face_prefab_changed";
                    continue;
                }
                if (std::find(dependencies.begin(), dependencies.end(), path) == dependencies.end())
                    dependencies.push_back(path);
            }
        }
        if (legacy && legacy->native_route) {
            if (!legacy_native_inputs) legacy_native_inputs = legacy_native::effective_inputs(startup.root, stock);
            if (!*legacy_native_inputs) {
                withheld[i] = "legacy_native_face_voice_or_ownership_inputs_changed";
                continue;
            }
        } else if (legacy && !std::all_of(legacy->dependencies.begin(), legacy->dependencies.end(), [&](const auto& dep) {
            return effective_legacy_dependency(startup.root, dep, stock);
        })) {
            withheld[i] = "legacy_effective_dependencies_changed";
            continue;
        }
        const auto digest = sha256(equipment[i]);
        if (!digest) {
            withheld[i] = "material_hash_failed";
            continue;
        }
        registry_to_request[i] = requests.size();
        requests.push_back({group.state ? group.state->visual : route ? route->visual : item.asset,
                            face ? std::string_view(face->equipment) : small ? small->equipment : item.private_equipment,
                            face ? std::span<const uint8_t>(face->visual) :
                                legacy ? std::span<const uint8_t>(legacy->visual) :
                                author ? std::span<const uint8_t>(author->visual) : preserve ? preserve->visual :
                                size ? size->visual : small ? small->visual : item.visual,
                            equipment[i], face ? face->visual_digest : legacy ? legacy->visual_digest :
                                          author ? author->visual_digest : preserve ? preserve->visual_digest :
                                          size ? size->visual_digest : small ? small->visual_digest : item.visual_digest, *digest});
        requests.back().setup_input = setup_input;
        requests.back().setup_only = closed_entrances[i] != nullptr;
        if (preserve && !face) requests.back().required_stock = preserve->effective_sources;
        if (size) requests.back().required_stock = retained_size_sources;
        if (small && !face) requests.back().required_stock = small->dependencies;
        if (!setup_dependencies[i].empty()) {
            auto& dependencies = setup_dependencies[i];
            const auto required = requests.back().required_stock;
            dependencies.insert(dependencies.end(), required.begin(), required.end());
            requests.back().required_stock = dependencies;
        }
        if (author) {
            for (const auto& file : author->files) companions[i].push_back({file.path,file.bytes,file.digest});
            for (const auto& path : author->original_paths) author_source_paths[i].push_back(path);
            auto& request = requests.back();
            request.auxiliary = companions[i];
            request.author_helper = author->helper;
            request.author_appearance = author->appearance;
            request.author_source_paths = author_source_paths[i];
            request.author_dependencies = author_dependencies[i];
        }
        if (published_face) {
            auto& request = requests.back();
            request.face = published_face->bytes;
            request.face_path = face->face;
            request.face_sha256 = published_face->digest;
            request.generation = session.materials->face_generation;
            request.face_dependencies = face_dependencies[i];
        }
        if (legacy) {
            for (const auto& file : legacy->auxiliary) companions[i].push_back({file.path, file.bytes, file.digest});
            requests.back().auxiliary = companions[i];
        }
        if (group.route) {
            auto& request = requests.back();
            request.shared_original = item.asset;
            request.relay_cohort = group.route->npc;
            request.relay_catalog = group.route->catalog;
            if (!group.state->gear.empty() && !preserve) {
                request.required_stock = std::span{&group.state->gear, 1};
            }
        } else if (route) {
            parents[i].push_back({{route->parent, route->bytes, route->parent_digest}, false,
                                  face ? route->parent : std::string_view{}});
            requests.back().shared_original = route->asset;
            requests.back().parents = parents[i];
            requests.back().relay_sources = route->sources;
        } else if (!item.source_visual.empty()) {
            for (const auto& parent : item.parents)
                parents[i].push_back({{parent.destination, parent.bytes, parent.redirected_digest}, parent.private_owned, parent.source});
            requests.back().shared_original = item.source_visual;
            requests.back().parents = parents[i];
            if (catalog) {
                requests.back().relay_sources = catalog->sources;
                requests.back().shared_catalog_batch = true;
            }
        }
    }
    std::vector<CompositeRelayInputs> composite_inputs;
    prepare_composite_relays(requests, registry_to_request, composite, composite_inputs);
    std::vector<SettlementResource> settlements;
    auto settlement_entrances = Json::array();
    std::vector<std::size_t> submitted_settlements;
    for (const auto& route : settlement_prefab::routes) {
        Json entry{{"prefab", route.path}, {"state", route.state}, {"target", route.target}};
        const auto request = std::find_if(requests.begin(), requests.end(),
            [&](const auto& resource) { return resource.visual_path == route.state; });
        if (request == requests.end()) {
            entry["status"] = "owner_not_selected";
        } else if (request->setup_only || !initial_preparation || startup.observed.contains(normalized_path(route.path))) {
            entry["status"] = "prefab_lookup_closed";
        } else if (route.selector_digest && std::none_of(request->parents.begin(), request->parents.end(), [&](const auto& parent) {
                       return parent.private_owned && parent.asset.path == route.target && parent.asset.digest == *route.selector_digest;
                   })) {
            entry["status"] = "private_selector_unavailable";
        } else if (!stock.verify(route.path, route.stock)) {
            entry["status"] = "official_prefab_changed";
        } else {
            submitted_settlements.push_back(settlement_entrances.size());
            settlements.push_back({static_cast<std::size_t>(request - requests.begin()),
                                   {route.path, route.bytes, route.digest}});
        }
        settlement_entrances.push_back(std::move(entry));
    }
    if (!stock.root_is_current()) return "official_resource_directory_changed";
    auto publisher = std::make_unique<ProcessResourcePublisher>();
    const auto publisher_started = std::chrono::steady_clock::now();
    const auto outcome = requests.empty() ? Result{} : publisher->publish(startup.root, requests, global_official_paks, settlements, stock.verified());
    if (outcome.settlement_reasons.size() != submitted_settlements.size()) return "settlement_response_incomplete";
    for (std::size_t i = 0; i < submitted_settlements.size(); ++i) {
        const char* reason = outcome.settlement_reasons[i];
        auto& entry = settlement_entrances[submitted_settlements[i]];
        entry["status"] = reason ? "blocked" : "leased";
        if (reason) entry["reason"] = reason;
    }
    const auto receipt_started = std::chrono::steady_clock::now();
    if (outcome.reasons.size() != requests.size()) return "publisher_response_incomplete";
    auto rows = Json::array();
    for (size_t i = 0; i < global_templates.size(); ++i) {
        if (equipment[i].empty()) continue;
        const auto& item = global_templates[i];
        const auto* face = selected_faces[i];
        const auto* legacy = session.materials->legacy[i];
        const auto* preserve = session.materials->preserved[i];
        const auto* author = session.materials->authors[i];
        const auto* size = session.materials->sizes[i];
        const auto* small = session.materials->small[i];
        Json row{{"asset", item.asset}, {"private_equipment", face ? std::string_view(face->equipment) :
                                       small ? small->equipment : item.private_equipment},
                 {"visual_sha256", hex_digest(face ? face->visual_digest : legacy ? legacy->visual_digest :
                                               author ? author->visual_digest : preserve ? preserve->visual_digest :
                                               size ? size->visual_digest : small ? small->visual_digest : item.visual_digest)}};
        if (small) row["small_wyverian_native_gender"] = small->native_gender;
        auto reason = withheld[i];
        const auto req = registry_to_request[i];
        if (!reason && req < requests.size()) {
            reason = outcome.reasons[req];
            row["equipment_sha256"] = hex_digest(requests[req].equipment_sha256);
        }
        row["status"] = reason ? "blocked" : "leased";
        if (reason) row["reason"] = reason;
        if (!reason && req < requests.size() && requests[req].setup_input) {
            const auto& request = requests[req];
            row["setup_visual"] = request.shared_original.empty() ?
                detail::setup_visual_alias(request.equipment_path) : std::string(request.visual_path);
            if (closed_entrances[i]) row["public_entrance_closed"] = closed_entrances[i];
        }
        if (const auto& group = composite[i]; group.route) {
            const auto mask = req < outcome.relay_cohort_masks.size() ? outcome.relay_cohort_masks[req] : 0;
            const auto* variant = composite_variant(*group.route, mask);
            if ((!reason || mask) && (!variant || !(mask & group.bit)))
                return "publisher_composite_mask_unverified";
            if (variant) {
                row["route"] = "owned_composite_parent_relay";
                row["instance_visual"] = group.state->visual;
                row["fixed_id"] = group.route->fixed_id;
                row["cohort_mask"] = mask;
                if (!group.route->catalog.empty()) {
                    row["cohort_scope"] = group.route->catalog;
                    row["native_state"] = group.state->native_variant;
                }
                row["cohort_leader"] = req < outcome.relay_cohort_leaders.size() && outcome.relay_cohort_leaders[req];
                row["native_parents"] = Json::array();
                for (const auto& parent : variant->parents)
                    row["native_parents"].push_back({{"path", parent.path}, {"sha256", hex_digest(parent.digest)},
                                                     {"private_owned", parent.private_owned}, {"source", parent.source},
                                                     {"lookup_observation", "not_observed_in_prepublication_log"}});
            }
        }
        if (const auto* catalog = catalog_relays[i]) {
            row["route"] = "owned_shared_catalog_relay";
            row["instance_visual"] = catalog->asset;
            row["source_visual"] = catalog->source;
            row["fixed_id"] = catalog->fixed_id;
        }
        if (const auto* route = relays[i]) {
            row["route"] = "owned_parent_relay";
            row["instance_visual"] = route->visual;
            row["native_parent"] = route->parent;
            row["native_parent_sha256"] = hex_digest(route->parent_digest);
            row["fixed_id"] = route->fixed_id;
            if (route->variant >= 0) row["native_state"] = route->variant;
        }
        if (face) {
            row["private_face"] = face->face;
            row["face_generation"] = session.materials->face_generation;
            row["public_lookup_observation"] = startup.observed.contains(normalized_path(item.asset)) ?
                "query_observed" : "unknown";
            if (!reason) {
                row["face_sha256"] = hex_digest(requests[req].face_sha256);
                row["face_source"] = session.staged_faces[i].source;
                const auto& staged = session.staged_faces[i];
                row["face_source_resolution"] = staged.resolution;
                if (!staged.stock_type.empty()) row["face_selected_stock_type"] = staged.stock_type;
                if (!staged.appearance_type.empty()) row["face_selected_appearance_type"] = staged.appearance_type;
                if (staged.source_observed_at) row["face_source_observed_at"] = *staged.source_observed_at;
                if (staged.source_role_slot) row["face_source_role_slot"] = *staged.source_role_slot;
                row["face_publication"] = requests[req].setup_only ?
                    "private_verified_for_setup" : "private_verified_before_redirect";
            }
        }
        rows.push_back(std::move(row));
    }
    const auto path_text = [](const std::filesystem::path& path) {
        const auto input = path.generic_u8string();
        return std::string(reinterpret_cast<const char*>(input.data()), input.size());
    };
    auto written = Json::array();
    for (const auto& artifact : outcome.written) {
        written.push_back({{"relative", path_text(artifact.relative)}, {"sha256", hex_digest(artifact.sha256)},
                           {"bytes", artifact.bytes}, {"verified", artifact.verified}});
    }
    auto leases = Json::array();
    for (const auto& path : outcome.lease_paths) leases.push_back(path_text(path));
    auto cohort_entrances = Json::array();
    for (const auto& entrance : outcome.cohort_entrances) {
        cohort_entrances.push_back({{"cohort", entrance.cohort}, {"resource", path_text(entrance.resource)},
            {"mask", entrance.mask}, {"scope", entrance.scope},
            {"mount_entered_filetime", std::to_string(entrance.mount_entered_filetime)},
            {"visible_filetime", std::to_string(entrance.visible_filetime)},
            {"checked_filetime", std::to_string(entrance.checked_filetime)}, {"committed", entrance.committed}});
    }
    auto catalog_entrances = Json::array();
    for (const auto& entrance : outcome.catalog_entrances) {
        catalog_entrances.push_back({{"path", path_text(entrance.resource)},
            {"mount_entered_filetime", std::to_string(entrance.mount_entered_filetime)},
            {"visible_filetime", std::to_string(entrance.visible_filetime)},
            {"checked_filetime", std::to_string(entrance.checked_filetime)}, {"committed", entrance.committed}});
    }
    const auto phase = [](const auto& value) { return value ? Json(*value) : Json(nullptr); };
    const Json timing{{"clock", "native_steady_clock"}, {"unit", "microseconds"},
        {"collect_wanted_paths_us", elapsed(started, inspect_started)},
        {"inspect_existing_startup_lookups_us", elapsed(inspect_started, requests_started)},
        {"prepare_and_verify_requests_us", elapsed(requests_started, publisher_started)},
        {"publisher_total_us", outcome.elapsed_us}, {"publisher_validate_materials_us", phase(outcome.validate_materials_us)},
        {"publisher_scan_conflicts_us", phase(outcome.scan_conflicts_us)},
        {"publisher_verify_destinations_us", phase(outcome.verify_destinations_us)},
        {"publisher_write_and_lease_us", phase(outcome.write_and_lease_us)},
        {"build_receipt_rows_us", elapsed(receipt_started, std::chrono::steady_clock::now())}};
    Json report{{"schema", "wmp.static-publication.v1"},
                               {"plan_sha256", session.materials->plan_sha256},
                               {"publication_evidence", outcome.published ? "files_leased" : "no_files_leased"},
                               {"access_observation", startup.observation},
                               {"process_id", startup.pid}, {"process_creation_filetime", std::to_string(startup.birth)},
                               {"published", outcome.published}, {"lease_us", outcome.elapsed_us}, {"timing", timing},
                               {"states", std::move(rows)}, {"payload", path_text(outcome.payload)},
                               {"written", std::move(written)}, {"lease_paths", std::move(leases)},
                               {"cohort_entrances", std::move(cohort_entrances)}, {"shared_catalog_entrances", std::move(catalog_entrances)},
                               {"settlement_entrances", std::move(settlement_entrances)}};
    report["official_resource_lookup"] = {{"pak_indices_read", stock.indices_read},
        {"relocated_entries", stock.relocated}};
    if (!prepared_faces.empty()) {
        const auto converted = [&](auto predicate) {
            return std::count_if(prepared_faces.begin(), prepared_faces.end(), predicate);
        };
        report["face_resource_types"] = {{"live_types", live_types.crc.size()}, {"unique_sources", prepared_faces.size()},
            {"table_normalized", converted([](const auto& item) { return item.second && item.second->table_aligned; })},
            {"empty_type_updated", converted([](const auto& item) { return item.second && item.second->updated_empty_type; })},
            {"incompatible", converted([](const auto& item) { return !item.second; })}};
    }
    if (!author_sources.empty())
        report["author_dependency_reads"] = {{"loose_files",author_reads.loose_files},{"loose_bytes",author_reads.loose_bytes},
            {"stock_slices",author_reads.stock_slices},{"stock_bytes",author_reads.stock_bytes},
            {"pak_scans",outcome.scan_conflicts_us.has_value() ? 1 : 0},{"deduplicated",author_reads.deduplicated},
            {"texture_references",author_reads.texture_refs}};
    if (std::any_of(session.staged_faces.begin(), session.staged_faces.end(), [](const auto& row) {
            return !row.appearance_type.empty() && row.resolution == "previous_session_cache";
        })) report["complete_personal_payload_private"] = true;
    if (outcome.failure) report["reason"] = outcome.failure;
    session.publication = report.dump();
    if (outcome.published) {
        session.publisher = std::move(publisher);
        session.stage = Stage::published;
        if (ref && ref->log_info) ref->log_info("WMP_STATIC_FILES leased pid=%lu born=%llu plan=%s states=%llu",
            startup.pid, startup.birth, session.materials->plan_sha256.c_str(),
            static_cast<unsigned long long>(outcome.published));
    }
    return nullptr;
}

const char* publication_receipt(bool initial_lua, bool initial_preparation,
                                const face_material::LiveFaceTypes& live_types, std::string_view& receipt) {
    std::lock_guard<std::mutex> guard(session.mutex);
    if (uninstall::pending.load()) return "uninstall_pending";
    if (!session.publication.empty()) { receipt = session.publication; return nullptr; }
    if (session.publication_failure) return session.publication_failure;
    if (!initial_lua) return "startup_lua_window_closed";
    if (session.stage != Stage::frozen || !session.materials || !session.materials->count)
        return "publisher_unavailable";
    try {
        session.publication_failure = publish_files(initial_preparation, live_types);
    } catch (const std::exception&) {
        session.publication_failure = "publisher_io_exception";
    }
    receipt = session.publication;
    return session.publication_failure;
}

int activate(lua_State* state) {
    if (uninstall::pending.load()) return error_result(state,"uninstall_pending");
    const int argc = lua_gettop(state);
    if (argc > 2 || (argc && !lua_isboolean(state, 1)) || (argc == 2 && !lua_istable(state, 2)))
        return error_result(state, "unexpected_arguments");
    face_material::LiveFaceTypes types;
    if (argc == 2) {
        lua_getfield(state, 2, "weapon_layout_verified");
        types.weapon_layout_verified = lua_isboolean(state, -1) && lua_toboolean(state, -1);
        lua_pop(state, 1);
        lua_pushnil(state);
        while (lua_next(state, 2) != 0) {
            if (lua_isinteger(state, -2) && lua_isinteger(state, -1)) {
                const auto type = lua_tointeger(state, -2), crc = lua_tointeger(state, -1);
                if (type > 0 && type <= UINT32_MAX && crc > 0 && crc <= UINT32_MAX)
                    types.crc.emplace(static_cast<uint32_t>(type), static_cast<uint32_t>(crc));
            }
            lua_pop(state, 1);
        }
    }
    const bool initial = lua_toboolean(state, lua_upvalueindex(1)) != 0;
    std::string_view receipt;
    if (const char* failure = publication_receipt(initial, argc && lua_toboolean(state, 1), types, receipt))
        return error_result(state, failure);
    lua_pushlstring(state, receipt.data(), receipt.size());
    return 1;
}

int scan_startup_paths(lua_State* state) {
    try {
        const auto root = personal_face::current_game_root();
        if (!root) return 0;
        const auto data = *root / L"reframework" / L"data";
        // REF can keep its data under Roaming AppData when the game directory
        // cannot be written. A competing data root delegates to REF itself.
        wchar_t roaming[MAX_PATH];
        if (FAILED(SHGetFolderPathW(nullptr, CSIDL_APPDATA, nullptr, SHGFP_TYPE_CURRENT, roaming))) return 0;
        const auto alternate = std::filesystem::path(roaming) / L"REFramework" / L"MonsterHunterWilds" / L"reframework" / L"data";
        if (std::filesystem::exists(alternate)) return 0;
        const auto files = wmp::startup_files::scan(data);
        lua_createtable(state, static_cast<int>(files.size()), 0);
        lua_Integer i = 0;
        for (const auto& file : files) {
            lua_pushlstring(state, file.data(), file.size());
            lua_rawseti(state, -2, ++i);
        }
        return 1;
    } catch (const std::exception&) {
        // Continue through the normal REF resolver for unsupported directories.
        return 0;
    }
}

int startup_clock_us(lua_State* state) {
    if (lua_gettop(state) != 0) return error_result(state, "unexpected_arguments");
    const auto now = std::chrono::steady_clock::now().time_since_epoch();
    lua_pushinteger(state, std::chrono::duration_cast<std::chrono::microseconds>(now).count());
    return 1;
}

int store_startup_timing(lua_State* state) {
    const auto bytes = argument(state, 1);
    if (lua_gettop(state) != 1 || bytes.empty() || bytes.size() > 12 * 1024)
        return error_result(state, "invalid_startup_timing");
    std::lock_guard<std::mutex> guard(session.mutex);
    if (session.stage == Stage::empty || std::strcmp(session.mode, "static") != 0 || session.startup_timing_writes >= 2)
        return error_result(state, "startup_timing_window_closed");
    try { session.startup_timing.assign(bytes); }
    catch (const std::exception&) { return error_result(state, "startup_timing_store_failed"); }
    ++session.startup_timing_writes;
    lua_pushboolean(state, 1);
    return 1;
}

int startup_timing(lua_State* state) {
    if (lua_gettop(state) != 0) return error_result(state, "unexpected_arguments");
    std::string bytes;
    try {
        std::lock_guard<std::mutex> guard(session.mutex);
        bytes = session.startup_timing;
    } catch (const std::exception&) { return error_result(state, "startup_timing_read_failed"); }
    if (bytes.empty()) return error_result(state, "startup_timing_unavailable");
    lua_pushlstring(state, bytes.data(), bytes.size());
    return 1;
}

const face_material::Generated* generated_face(std::string_view asset, std::size_t& index) {
    if (!session.materials) return nullptr;
    const auto* item = find_template(asset);
    if (!item) return nullptr;
    index = static_cast<std::size_t>(item - global_templates.data());
    const auto& row = session.materials->faces[index];
    return row ? &*row : nullptr;
}

int face_inputs(lua_State* state) {
    if (lua_gettop(state) != 1 || lua_type(state, 1) != LUA_TSTRING)
        return error_result(state, "asset_string_required");
    const auto asset = asset_key(std::string(argument(state, 1)));
    std::string receipt;
    {
        std::lock_guard<std::mutex> guard(session.mutex);
        std::size_t index;
        const auto* row = generated_face(asset, index);
        if (row) {
            const auto& model = *row->model;
            auto hashes = Json::object();
            for (const auto& input : model.inputs) hashes[std::string(input.path)] = hex_digest(input.digest);
            Json reply{{"asset", model.asset}, {"fixed_id", model.fixed_id}, {"inputs", std::move(hashes)},
                {"source_visual_sha256", hex_digest(model.original_visual)},
                {"npc", model.npc}, {"canonical", model.canonical},
                {"private_face", model.private_face}, {"private_equipment", model.private_equipment},
                {"template_visual_sha256", hex_digest(model.redirected_visual)}};
            const auto* saved = session.materials->preserved[index];
            if (!model.hunter_face_prefab.empty()) reply["hunter_face_prefab"] = model.hunter_face_prefab;
            if (!model.recipient_graph.empty()) reply["recipient_graph"] = Json::parse(model.recipient_graph);
            if (model.whole_stock_donor) {
                if (!global_templates[index].source_visual.empty()) reply["shared_full_stock_donor"] = true;
                else if ((saved && saved->keep_native_head) || !model.hunter_face_prefab.empty())
                    reply["independent_full_stock_donor"] = true;
                else reply["age_stock_donor"] = true;
            }
            if (saved && saved->keep_native_head) {
                reply["retained_head_face"] = true;
                reply["native_package"] = saved->native_package;
                reply["package_policy"] = saved->package_policy;
                reply["native_appearance"] = saved->appearance;
                reply["recipient_body"] = Json::parse(saved->recipient_body);
            }
            receipt = reply.dump();
        }
    }
    if (receipt.empty()) return error_result(state, "native_face_recipient_unverified");
    lua_pushlstring(state, receipt.data(), receipt.size());
    return 1;
}

const char* stage_whole_stock_face(
        const face_material::Template& receiver, std::string_view source, std::string_view receipt,
        std::string_view payload, face_material::Stage& output, bool independent, bool shared) {
    if (!payload.empty() && shared) return "shared_stock_donor_payload_not_allowed";
    if (!payload.empty()) return independent ? "independent_stock_donor_payload_not_allowed" :
        "age_stock_donor_payload_not_allowed";
    if (receipt.empty()) return "face_sources_pending";
    try {
        const auto captured = Json::parse(receipt);
        if (captured.at("schema").get_ref<const std::string&>() != "wmp.static-face.v1" ||
            captured.at("actor").get_ref<const std::string&>() != receiver.canonical ||
            captured.at("seed") != session.seed || captured.at("source").get_ref<const std::string&>() != source)
            return "face_donor_receipt_changed";
        if (!face_origin::valid_resolution(captured, source) || captured.value("resolution", "") != "verified_stock")
            return shared ? "native_shared_selected_donor_stock_unverified" : independent ? "native_independent_selected_donor_stock_unverified" :
                "native_age_selected_donor_stock_unverified";
        const auto* stock = age_stock_donors::find(source);
        const auto* proof = early_face::find(source);
        if (!stock || !proof)
            return shared ? "native_shared_selected_donor_stock_unavailable" : independent ? "native_independent_selected_donor_stock_unavailable" :
                "native_age_selected_donor_stock_unavailable";
        const auto chosen = captured.find("gender_identity");
        if (captured.at("graph") != Json::parse(proof->graph) || chosen == captured.end() ||
            face_origin::gender_identity(*chosen) != proof->gender_identity)
            return "early_face_receipt_unverified";
        const auto& selected = session.materials->face_sources;
        if (!selected.is_array() || std::none_of(selected.begin(), selected.end(), [&](const auto& item) {
                return item.is_string() && item.template get_ref<const std::string&>() == source;
            })) return "face_donor_not_selected";
        const auto sha = sha256(stock->whole_user);
        if (!sha || hex_digest(*sha) != stock->sha256)
            return shared ? "native_shared_selected_donor_stock_hash_mismatch" : independent ? "native_independent_selected_donor_stock_hash_mismatch" :
                "native_age_selected_donor_stock_hash_mismatch";
        if (!output.face.empty()) return output.source == source && output.digest == *sha ?
            nullptr : "face_material_already_staged";
        output = {std::string(source), Bytes(stock->whole_user.begin(), stock->whole_user.end()),
                  *sha, "verified_stock", {}, {}, stock->subtype};
        return nullptr;
    } catch (const Json::exception&) {
        return "face_donor_receipt_invalid";
    } catch (const std::bad_alloc&) {
        return "face_payload_allocation_failed";
    }
}

constexpr std::string_view managed_face_type = "app.characteredit.protagonist.cXXAppearance";

const char* stage_managed_face(std::string_view source, std::string_view receipt,
                               std::span<const uint8_t> bytes, face_material::Stage& output) {
    if (receipt.empty()) return "face_sources_pending";
    try {
        const auto captured = Json::parse(receipt);
        if (captured.at("source").get_ref<const std::string&>() != source ||
            captured.value("resolution", "") != "managed_capture" ||
            !face_origin::valid_resolution(captured, source) || !captured.contains("appearance_sha256"))
            return "managed_complete_face_receipt_unverified";
        const auto& selected = session.materials->face_sources;
        if (!selected.is_array() || std::none_of(selected.begin(), selected.end(), [&](const auto& item) {
                return item.is_string() && item.template get_ref<const std::string&>() == source;
            })) return "face_donor_not_selected";
        const auto digest = sha256(bytes);
        if (!digest || captured.at("appearance_sha256") != hex_digest(*digest))
            return "managed_complete_face_hash_mismatch";
        if (!output.face.empty()) return output.source == source && output.digest == *digest ?
            nullptr : "face_material_already_staged";
        output = {std::string(source), Bytes(bytes.begin(), bytes.end()), *digest, "managed_capture",
                  {}, {}, {}, managed_face_type};
        return nullptr;
    } catch (const std::exception&) {
        return "managed_complete_face_receipt_unverified";
    }
}

int stage_face(lua_State* state) {
    if (lua_gettop(state) != 3 || lua_type(state, 1) != LUA_TSTRING ||
        lua_type(state, 2) != LUA_TSTRING || lua_type(state, 3) != LUA_TSTRING)
        return error_result(state, "face_material_arguments_invalid");
    const auto asset = asset_key(std::string(argument(state, 1)));
    const auto source = argument(state, 2), payload = argument(state, 3);
    const char* failure = "face_material_window_closed";
    {
        std::lock_guard<std::mutex> guard(session.mutex);
        if (session.stage == Stage::frozen && session.publication.empty() && !session.publication_failure) {
            std::size_t index;
            const auto* row = generated_face(asset, index);
            failure = "native_face_recipient_unverified";
            if (row) {
                std::string_view receipt;
                session.faces.get(row->model->canonical, std::nullopt, session.seed, receipt);
                const std::span bytes(reinterpret_cast<const uint8_t*>(payload.data()), payload.size());
                if (session.materials->small[index] && row->model->hunter_face_prefab == hunter_heads::male_prefab) {
                    const auto* stock = age_stock_donors::find(default_male_face);
                    if (source != default_male_face || !payload.empty() || !stock) {
                        failure = "default_male_face_source_invalid";
                    } else {
                        const auto digest = sha256(stock->whole_user);
                        if (!digest) failure = "material_hash_failed";
                        else {
                            session.staged_faces[index] = {std::string(source),
                                Bytes(stock->whole_user.begin(), stock->whole_user.end()), *digest,
                                "verified_stock", {}, {}, stock->subtype};
                            failure = nullptr;
                        }
                    }
                } else if (face_material::personal_face_user(bytes, managed_face_type)) {
                    failure = stage_managed_face(source, receipt, bytes, session.staged_faces[index]);
                } else if (row->model->whole_stock_donor ||
                           (payload.empty() && (source.starts_with("preset:") || source.starts_with("npc:")))) {
                    const auto* saved = session.materials->preserved[index];
                    failure = stage_whole_stock_face(*row->model, source, receipt, payload,
                        session.staged_faces[index], saved && saved->keep_native_head, !global_templates[index].source_visual.empty());
                } else {
                    failure = face_material::seal_face(*row->model, source, bytes, receipt, session.seed,
                        session.materials->face_sources, session.staged_faces[index]);
                    if (!failure && session.staged_faces[index].resolution == "verified_stock") {
                        const auto* donor = early_face::find(source);
                        const auto matches = [&] {
                            if (!donor) return false;
                            try {
                                const auto captured = Json::parse(receipt);
                                const auto field = captured.find("gender_identity");
                                return captured.at("graph") == Json::parse(donor->graph) &&
                                    (field != captured.end() && face_origin::gender_identity(*field) == donor->gender_identity);
                            }
                            catch (const std::exception&) { return false; }
                        };
                        if (!matches()) {
                            session.staged_faces[index] = {};
                            failure = "early_face_receipt_unverified";
                        }
                    }
                }
            }
        }
    }
    if (failure) return error_result(state, failure);
    lua_pushboolean(state, true);
    return 1;
}

const char* stage_personal_whole_material(std::string_view asset, std::string_view source, std::string_view raw) {
    std::lock_guard<std::mutex> guard(session.mutex);
    if (session.stage != Stage::frozen || !session.publication.empty() || session.publication_failure)
        return "face_material_window_closed";
    std::size_t index;
    const auto* row = generated_face(asset, index);
    if (!row) return "native_face_recipient_unverified";
    if (!face_origin::personal_source(source)) return "face_donor_not_selected";
    try {
        const auto& selected = session.materials->face_sources;
        if (!selected.is_array() || std::none_of(selected.begin(), selected.end(), [&](const auto& value) {
            return value.is_string() && value.template get_ref<const std::string&>() == source;
        })) return "face_donor_not_selected";
        const auto record = session.frozen_full_personal.find(std::string(source));
        if (record == session.frozen_full_personal.end()) return "native_whole_personal_complete_source_unavailable";
        std::string_view receipt;
        if (const auto* error = session.faces.get(row->model->canonical, std::nullopt, session.seed, receipt)) return error;
        std::string_view subtype, hash;
        const auto captured = Json::parse(receipt);
        if (const auto* error = personal_face::full_source_receipt(*record, captured, row->model->canonical,
                source, session.seed, subtype, hash)) return error;
        const std::span bytes(reinterpret_cast<const uint8_t*>(raw.data()), raw.size());
        if (!face_material::personal_face_user(bytes, subtype)) return "native_whole_personal_payload_invalid";
        const auto sha = sha256(bytes);
        if (!sha || hex_digest(*sha) != hash) return "native_whole_personal_payload_hash_mismatch";
        auto& output = session.staged_faces[index];
        if (!output.face.empty())
            return output.source == source && output.digest == *sha ? nullptr : "face_material_already_staged";
        face_material::Stage candidate{std::string(source), Bytes(bytes.begin(), bytes.end()), *sha,
            "previous_session_cache", captured.at("source_observed_at").get<uint64_t>(), {}, {}, subtype};
        if (captured.contains("source_role_slot")) candidate.source_role_slot = captured.at("source_role_slot").get<unsigned>();
        output = std::move(candidate);
        return nullptr;
    } catch (const std::exception&) { return "native_whole_personal_complete_source_unavailable"; }
}

int stage_personal_whole_face(lua_State* state) {
    if (lua_gettop(state) != 3 || lua_type(state, 1) != LUA_TSTRING ||
        lua_type(state, 2) != LUA_TSTRING || lua_type(state, 3) != LUA_TSTRING)
        return error_result(state, "face_material_arguments_invalid");
    const auto key = asset_key(std::string(argument(state, 1)));
    if (const auto* error = stage_personal_whole_material(key, argument(state, 2), argument(state, 3)))
        return error_result(state, error);
    lua_pushboolean(state, true);
    return 1;
}

// Fixed donors are compile-time constants. Lookup never requires a live actor,
// the saved plan, a preset manager, or an installed donor asset.
int early_face_source(lua_State* state) {
    const auto count = lua_gettop(state);
    if (count < 1 || count > 2 || lua_type(state, 1) != LUA_TSTRING ||
        (count == 2 && lua_type(state, 2) != LUA_TSTRING))
        return error_result(state, "face_source_string_required");
    const auto source = argument(state, 1);
    const auto mode = count == 2 ? argument(state, 2) : std::string_view{"projection"};
    const auto* donor = early_face::find(source);
    const auto* appearance = age_stock_donors::find(source);
    if (mode == "available") {
        lua_pushboolean(state, appearance != nullptr);
        return 1;
    }
    if (!appearance || (mode != "appearance" && !donor))
        return error_result(state, "early_face_source_not_fixed");
    if (mode == "appearance") {
        lua_pushlstring(state, appearance->graph.data(), appearance->graph.size());
        return 1;
    }
    if (mode != "projection") return error_result(state, "face_source_mode_unknown");
    lua_pushlstring(state, donor->graph.data(), donor->graph.size());
    lua_pushnil(state);
    lua_pushinteger(state, donor->gender_identity);
    return 3;
}

int hash_bytes(lua_State* state) {
    if (lua_gettop(state) != 1 || lua_type(state, 1) != LUA_TSTRING)
        return error_result(state, "bytes_string_required");
    const auto bytes = argument(state, 1);
    if (bytes.size() > 256 * 1024 * 1024) return error_result(state, "bytes_size_invalid");
    const auto digest = sha256({reinterpret_cast<const uint8_t*>(bytes.data()), bytes.size()});
    if (!digest) return error_result(state, "material_hash_failed");
    constexpr std::string_view digits = "0123456789abcdef";
    std::array<char, 64> hex;
    for (size_t i = 0; i < digest->size(); ++i) {
        hex[2 * i] = digits[(*digest)[i] >> 4];
        hex[2 * i + 1] = digits[(*digest)[i] & 15];
    }
    lua_pushlstring(state, hex.data(), hex.size());
    return 1;
}

const char* process_face(std::string_view actor, std::optional<std::string_view> candidate,
                         std::string_view& receipt) {
    std::lock_guard<std::mutex> guard(session.mutex);
    if (!session.mode) return "not_started";
    if (std::strcmp(session.mode, "static") != 0) return "dynamic_mode";
    if (session.stage == Stage::failed) candidate = std::nullopt;
    return session.faces.get(actor, candidate, session.seed, receipt);
}

int face(lua_State* state) {
    const int count = lua_gettop(state);
    if (count < 1 || count > 2 || lua_type(state, 1) != LUA_TSTRING)
        return error_result(state, "invalid_static_face_identity");
    std::optional<std::string_view> candidate;
    if (count == 2 && !lua_isnil(state, 2)) {
        if (lua_type(state, 2) != LUA_TSTRING) return error_result(state, "face_receipt_string_required");
        candidate = argument(state, 2);
    }
    std::string_view receipt;
    if (const char* failure = process_face(argument(state, 1), candidate, receipt))
        return error_result(state, failure);
    lua_pushlstring(state, receipt.data(), receipt.size());
    return 1;
}

int personal_cache_full_version(lua_State* state) {
    if (lua_gettop(state) != 0) return error_result(state, "personal_cache_no_arguments");
    lua_pushinteger(state, 1);
    return 1;
}

int personal_cache_read(lua_State* state) {
    const bool initial = lua_gettop(state) == 1 && lua_isboolean(state, 1) && lua_toboolean(state, 1);
    if (lua_gettop(state) != 0 && !initial) return error_result(state, "personal_cache_no_arguments");
    try {
        const auto root = personal_face::current_game_root();
        if (!root) return error_result(state, "personal_cache_requires_game_executable");
        std::string raw;
        Digest digest{};
        const char* error = nullptr;
        if (initial) {
            std::lock_guard guard(session.mutex);
            if (!session.mode || std::strcmp(session.mode, "static") != 0 || session.stage != Stage::selected ||
                !session.inputs.empty()) return error_result(state, "personal_cache_freeze_window_closed");
            if (!session.initial_personal_cache) {
                std::lock_guard cache_guard(session.personal_cache_mutex);
                auto& latest = session.initial_personal_cache.emplace();
                latest.error = personal_face::read(*root, latest.bytes, latest.digest);
            }
            const auto& snapshot = *session.initial_personal_cache;
            error = snapshot.error;
            if (!error) {
                raw = snapshot.bytes;
                digest = snapshot.digest;
            }
        } else {
            std::lock_guard guard(session.personal_cache_mutex);
            error = personal_face::read(*root, raw, digest);
        }
        if (error) return error_result(state, error);
        const auto hex = hex_digest(digest);
        lua_pushlstring(state, raw.data(), raw.size());
        lua_pushlstring(state, hex.data(), hex.size());
        return 2;
    } catch (const std::exception&) {
        return error_result(state, "personal_cache_io_failed");
    }
}

int personal_cache_write(lua_State* state) {
    if (uninstall::pending.load()) return error_result(state,"uninstall_pending");
    if (lua_gettop(state) != 2 || lua_type(state, 1) != LUA_TSTRING)
        return error_result(state, "personal_cache_write_arguments_invalid");
    std::optional<Digest> expected;
    if (lua_type(state, 2) == LUA_TSTRING) {
        const auto value = argument(state, 2);
        constexpr std::string_view hex = "0123456789abcdef";
        if (value.size() != 64) return error_result(state, "personal_cache_expected_hash_invalid");
        expected.emplace();
        for (size_t i = 0; i < expected->size(); ++i) {
            const auto high = hex.find(value[i * 2]), low = hex.find(value[i * 2 + 1]);
            if (high == hex.npos || low == hex.npos) return error_result(state, "personal_cache_expected_hash_invalid");
            (*expected)[i] = static_cast<uint8_t>((high << 4) | low);
        }
    } else if (lua_type(state, 2) != LUA_TBOOLEAN || lua_toboolean(state, 2))
        return error_result(state, "personal_cache_expected_hash_required");
    try {
        const auto root = personal_face::current_game_root();
        if (!root) return error_result(state, "personal_cache_requires_game_executable");
        {
            std::lock_guard guard(session.personal_cache_mutex);
            if (uninstall::pending.load()) return error_result(state,"uninstall_pending");
            if (const auto* error = personal_face::write(*root, argument(state, 1), expected)) return error_result(state, error);
        }
        lua_pushboolean(state, true);
        return 1;
    } catch (const std::exception&) {
        return error_result(state, "personal_cache_io_failed");
    }
}
#endif

// The resource owner calls this only after activation/readback. Freezing a
// table, generating bytes, or opening this plugin never signifies activation.
const char* finish_once(bool success, std::string_view reason) {
    std::lock_guard<std::mutex> guard(session.mutex);
    if (session.stage == Stage::active || session.stage == Stage::failed) return "already_finished";
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
    if (session.stage == Stage::published) return "publication_requires_per_instance_readback";
#endif
    if (session.stage != Stage::frozen) return "plan_not_frozen";
    if (success && (!session.materials || !session.materials->count)) return "materials_not_ready";
    if (!success) {
        std::memcpy(session.reason, reason.data(), reason.size());
        session.reason[reason.size()] = '\0';
    }
    session.stage = success ? Stage::active : Stage::failed;
    return nullptr;
}

int finish(lua_State* state) {
    const int count = lua_gettop(state);
    if (count < 1 || count > 2 || lua_type(state, 1) != LUA_TBOOLEAN) return error_result(state, "invalid_activation");
    const bool success = lua_toboolean(state, 1) != 0;
    const auto reason = argument(state, 2);
    if (success ? count != 1 : (reason.empty() || reason.size() >= sizeof(session.reason) ||
                                  reason.find('\0') != reason.npos)) return error_result(state, "invalid_reason");
    if (const char* failure = finish_once(success, reason)) return error_result(state, failure);
    lua_pushboolean(state, true);
    return 1;
}

int peek(lua_State* state) {
    if (lua_gettop(state) != 0) return error_result(state, "unexpected_arguments");
    Stage stage;
    uint32_t seed;
    const char *mode, *data, *reason;
    size_t length;
    std::string_view captured;
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
    std::string_view publication_record;
#endif
    const Materials* materials;
    {
        std::lock_guard<std::mutex> guard(session.mutex);
        stage = session.stage; mode = session.mode; seed = session.seed;
        // Published strings are immutable for the rest of this process. Do
        // not call any Lua API with the native lock held (Lua may longjmp).
        length = session.plan.size();
        data = length ? session.plan.data() : nullptr;
        captured = session.inputs;
        reason = stage == Stage::failed ? session.reason : nullptr;
        materials = session.materials.get();
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
        publication_record = session.publication;
#endif
    }
    lua_createtable(state, 0, 7);
    lua_pushstring(state, stages[static_cast<int>(stage)]); lua_setfield(state, -2, "stage");
    if (mode) {
        lua_pushstring(state, mode); lua_setfield(state, -2, "mode");
        lua_pushinteger(state, seed); lua_setfield(state, -2, "seed");
    }
    if (data) { lua_pushlstring(state, data, length); lua_setfield(state, -2, "plan"); }
    if (!captured.empty()) {
        lua_pushlstring(state, captured.data(), captured.size());
        lua_setfield(state, -2, "inputs");
    }
    if (reason) { lua_pushstring(state, reason); lua_setfield(state, -2, "reason"); }
    if (materials) {
        lua_pushinteger(state, materials->build_microseconds);
        lua_setfield(state, -2, "materialization_us");
    }
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
    if (!publication_record.empty()) {
        lua_pushlstring(state, publication_record.data(), publication_record.size());
        lua_setfield(state, -2, "publication");
    }
#endif
    return 1;
}

int packed_foot_mesh(lua_State* state) {
    size_t size{};
    const char* path = luaL_checklstring(state,1,&size);
    try {
        wchar_t image[MAX_PATH]{};
        const auto length = GetModuleFileNameW(nullptr,image,MAX_PATH);
        if (length && length < MAX_PATH) {
            const std::filesystem::path executable{std::wstring_view(image,length)};
            if (_wcsicmp(executable.filename().c_str(), L"MonsterHunterWilds.exe") == 0 &&
                wmp::static_npc::packed_mesh::mesh_path({path,size})) {
                auto reply = wmp::static_npc::packed_mesh::poll(executable.parent_path(),std::string(path,size));
                if (!reply.result.bytes.empty())
                    lua_pushlstring(state,reply.result.bytes.data(),reply.result.bytes.size());
                else lua_pushnil(state);
                lua_pushstring(state,reply.pending ? "pending" : reply.result.provider.c_str());
                return 2;
            }
        }
    } catch (...) {}
    lua_pushnil(state);
    return 1;
}

#ifndef WMP_ALMA_CARRIER_QUALIFICATION
int baseline_resource(lua_State* state) {
    if (uninstall::pending.load()) return error_result(state,"uninstall_pending");
    const auto requested = argument(state, 1);
    if (lua_gettop(state) != 1 || requested.empty()) return error_result(state, "asset_string_required");
    const auto key = asset_key(std::string(requested));
    if (key.empty()) return error_result(state, "baseline_unknown_asset");
    try {
        wchar_t image[MAX_PATH]{};
        const auto length = GetModuleFileNameW(nullptr, image, MAX_PATH);
        if (!length || length >= MAX_PATH) return error_result(state, "baseline_game_path_unavailable");
        const std::filesystem::path executable{std::wstring_view(image, length)};
        if (_wcsicmp(executable.filename().c_str(), L"MonsterHunterWilds.exe") != 0)
            return error_result(state, "baseline_game_path_unavailable");
        std::lock_guard<std::mutex> guard(session.mutex);
        if (uninstall::pending.load()) return error_result(state,"uninstall_pending");
        const auto* item = find_template(key);
        if (!item) {
            for (const auto& candidate : global_templates) {
                if (!candidate.source_visual.empty() && asset_key(std::string(candidate.source_visual)) == key) {
                    item = &candidate;
                    break;
                }
            }
        }
        if (!item) {
            if (const auto index = session.baselines.source_index(key)) item = &global_templates[*index];
        }
        if (!item) return error_result(state, "baseline_unknown_asset");
        const auto source = item->source_visual.empty() ? item->asset : item->source_visual;
        const auto result = session.baselines.get(executable.parent_path(),
            static_cast<size_t>(item - global_templates.data()), source, item->original_visual_digest);
        if (result.reason) return error_result(state, result.reason);
        lua_pushlstring(state, result.path.data(), result.path.size());
        lua_pushlstring(state, source.data(), source.size());
        return 2;
    } catch (...) {
        return error_result(state, "baseline_read_failed");
    }
}
#endif

int with_global_frame(lua_State* state) {
    if (!sdk || !sdk->functions || !sdk->functions->get_vm_context)
        return error_result(state, "native_global_frame_sdk_unavailable");
    static const auto functions = wmp::global_frame::resolve(GetModuleHandleW(nullptr));
    return wmp::global_frame::call(state, functions,
        []() -> void* { return sdk->functions->get_vm_context(); },
        [](std::uint32_t before, std::uint32_t during, std::uint32_t after, int status) {
            if (ref && ref->log_info)
                ref->log_info("[WMPStaticSession] Explicit NPC global frame before=%u during=%u after=%u status=%d",
                              before, during, after, status);
        });
}

#ifndef WMP_ALMA_CARRIER_QUALIFICATION
static bool cleanup_capable = false;
int uninstall_pending(lua_State* state) {
    lua_pushboolean(state, uninstall::pending.load());
    return 1;
}

int request_uninstall(lua_State* state) {
    if (lua_gettop(state) != 0) return error_result(state, "unexpected_arguments");
    try {
        const auto root = personal_face::current_game_root();
        if (!root || !ref || !initial_lua_seen.load()) return error_result(state, "uninstall_not_in_game");
        if (!cleanup_capable) return error_result(state, "uninstall_sync_unavailable");
        if (const auto error = uninstall::request(*root)) return error_result(state, error);
        lua_pushboolean(state, true);
        return 1;
    } catch (...) {
        return error_result(state, "uninstall_request_failed");
    }
}

// Lua 已关闭所有写入方。释放本次发布及原版输入的文件句柄后，才允许清理器处理本代。
int begin_uninstall(lua_State* state) {
    if (lua_gettop(state)!=0 || !uninstall::pending.load() || !active_installation)
        return error_result(state,"uninstall_not_requested");
    try {
        const auto root=personal_face::current_game_root();
        if (root) {
            {
                std::scoped_lock lock(session.mutex,session.personal_cache_mutex);
                session.publisher.reset();
                session.baselines.detach();
                active_installation->retire();
            }
            if (uninstall::begin(*root)) {
                lua_pushboolean(state,true);
                return 1;
            }
        }
    } catch (...) {}
    uninstall::start_failed.store(true);
    return error_result(state,"uninstall_begin_failed");
}

int uninstall_progress(lua_State* state) {
    const auto p=uninstall::snapshot();
    lua_createtable(state,0,6);
    if (p.notice) {
        char path[112]{};
        std::snprintf(path,sizeof(path),"reframework/WMP-Uninstall-%lu-%llu.txt",
                      GetCurrentProcessId(),static_cast<unsigned long long>(
                          publication::detail::process_birth(GetCurrentProcess())));
        lua_pushstring(state,path);
        lua_setfield(state,-2,"report");
    }
    const char* tag=p.state==uninstall::done ? "done" : p.state==uninstall::failed ? "failed" :
        p.state==uninstall::cleaning ? "cleaning" : "stopping";
    lua_pushstring(state,tag);lua_setfield(state,-2,"state");
    lua_pushinteger(state,p.percent);lua_setfield(state,-2,"percent");
    lua_pushinteger(state,p.files);lua_setfield(state,-2,"files");
    lua_pushinteger(state,p.folders);lua_setfield(state,-2,"folders");
    lua_pushinteger(state,p.errors);lua_setfield(state,-2,"failed");
    return 1;
}

#endif
int open_library(lua_State* state) {
    static const luaL_Reg methods[] = {{"start",start},{"outfit_source",outfit_source},
                                       {"skeleton_installed",skeleton_installed},{"peek",peek},{"inputs",inputs},{"publish",publish},{"materialize",materialize},
                                       {"material",material},{"finish",finish},{"with_global_frame",with_global_frame},
#ifdef WMP_ALMA_CARRIER_QUALIFICATION
                                       {"lease_alma",lease_alma},
#else
                                       {"request_uninstall",request_uninstall},{"uninstall_pending",uninstall_pending},
                                       {"begin_uninstall",begin_uninstall},{"uninstall_progress",uninstall_progress},
                                       {"lifetimeguard_status",wmp_lifetimeguard_external_status},
                                       {"activate",activate},{"face",face},{"sha256",hash_bytes},{"baseline",baseline_resource},
                                       {"face_inputs",face_inputs},{"stage_face",stage_face},{"early_face_source",early_face_source},
                                       {"personal_cache_read",personal_cache_read},{"personal_cache_write",personal_cache_write},
                                       {"personal_cache_full_version",personal_cache_full_version},{"stage_personal_whole_face",stage_personal_whole_face},
                                       {"early_catalog",early_catalog},{"packed_foot_mesh",packed_foot_mesh},{"startup_timing",startup_timing},{"scan_startup_paths",scan_startup_paths},
                                       {"stage_legacy",stage_legacy},{"verify_legacy_dependency",verify_legacy_dependency},
                                       {"stage_author",stage_author},
#endif
                                       {nullptr,nullptr}};
    luaL_newlib(state, methods);
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
    lua_pushboolean(state, true);
    lua_setfield(state, -2, "live_face_types");
    if (active_installation) {
        const auto& detail = active_installation->diagnosis();
        lua_createtable(state, 0, 7);
        lua_pushstring(state, detail.filesystem);
        lua_setfield(state, -2, "filesystem");
        lua_pushinteger(state, detail.directory_error);
        lua_setfield(state, -2, "directory_error");
        lua_pushinteger(state, detail.standard_error);
        lua_setfield(state, -2, "standard_info_error");
        lua_pushstring(state, detail.step);
        lua_setfield(state, -2, "step");
        lua_pushinteger(state, detail.legacy_error);
        lua_setfield(state, -2, "legacy_id_error");
        lua_pushinteger(state, detail.volume_error);
        lua_setfield(state, -2, "volume_error");
        lua_pushboolean(state, detail.runtime_only);
        lua_setfield(state, -2, "runtime_only");
        lua_setfield(state, -2, "session_registration");
    }
#endif
    return 1;
}

#ifndef WMP_ALMA_CARRIER_QUALIFICATION
// 同步调用只传 JSON 字节，不在两个 Lua 状态间借用对象，也不持有上一条命令。
// 主状态的实参在同步调用期间由 Lua 栈保活。离开作用域后立即撤销私有端的读写入口。
struct SkeletonExchange {
    std::string_view command;
    std::string reply;
};
thread_local SkeletonExchange* current_exchange = nullptr;

int read_skeleton_command(lua_State* state) {
    if (!current_exchange) return 0;
    const auto command = current_exchange->command;
    lua_pushlstring(state, command.data(), command.size());
    return 1;
}

int send_skeleton_response(lua_State* state) {
    if (!current_exchange || !current_exchange->reply.empty()) return error_result(state, "skeleton_request_inactive");
    const auto bytes = argument(state, 1);
    if (bytes.empty()) return error_result(state, "skeleton_response_empty");
    try {
        current_exchange->reply.assign(bytes);
    } catch (...) { return error_result(state, "skeleton_response_copy_failed"); }
    lua_pushboolean(state, true);
    return 1;
}

// 只有经过原桥接校验、持有宿主锁的私有状态才能到这里。它可能跨主脚本
// 重置继续生存，故按该状态的注册结果复用，不在进程中保存 lua_State*。
int install_private(lua_State* state) {
    lua_getglobal(state, "WMPStaticSession");
    if (lua_istable(state, -1)) {
        lua_getfield(state, -1, "bindings");
        if (lua_istable(state, -1)) return 0;
        return luaL_error(state, "WMP private session occupied");
    }
    if (!lua_isnil(state, -1)) return luaL_error(state, "WMP private session occupied");
    lua_pop(state, 1);
    static const luaL_Reg api[] = {
        {"uninstall_pending", uninstall_pending}, {"with_global_frame", with_global_frame},
        {"scan_startup_paths", scan_startup_paths}, {"packed_foot_mesh", packed_foot_mesh},
        {"skeleton_command", read_skeleton_command}, {"skeleton_response", send_skeleton_response},
        {nullptr, nullptr}};
    luaL_newlib(state, api);
    lua_createtable(state, 0, 20);
    wmp::bindings::skeleton(state);
    lua_setfield(state, -2, "bindings");
    lua_setglobal(state, "WMPStaticSession");
    return 0;
}

bool prepare_private(lua_State* state) {
    const int saved = lua_gettop(state);
    if (!lua_checkstack(state, 2)) return false;
    lua_pushcfunction(state, install_private);
    const int status = lua_pcall(state, 0, 0, 0);
    lua_settop(state, saved);
    return status == LUA_OK;
}

int exchange_private(lua_State* state) {
    if (current_exchange) return error_result(state, "skeleton_busy");
    const auto dispatch = wmp::bindings::checked_bridge();
    if (!dispatch) return error_result(state, "bonesystem_bridge_unavailable");
    const auto request = argument(state, 1);
    if (request.empty()) return error_result(state, "skeleton_command_invalid");
    SkeletonExchange transfer{request, {}};
    current_exchange = &transfer;
    const auto reason = dispatch(state, prepare_private);
    current_exchange = nullptr;
    if (reason) return error_result(state, reason);
    if (transfer.reply.empty()) return error_result(state, "skeleton_response_missing");
    lua_pushlstring(state, transfer.reply.data(), transfer.reply.size());
    return 1;
}

int bootstrap_private(lua_State* state) {
    const auto checked = wmp::bindings::checked_bridge();
    if (checked) {
        const auto reason = checked(state, prepare_private);
        return reason ? error_result(state, reason) : 0;
    }
    const auto dispatch = wmp::bindings::bridge();
    return dispatch ? dispatch(state, prepare_private) : luaL_error(state, "WMP bridge unavailable");
}
#endif

int install(lua_State* state) {
    lua_getglobal(state, "WMPStaticSession");
    if (!lua_isnil(state, -1)) return luaL_error(state, "WMPStaticSession global already occupied");
    lua_pop(state, 1);
    open_library(state);
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
    wmp::bindings::main_table(state, bootstrap_private, exchange_private);
    if (!initial_lua_seen.exchange(true)) {
        lua_pushboolean(state, true);
        lua_pushcclosure(state, activate, 1);
        lua_setfield(state, -2, "activate");
        lua_pushcfunction(state, startup_clock_us);
        lua_setfield(state, -2, "startup_clock_us");
        lua_pushcfunction(state, store_startup_timing);
        lua_setfield(state, -2, "store_startup_timing");
    }
#endif
    lua_setglobal(state, "WMPStaticSession");
    return 0;
}

void state_created(lua_State* state) {
    ref->lock_lua();
    const int top = lua_gettop(state);
    lua_pushcfunction(state, install);
    const int result = lua_pcall(state, 0, 0, 0);
    lua_settop(state, top);
    ref->unlock_lua();
    if (result != LUA_OK && ref->log_error) ref->log_error("[WMPStaticSession] Lua registration failed (%d)", result);
}
} // namespace

extern "C" __declspec(dllexport) int luaopen_WMPStaticSession(lua_State* state) { return open_library(state); }

extern "C" __declspec(dllexport) void reframework_plugin_required_version(REFrameworkPluginVersion* out) {
    out->major = REFRAMEWORK_PLUGIN_VERSION_MAJOR;
    out->minor = REFRAMEWORK_PLUGIN_VERSION_MINOR;
    out->patch = 0;
    out->game_name = nullptr;
}


#ifndef WMP_ALMA_CARRIER_QUALIFICATION
namespace {
int stock_ref_module_anchor;

bool uses_game_plugin_directory(const std::filesystem::path& root) {
    HMODULE module{};
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                            GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            reinterpret_cast<LPCWSTR>(&stock_ref_module_anchor), &module)) return false;
    wchar_t path[MAX_PATH];
    const auto length = GetModuleFileNameW(module, path, MAX_PATH);
    if (!length || length >= MAX_PATH) return false;
    const auto installed = std::filesystem::path(std::wstring_view(path, length));
    std::error_code error;
    return _wcsicmp(installed.filename().c_str(), L"WMPStaticSession.dll") == 0
        && std::filesystem::equivalent(installed.parent_path(), root / L"reframework/plugins", error);
}

void try_stock_ref_startup(const std::filesystem::path& root, const REFrameworkSDKData* sdk_data) noexcept {
    const auto started = std::chrono::steady_clock::now();
    if (ref->log_info) ref->log_info("WMP_STOCK_REF_EARLY begin");
    const char* status = "deferred";
    const char* reason = "stock_ref_early_not_published";
    try {
        if (!uses_game_plugin_directory(root)) {
            reason = "plugin_outside_game_directory";
        } else if (!wmp::early_static::metadata_available(sdk_data)) {
            reason = "public_sdk_metadata_unavailable";
        } else if (wmp::early_static::run(root, sdk_data, open_library, activate, startup_clock_us, store_startup_timing)) {
            status = "published";
            reason = "ok";
        }
    } catch (...) {
        status = "exception";
        reason = "stock_ref_early_host_exception";
    }
    if (ref->log_info) {
        const auto elapsed = std::chrono::duration_cast<std::chrono::microseconds>(
            std::chrono::steady_clock::now() - started).count();
        ref->log_info("WMP_STOCK_REF_EARLY result=%s us=%lld reason=%s", status,
                      static_cast<long long>(elapsed), reason);
    }
}
} // namespace
#endif

extern "C" __declspec(dllexport) bool reframework_plugin_initialize(const REFrameworkPluginInitializeParam* init) {
    if (ref || !init || !init->version || !init->version->game_name ||
        _stricmp(init->version->game_name, "mhwilds") != 0 || !init->functions ||
        !init->functions->lock_lua || !init->functions->unlock_lua || !init->functions->on_lua_state_created)
        return false;
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
    // 与退出清理器共享安装目录标识。一般启动只登记一次；旧进程正在清理时才等待。
    if (const auto root = personal_face::current_game_root()) {
        static uninstall::SessionGuard active_session(*root);
        active_installation = &active_session;
        const auto& detail = active_session.diagnosis();
        if (init->functions->log_info) {
            if (!active_session)
                init->functions->log_info("[WMPStaticSession] Could not register session (%lu) step=%s",
                                          active_session.error(), detail.step);
            init->functions->log_info("[WMPStaticSession] session=%s filesystem=%s OpenDirectory=%lu FileStandardInfo=%lu "
                                      "FileIdInfo=%lu VolumeInfo=%lu runtime_only=%d", detail.step, detail.filesystem,
                                      detail.directory_error, detail.standard_error, detail.legacy_error,
                                      detail.volume_error, int(detail.runtime_only));
        }
        if (!active_session) return false;
        cleanup_capable = static_cast<bool>(active_session);
    }
#endif
    ref = init->functions;
    sdk = init->sdk;
    if (ref->on_lua_state_created(state_created)) {
#ifndef WMP_ALMA_CARRIER_QUALIFICATION
        // Native plug-in initialization precedes autorun, including SKS scans.
        if (const auto root = personal_face::current_game_root()) {
            const auto started = std::chrono::steady_clock::now();
            // 先清死进程留下的公开入口，再归档旧版发布目录；常规启动不改写有效资源。
            const auto recovered = publication::recover_retired_resources(*root);
            if (ref->log_info && (recovered.junctions || recovered.files || recovered.blocked)) {
                ref->log_info("[WMPStaticSession] Retired roots detached=%zu files=%zu directories=%zu blocked=%zu",
                              recovered.junctions, recovered.files, recovered.directories, recovered.blocked);
            }
            const auto moved = recovered.blocked ? 0 : publication::archive_retired_payloads(*root);
            if (moved && ref->log_info) {
                const auto elapsed = std::chrono::duration_cast<std::chrono::microseconds>(
                    std::chrono::steady_clock::now() - started).count();
                ref->log_info("[WMPStaticSession] Archived %llu retired payloads before autorun in %lld us",
                              static_cast<unsigned long long>(moved), static_cast<long long>(elapsed));
            }
            if (!active_installation || !active_installation->diagnosis().runtime_only)
                try_stock_ref_startup(*root, init->sdk);
            // 本轮首批装配优先。慢速清理异步运行，缺少工具不能妨碍正常换装。
            if (cleanup_capable && uses_game_plugin_directory(*root) &&
                !uninstall::schedule(*root, recovered.blocked==0) && ref->log_info)
                ref->log_info("[WMPStaticSession] Deferred cleanup unavailable");
        }
#endif
        return true;
    }
    ref = nullptr;
    sdk = nullptr;
    return false;
}

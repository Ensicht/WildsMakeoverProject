#pragma once

#include "Equipment.hpp"
#include "FaceStore.hpp"
#include "ProcessResourcePublisher.hpp"
#include <nlohmann/json.hpp>
#include <cstring>
#include <string>

namespace wmp::static_npc::face_material {

struct FixedInput {
    std::string_view path;
    Digest digest;
    bool official_reference_only = false; // Verify the stock bytes without claiming the live resource path.
};
struct StoredSource {
    std::string_view path, archive;
    std::uint64_t archive_bytes, offset, stored_bytes;
    Digest stored_digest;
};

// Authenticated offline Rsz/appearance/voice input, embedded with the
// target-private female VisualSetting. The donor is intentionally absent.
struct Template {
    std::string_view asset, npc, canonical, private_equipment, private_face;
    std::int32_t fixed_id;
    std::int32_t native_core, female_core;
    Digest original_visual, redirected_visual;
    std::span<const std::uint8_t> visual;
    std::span<const FixedInput> inputs;
    std::array<std::size_t, 4> token_offsets{};
    std::string_view native_voice_route = "native_voice_route_unverified";
    bool selected_donor_identity = false;
    bool null_body = false;
    bool whole_stock_donor = false;
    std::string_view hunter_face_prefab{};
    // An optional cosmetic projection retains these fields from the recipient.
    std::string_view recipient_graph{};
    int32_t recipient_identity{};
    Digest recipient_base_visual{};
};

struct Stage {
    std::string source;
    Bytes face;
    Digest digest;
    std::string resolution;
    std::optional<uint64_t> source_observed_at;
    std::optional<unsigned> source_role_slot;
    std::string_view stock_type{};
    std::string_view appearance_type{};
};

struct Generated {
    const Template* model = nullptr;
    std::string equipment, face;
    Bytes visual;
    Digest visual_digest;
};

inline std::optional<Generated> build(const Template& item, std::string_view token) {
    if (!publication::detail::valid_generation(token)) return {};
    Generated out;
    out.model = &item;
    out.visual.assign(item.visual.begin(), item.visual.end());
    for (const auto offset : item.token_offsets) {
        if (offset > out.visual.size() || out.visual.size() - offset < token.size() * 2) return {};
        for (std::size_t i = 0; i < token.size(); ++i) {
            auto& code = out.visual[offset + 2*i];
            if (code != 'f' || out.visual[offset + 2*i + 1] != 0) return {};
            code = static_cast<std::uint8_t>(token[i]);
        }
    }
    const auto path = [&](std::string_view stock, std::string_view extension) {
        return std::string(stock.substr(0, stock.size() - extension.size())) + "_" + std::string(token) +
               std::string(extension);
    };
    out.equipment = path(item.private_equipment, "_Equip.user.3");
    out.face = path(item.private_face, "_Face.user.3");
    const auto digest = sha256(out.visual);
    if (!digest) return {};
    out.visual_digest = *digest;
    return out;
}

// Only a resource provider that observed the target from before lookup and
// still owns its dispatch fence may supply this evidence. A missing log
// entry, unspawned actor, or late cache miss cannot issue a fence.
struct LookupFence {
    std::string_view asset;
    std::uint64_t process_birth;
    std::int32_t fixed_id;
    std::span<const FixedInput> winning_inputs;
};

inline std::optional<std::uint32_t> read_u32(std::span<const std::uint8_t> bytes, std::size_t offset) {
    if (offset > bytes.size() || bytes.size() - offset < 4) return {};
    std::uint32_t result = 0;
    for (std::size_t i = 0; i < 4; ++i) result |= static_cast<std::uint32_t>(bytes[offset+i]) << (i*8);
    return result;
}

// 发布时使用当前引擎的类型签名。缓存摘要仍按旧版的规范编码验证。
struct LiveFaceTypes {
    std::unordered_map<std::uint32_t, std::uint32_t> crc;
    bool weapon_layout_verified = false;
};

struct PublishedFace {
    Bytes bytes;
    Digest digest;
    bool table_aligned, updated_empty_type;
};

inline std::optional<PublishedFace> prepare_face_for_game(const Stage& source, const LiveFaceTypes& live) {
    constexpr std::size_t user_header = 48, rsz_header = 48;
    constexpr std::size_t native_table = rsz_header + 4, previous_table = rsz_header + 8;
    constexpr std::uint32_t weapon_editor_type = 0x1fd4db4d;
    const auto field = [&](std::size_t offset) { return read_u32(source.face, offset); };
    const auto count = field(user_header+12).value_or(0);
    const auto table = field(user_header+24).value_or(0);
    const auto data = field(user_header+32).value_or(0);
    if (field(0) != 0x00525355u || field(32) != user_header || field(user_header) != 0x005a5352u ||
        field(user_header+8) != 1u || field(user_header+16) != 0u ||
        count < 3 || count > 513 || (table != native_table && table != previous_table) ||
        data < table + count*8 || user_header + data > source.face.size()) return {};
    PublishedFace output{source.face, source.digest, table != native_table, false};
    if (output.table_aligned) {
        // 原生表从最后一个根对象索引后紧接开始，实例数据的起点保持不变。
        const auto length = static_cast<std::size_t>(count) * 8;
        std::memmove(output.bytes.data() + user_header + native_table,
                     output.bytes.data() + user_header + table, length);
        std::fill_n(output.bytes.data() + user_header + native_table + length, table - native_table, std::uint8_t{});
        output.bytes[user_header + 24] = static_cast<std::uint8_t>(native_table);
    }
    for (std::uint32_t i = 1; i < count; ++i) {
        const auto offset = user_header + table + i * 8;
        const auto type = field(offset).value_or(0);
        const auto crc = field(offset+4);
        const auto actual = live.crc.find(type);
        if (!crc || !type) return {};
        if (actual == live.crc.end() || actual->second == *crc) continue;
        // 这个内嵌对象的已知序列化布局为空。当前引擎的运行时成员与原生文件样本对应时，
        // 更新其类型签名不会改变捏脸、身体字段或武器装备。
        if (type != weapon_editor_type || !live.weapon_layout_verified) return {};
        const auto next = user_header + native_table + i * 8 + 4;
        std::memcpy(output.bytes.data() + next, &actual->second, sizeof(actual->second));
        output.updated_empty_type = true;
    }
    if (output.table_aligned || output.updated_empty_type) {
        const auto digest = sha256(output.bytes);
        if (!digest) return {};
        output.digest = *digest;
    }
    return output;
}

inline bool npc_face_user(std::span<const std::uint8_t> bytes) {
    // StaticFaceCodec emits bounded USERs with one RSZ root, no resource or
    // userdata externals, and a female tribal root immediately below its wrapper.
    constexpr std::size_t usr = 48, rsz = 48, terminal_bytes = 26 * 4;
    if (bytes.size() > 64 * 1024 || bytes.size() < usr + rsz + terminal_bytes) return false;
    const auto field = [&](std::size_t offset) { return read_u32(bytes, offset); };
    if (field(0) != 0x00525355u || field(4) != 0u || field(8) != 0u || field(12) != 0u ||
        field(16) != usr || field(20) != 0u || field(24) != usr || field(28) != 0u ||
        field(32) != usr || field(36) != 0u || field(40) != 0u || field(44) != 0u ||
        field(usr) != 0x005a5352u || field(usr+4) != 16u || field(usr+8) != 1u || field(usr+16) != 0u ||
        field(usr+20) != 0u || field(usr+28) != 0u || field(usr+36) != 0u || field(usr+44) != 0u)
        return false;
    const auto count = field(usr+12).value_or(0);
    const auto table_offset = field(usr+24).value_or(0);
    const auto data_offset = field(usr+32).value_or(0);
    if (count < 4 || count > 513 || table_offset != rsz + 8 || field(usr+rsz) != count-1 ||
        data_offset % 16 != 0 || data_offset < table_offset + count*8 ||
        usr + static_cast<std::size_t>(data_offset) > bytes.size() - terminal_bytes ||
        field(usr+40) != data_offset || field(usr+table_offset) != 0u || field(usr+table_offset+4) != 0u)
        return false;
    const auto types = usr + table_offset;
    const auto root = types + (count-2)*8;
    if (field(root) != 0x24314980u || field(root+4) != 0xa15a3fedu ||
        field(root+8) != 0x59b3daa0u || field(root+12) != 0xff5f5a93u ||
        field(bytes.size()-4) != count-2) return false;
    const auto tail = bytes.size() - terminal_bytes;
    for (std::size_t i = 0; i < 25; ++i) {
        const auto ref = field(tail+i*4).value_or(0);
        // A generated CharaEdit is consumed by CharaMakeApply. Its final BodyDetails
        // reference is required just like the facial branches, even for a sparse receiver.
        if (!ref || ref >= count-2) return false;
    }
    return true;
}

inline bool personal_face_user(std::span<const std::uint8_t> bytes, std::string_view subtype) {
    constexpr std::size_t usr = 48, rsz = 48;
    const bool protagonist = subtype == "app.characteredit.protagonist.cXXAppearance";
    if (!protagonist && subtype != "app.characteredit.tribes.cXXAppearance") return false;
    const std::size_t terminal_fields = protagonist ? 49 : 26;
    const auto terminal = terminal_fields * 4;
    if (bytes.size() > 64 * 1024 || bytes.size() < usr + rsz + terminal) return false;
    const auto field = [&](std::size_t offset) { return read_u32(bytes, offset); };
    const auto count = field(usr+12).value_or(0);
    const auto table = field(usr+24).value_or(0);
    const auto data = field(usr+32).value_or(0);
    if (field(0) != 0x00525355u || field(4) != 0u || field(8) != 0u || field(12) != 0u ||
        field(16) != usr || field(20) != 0u || field(24) != usr || field(28) != 0u ||
        field(32) != usr || field(36) != 0u || field(40) != 0u || field(44) != 0u ||
        field(usr) != 0x005a5352u || field(usr+4) != 16u || field(usr+8) != 1u || field(usr+16) != 0u ||
        field(usr+20) != 0u || field(usr+28) != 0u || field(usr+36) != 0u || field(usr+44) != 0u ||
        count < 4 || count > 513 || table != rsz + 8 || field(usr+rsz) != count-1 ||
        data % 16 != 0 || data < table + count*8 || static_cast<std::size_t>(data) > bytes.size() - usr - terminal ||
        field(usr+40) != data || field(usr+table) != 0u || field(usr+table+4) != 0u) return false;
    const auto root = usr + table + (count-2)*8;
    if (field(root) != (protagonist ? 0x14f0ca6du : 0x24314980u) ||
        field(root+4) != (protagonist ? 0x0b39b7a6u : 0xa15a3fedu) ||
        field(root+8) != 0x59b3daa0u || field(root+12) != 0xff5f5a93u ||
        field(bytes.size()-4) != count-2) return false;
    const auto first = bytes.size() - terminal;
    if (!field(first).value_or(0) || !field(bytes.size()-8).value_or(0)) return false;
    for (std::size_t i = 0; i + 1 < terminal_fields; ++i) {
        if (field(first + 4*i).value_or(count) >= count-2) return false;
    }
    return true;
}

inline bool payload_gender_identity(std::span<const std::uint8_t> bytes, std::int32_t expected) {
    // The selected-donor codec writes the typed scalar and identity object
    // immediately before the 25-reference female tribal root and its wrapper.
    constexpr std::size_t usr = 48, tail_bytes = 26 * 4;
    const auto field = [&](std::size_t offset) { return read_u32(bytes, offset); };
    const auto count = field(usr + 12).value_or(0);
    const auto types = usr + field(usr + 24).value_or(0);
    if (count < 6 || bytes.size() < tail_bytes + 8) return false;
    const auto scalar = types + (count - 4) * 8;
    const auto identity = scalar + 8;
    const auto tail = bytes.size() - tail_bytes;
    return field(scalar) == 0x3a9c0cd3u && field(scalar + 4) == 0x8b5b6f6eu &&
        field(identity) == 0x528bd145u && field(identity + 4) == 0x99062beau &&
        field(tail) == count - 3 && field(tail - 4) == count - 4 &&
        field(tail - 8) == static_cast<std::uint32_t>(expected);
}

inline const char* seal_face(const Template& item, std::string_view source,
                             std::span<const std::uint8_t> bytes, std::string_view frozen_donor,
                             std::uint32_t seed, const nlohmann::json& selected_sources, Stage& output) {
    if (item.whole_stock_donor) return "whole_stock_donor_requires_native_stage";
    if (frozen_donor.empty()) return "face_sources_pending";
    if (!selected_sources.is_array() || std::none_of(selected_sources.begin(), selected_sources.end(),
        [&](const nlohmann::json& selected) {
            return selected.is_string() && selected.get_ref<const std::string&>() == source;
        }))
        return "face_donor_not_selected";
    try {
        const auto receipt = nlohmann::json::parse(frozen_donor);
        if (receipt.at("schema").get_ref<const std::string&>() != "wmp.static-face.v1" ||
            receipt.at("seed") != seed || receipt.at("actor").get_ref<const std::string&>() != item.canonical ||
            receipt.at("source").get_ref<const std::string&>() != source)
            return "face_donor_receipt_changed";
        if (!face_origin::valid_resolution(receipt, source)) return "face_donor_receipt_invalid";
        if (item.recipient_graph.empty() && receipt.contains("appearance_sha256"))
            return "managed_complete_face_payload_invalid";
        if (!npc_face_user(bytes)) return item.null_body ? "face_body_source_required" : "face_payload_invalid";
        if (!item.recipient_graph.empty()) {
            if (!payload_gender_identity(bytes, item.recipient_identity))
                return "recipient_gender_identity_mismatch";
        } else if (item.selected_donor_identity) {
            const auto identity = receipt.find("gender_identity");
            if (identity == receipt.end()) return "face_donor_gender_identity_unavailable";
            const auto typed = face_origin::gender_identity(*identity);
            if (!typed || !payload_gender_identity(bytes, *typed)) return "face_donor_gender_identity_mismatch";
        }
        const auto digest = sha256(bytes);
        if (!digest) return "face_payload_hash_failed";
        if (!output.face.empty())
            return output.source == source && output.digest == *digest ? nullptr : "face_material_already_staged";
        Stage candidate{std::string(source), Bytes(bytes.begin(), bytes.end()), *digest,
                        receipt.value("resolution", std::string("managed_capture")), {}, {}};
        if (receipt.contains("source_observed_at")) candidate.source_observed_at = receipt.at("source_observed_at").get<uint64_t>();
        if (receipt.contains("source_role_slot")) candidate.source_role_slot = receipt.at("source_role_slot").get<unsigned>();
        output = std::move(candidate);
        return nullptr;
    } catch (const nlohmann::json::exception&) {
        return "face_donor_receipt_invalid";
    } catch (const std::bad_alloc&) {
        return "face_payload_allocation_failed";
    }
}

inline const char* attach(const Template& item, const Stage* staged, const LookupFence* proof,
                           std::uint64_t process_birth, publication::Resource& output) {
    if (!proof || !process_birth || proof->process_birth != process_birth || proof->asset != item.asset ||
        proof->fixed_id != item.fixed_id)
        return "face_lookup_window_unverified";
    const auto matches_winner = [&](const FixedInput& input) {
        const auto found = std::find_if(proof->winning_inputs.begin(), proof->winning_inputs.end(), [&](const auto& row) {
            return row.path == input.path;
        });
        return found != proof->winning_inputs.end() && found->digest == input.digest &&
            std::none_of(found+1, proof->winning_inputs.end(), [&](const auto& row) { return row.path == input.path; });
    };
    if (!matches_winner({item.asset, item.original_visual}) ||
        !std::all_of(item.inputs.begin(), item.inputs.end(), matches_winner))
        return "face_recipient_inputs_unverified";
    if (!staged) return "face_sources_pending";
    if (output.visual_path != item.asset || output.equipment_path != item.private_equipment ||
        item.private_face.empty() || output.equipment.empty() || sha256(item.visual) != item.redirected_visual)
        return "face_recipient_template_changed";
    output.visual = item.visual;
    output.visual_sha256 = item.redirected_visual;
    output.face_path = item.private_face;
    output.face = staged->face;
    output.face_sha256 = staged->digest;
    return nullptr;
}

} // namespace wmp::static_npc::face_material

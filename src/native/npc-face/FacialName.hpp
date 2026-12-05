#pragma once
#include <array>
#include <string_view>

namespace wmp::npc_face {
// Same accepted names as Skeleton.make_quest_face_relay.facial_name for valid
// UTF-16 identifiers. Lua's limit is UTF-8 bytes, not UTF-16 code units.
inline bool facial_name(std::u16string_view name) noexcept {
    if (name.size() > 96) return false;
    std::array<char, 96> ascii{};
    std::size_t bytes{};
    for (std::size_t i = 0; i < name.size(); ++i) {
        const auto c = name[i];
        ascii[i] = c < 128 ? static_cast<char>(c) : char(127);
        if (c < 128) ++bytes;
        else if (c < 0x800) bytes += 2;
        else if (c >= 0xd800 && c <= 0xdbff) {
            if (++i == name.size() || name[i] < 0xdc00 || name[i] > 0xdfff) return false;
            ascii[i] = char(127);
            bytes += 4;
        } else if (c >= 0xdc00 && c <= 0xdfff) return false;
        else bytes += 3;
        if (bytes > 96) return false;
    }
    const std::string_view text(ascii.data(), name.size());
    for (const auto exact : {"L_Eye", "R_Eye", "L_Eye_Master", "R_Eye_Master", "C_Mouth_Master"})
        if (text == exact) return true;
    const auto size = text.size();
    if (size < 8 || (text[0] != 'L' && text[0] != 'R' && text[0] != 'C') || text[1] != '_'
        || text.substr(size - 6, 4) != "_LOD" || text[size - 2] < '0' || text[size - 2] > '9'
        || text[size - 1] < '0' || text[size - 1] > '9') return false;
    for (std::size_t i = 2; i < size - 6; ++i)
        if (ascii[i] >= 'A' && ascii[i] <= 'Z') ascii[i] = char(ascii[i] + ('a' - 'A'));
    const std::string_view stem(ascii.data() + 2, size - 8);
    for (const auto token : {"eye", "brow", "lip", "jaw", "cheek", "nose", "nostril", "chin",
                             "mouth", "tongue", "teeth", "forehead"})
        if (stem.find(token) != std::string_view::npos) return true;
    return false;
}
}

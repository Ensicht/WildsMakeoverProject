// Run with the real game root and a new fixture directory under out/.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <bcrypt.h>
#include "../src/native/session/source/GlobalTemplates.hpp"
#include "../src/native/session/source/BaselineResources.hpp"
#include <iostream>
#include <stdexcept>

namespace fs = std::filesystem;
using namespace wmp::static_npc;

static void check(bool value, const char* message) {
    if (!value) throw std::runtime_error(message);
}

static const GlobalStateTemplate& state(std::string_view npc, std::string_view suffix) {
    for (const auto& item : global_templates) {
        const auto source = item.source_visual.empty() ? item.asset : item.source_visual;
        if (item.npc == npc && source.ends_with(suffix)) return item;
    }
    throw std::runtime_error("fixture state missing");
}

static std::string_view source_of(const GlobalStateTemplate& item) {
    return item.source_visual.empty() ? item.asset : item.source_visual;
}

static void fixture_pak(const fs::path& root, const std::array<std::pair<std::string_view, std::string>, 2>& files) {
    struct Header { char magic[4]; std::uint8_t major, minor; std::uint16_t flags; std::uint32_t count, pad; };
    struct Entry { std::uint32_t low, high; std::uint64_t offset, packed, expanded, flags, checksum; };
    static_assert(sizeof(Header) == 16 && sizeof(Entry) == 48);
    std::ofstream output(root / L"re_chunk_000.pak", std::ios::binary);
    const Header header{{'K','P','K','A'},4,0,0,2,0};
    output.write(reinterpret_cast<const char*>(&header), sizeof(header));
    std::uint64_t offset = sizeof(Header) + 2*sizeof(Entry);
    for (const auto& [source, bytes] : files) {
        const auto key = publication::pak::key(source);
        const Entry entry{static_cast<std::uint32_t>(key >> 32), static_cast<std::uint32_t>(key),
            offset, bytes.size(), bytes.size(), 0, 0};
        output.write(reinterpret_cast<const char*>(&entry), sizeof(entry));
        offset += bytes.size();
    }
    for (const auto& [source, bytes] : files) {
        (void)source;
        output.write(bytes.data(), static_cast<std::streamsize>(bytes.size()));
    }
    check(output.good(), "fixture PAK write failed");
}

int wmain(int argc, wchar_t** argv) {
    try {
        check(argc == 3, "usage: native_baseline.exe <game root> <new fixture root>");
        const fs::path game(argv[1]), fixture(argv[2]);
        check(fixture.is_absolute() && !fs::exists(fixture), "fixture root must be new and absolute");
        const auto& nata = state("NPC101_00_004", "_VisualSetting_99.user.3");
        const auto& alma = state("NPC102_00_001", "_00_VisualSetting.user.3");
        const packed_mesh::Index packed(game);
        check(!packed.read("art/model/character/ch03/035/001/4/ch03_035_0014.mesh.241111606").bytes.empty(),
            "existing packed Mesh consumer failed");
        std::array<std::pair<std::string_view, std::string>, 2> originals;
        const std::array<const GlobalStateTemplate*, 2> states{&nata, &alma};
        for (std::size_t i=0; i<states.size(); ++i) {
            const auto source = source_of(*states[i]);
            auto raw = packed.read_user(source.substr(std::string_view("natives/STM/").size()));
            check(!raw.bytes.empty(), "real PAK original USER extraction failed");
            check(sha256({reinterpret_cast<const uint8_t*>(raw.bytes.data()), raw.bytes.size()}) ==
                states[i]->original_visual_digest, "real USER differs from the original template proof");
            originals[i] = {source, std::move(raw.bytes)};
        }
        std::cout << "Nata and Alma original USER extraction/proof passed\n";
        fs::create_directories(fixture);
        fixture_pak(fixture, originals);
        fs::path mounted;
        {
            baseline::Resources resources;
            check(!resources.source_index(source_of(nata)), "unpublished source resolved as a private baseline");
            baseline::Resources::Reply first;
            const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(30);
            do {
                first = resources.get(fixture, 0, source_of(nata), nata.original_visual_digest);
                if (first.reason && std::string_view(first.reason) == "baseline_pending") Sleep(10);
                else break;
            } while (std::chrono::steady_clock::now() < deadline);
            check(!first.reason, first.reason ? first.reason : "baseline missing");
            mounted = fixture / "natives/STM" / (first.path + ".3");
            const publication::detail::Handle read(CreateFileW(mounted.c_str(), GENERIC_READ, FILE_SHARE_READ,
                nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr));
            check(static_cast<bool>(read), "baseline cannot be read through the published path");
            std::string bytes(originals[0].second.size(), '\0');
            DWORD received{};
            check(ReadFile(read.value, bytes.data(), static_cast<DWORD>(bytes.size()), &received, nullptr) &&
                received == bytes.size() && bytes == originals[0].second, "baseline USER bytes changed");
            const publication::detail::Handle write(CreateFileW(mounted.c_str(), GENERIC_WRITE,
                FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr));
            check(!write, "baseline lease permitted writing");
            const auto again = resources.get(fixture, 0, source_of(nata), nata.original_visual_digest);
            check(!again.reason && again.path == first.path, "baseline changed across repeated calls");
            const auto second = resources.get(fixture, 1, source_of(alma), alma.original_visual_digest);
            check(!second.reason && second.path != first.path, "shared-catalog source baseline missing");
            const auto first_asset = "natives/STM/" + first.path + ".3";
            const auto second_asset = "natives/STM/" + second.path + ".3";
            check(resources.source_index(first_asset) == 0, "restored Nata private USER lost its source");
            check(resources.source_index(second_asset) == 1, "restored Alma private USER lost its source");
            check(!resources.source_index("natives/STM/GameDesign/NPC/Character/WMPBaseline/other-process/VisualSetting_0.user.3"),
                "unpublished private path was accepted");
            check(!resources.source_index(source_of(alma)), "original asset was mistaken for a private alias");
            baseline::Resources foreign;
            check(!foreign.source_index(first_asset), "private aliases escaped their process resource owner");
            // A fresh Lua owner still calls the same native process resource table.
            const auto resolve_after_lua_reset = [&](std::string_view asset) {
                const auto index = resources.source_index(asset);
                check(index.has_value(), "private baseline source missing after Lua reset");
                return resources.get(fixture, *index, source_of(*states[*index]), states[*index]->original_visual_digest);
            };
            for (int cycle = 0; cycle < 3; ++cycle) {
                check(resolve_after_lua_reset(first_asset).path == first.path, "reassignment changed Nata baseline");
                check(resolve_after_lua_reset(second_asset).path == second.path, "reassignment changed Alma baseline");
            }
            const auto wrong = resources.get(fixture, 2, source_of(nata), alma.original_visual_digest);
            check(wrong.reason && std::string_view(wrong.reason) == "baseline_source_changed", "changed source accepted");
        }
        check(GetFileAttributesW(mounted.c_str()) == INVALID_FILE_ATTRIBUTES, "baseline mount survived lease close");
        const auto payloads = fixture / L"reframework/data/WildsMakeoverProject/Baseline";
        check(fs::is_empty(payloads), "baseline payload survived owner close");
        std::cout << "Baseline private lease, read-only access, reuse, source rejection and retirement passed\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}

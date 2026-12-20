// Build with the Session inputs. Run as MonsterHunterWilds.exe in a new
// fixture directory on the same volume as the game's official PAK files.
#include "../src/native/session/source/Session.cpp"
#include <iostream>

static void require(bool ok, std::string_view message) {
    if (!ok) throw std::runtime_error(std::string(message));
}

static void write_file(const std::filesystem::path& path, std::string_view data) {
    std::filesystem::create_directories(path.parent_path());
    std::ofstream file(path, std::ios::binary);
    file << data;
    require(file.good(), "cannot write fixture file");
}

int wmain(int argc, wchar_t** argv) {
    namespace fs = std::filesystem;
    using namespace std::string_view_literals;
    try {
        require(argc == 3, "usage: MonsterHunterWilds.exe <installed game root> <observed|unobserved>");
        const std::wstring_view scenario(argv[2]);
        require(scenario == L"observed" || scenario == L"unobserved", "unknown fixture scenario");
        const bool observed = scenario == L"observed";
        const auto root = *personal_face::current_game_root();
        require(!fs::exists(root / L"natives") && !fs::exists(root / L"reframework"), "use a new fixture directory");
        const fs::path game(argv[1]);
        require(!fs::equivalent(root, game), "fixture cannot use the installed game directory");
        for (const auto& pak : global_official_paks) {
            const auto path = game / pak.name;
            if (fs::exists(path)) fs::create_hard_link(path, root / pak.name);
        }
        fs::create_directories(root / L"reframework/data/WildsMakeoverProject");
        constexpr auto catalog = "natives/STM/GameDesign/Catalog/"sv;
        write_file(root / (std::string(catalog) + "WMPStaticCatalogDirectory.marker"),
            "WMP Static NPC Catalog directory anchor v1\n");
        write_file(root / L"re2_fw_config.txt", observed
            ? "LooseFileLoader_Enabled=true\nLooseFileLoader_LogAccessedFiles=true\n"
            : "LooseFileLoader_Enabled=true\nLooseFileLoader_LogAccessedFiles=false\n");

        const auto state = [](std::string_view npc, std::string_view file, bool shared) -> const GlobalStateTemplate& {
            const auto found = std::find_if(global_templates.begin(), global_templates.end(), [&](const auto& item) {
                return item.npc == npc && item.asset.ends_with(file) && item.source_visual.empty() != shared;
            });
            require(found != global_templates.end(), "fixture state missing from registry");
            return *found;
        };
        const auto& nata = state("NPC101_00_004", "_VisualSetting_99.user.3", false);
        const auto& alma = state("NPC102_00_001", "_VisualSetting.user.3", true);
        const auto& erik = state("NPC101_00_002", "_VisualSetting.user.3", true);
        const auto& rikard = state("NPC111_01_003", "NPC111_01_003_VisualSetting.user.3", false);
        // The released shared actor marker supplies the directory above Data/Package.
        fs::create_directories((root / alma.source_visual).parent_path().parent_path());
        const std::string_view resident = "natives/STM/GameDesign/NPC/Character/Main/NPC101_00_004/Package/NPC101_00_004_Resident.user.3";
        const auto alma_catalog = std::string(catalog) + "First/Data/NpcCustomVariList_U00001_First.user.3";
        if (observed) {
            fs::create_directories((root / nata.asset).parent_path());
            SYSTEMTIME now{};
            GetLocalTime(&now);
            char date[32]{};
            sprintf_s(date, "[%04d-%02d-%02d %02d:%02d:%02d.%03d]", now.wYear, now.wMonth,
                now.wDay, now.wHour, now.wMinute, now.wSecond, now.wMilliseconds);
            std::ofstream log(root / L"reframework_accessed_files.txt");
            log << date << " [LooseFileLoader] [info] LooseFileLoader constructed\n";
            for (const std::string_view lookup : {resident, std::string_view(alma_catalog)}) {
                log << date << " [LooseFileLoader] [info] " << lookup << '\n';
            }
        }
        write_file(root / erik.source_visual, "another mod owns this NPC");

        session.mode = "static";
        session.stage = Stage::frozen;
        session.seed = 123;
        Json plan{{"schema","wmp.static-plan.v1"},{"seed",session.seed},{"face_sources",{"preset:17"}},
            {"states",Json::array()}};
        for (const auto* item : {&nata, &alma, &erik, &rikard}) {
            Json row{{"asset",item->asset},{"npc",item->npc},{"canonical",item->canonical},
                {"outfit","ch03_035_0012"},{"gender",item == &nata ? 1 : item->gender},
                {"slots",{{35,1},{35,1},{35,1},{35,1},{35,1}}}};
            if (!item->source_visual.empty()) row["source_visual"] = item->source_visual;
            if (item == &nata) row["hunter_face_required"] = true;
            plan["states"].push_back(std::move(row));
        }
        session.plan = plan.dump();
        const Materials* data{};
        if (const auto* error = materialize_once(data)) throw std::runtime_error(error);
        require(data->count == 4, data->coverage);
        const auto index = static_cast<std::size_t>(&nata - global_templates.data());
        const auto* donor = early_face::find("preset:17");
        const auto* stock = age_stock_donors::find("preset:17");
        require(donor && stock && data->faces[index], "fixture has no generated face");
        session.staged_faces[index] = {"preset:17", Bytes(stock->whole_user.begin(), stock->whole_user.end()),
            *sha256(stock->whole_user), "verified_stock", {}, {}, stock->subtype};
        if (const auto* error = publish_files(true, {})) throw std::runtime_error(error);
        const auto receipt = Json::parse(session.publication);
        std::cout << receipt.dump(2) << '\n';
        require(receipt.at("published") == 3, "one conflict must leave three leased states");
        for (const auto& row : receipt.at("states")) {
            const std::string_view asset = row.at("asset").get_ref<const std::string&>();
            const bool conflict = asset == erik.asset;
            if (conflict) {
                require(row.at("status") == "blocked" && row.at("reason") == "shared_source_loose_conflict"
                    && !row.contains("setup_visual"), "an existing override cannot receive a prepared input");
                continue;
            }
            const bool cached = observed && asset != rikard.asset;
            require(row.at("status") == "leased" && row.contains("public_entrance_closed") == cached,
                "only observed entrances must use a private-only lease");
            for (const auto& [path, digest] : {std::pair{"setup_visual","visual_sha256"},
                    {"private_equipment","equipment_sha256"}}) {
                const auto asset_path = publication::detail::extended_path(root / row.at(path).get<std::string>());
                const auto bytes = publication::read_log_prefix(asset_path, 1024 * 1024);
                require(bytes && hex_digest(*sha256({reinterpret_cast<const uint8_t*>(bytes->data()), bytes->size()}))
                    == row.at(digest), "leased USER differs from generated bytes");
            }
            if (asset == nata.asset) {
                require(row.at("face_source") == "preset:17" && fs::is_regular_file(
                    publication::detail::extended_path(root / row.at("private_face").get<std::string>())),
                    "prepared Nata USER lost its frozen face");
            }
        }
        require(fs::exists(root / alma_catalog) != observed, "closed Catalog was mounted or open Catalog was skipped");
        require(fs::exists(root / nata.asset) != observed, "closed direct visual was mounted or open visual was skipped");
        require(fs::is_regular_file(root / rikard.asset), "unaffected native visual lost its public lease");
        return 0;
    } catch (const std::exception& failure) {
        std::cerr << failure.what() << '\n';
        return 1;
    }
}

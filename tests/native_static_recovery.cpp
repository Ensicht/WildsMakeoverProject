// Windows/NTFS. Add src/native/session/generated to the include path and
// link bcrypt.lib. No installed game files required. The sole argument must be a new
// absolute local directory. Keep the fixture for inspection after the run.
#include "../src/native/session/source/ProcessResourcePublisher.hpp"
#include "../src/native/session/source/GlobalTemplates.hpp"
#include <iostream>

using namespace wmp::static_npc;
using namespace wmp::static_npc::publication;
namespace fs = std::filesystem;

static void require(bool ok, const char* why) {
    if (!ok) throw std::runtime_error(why);
}
static void write(const fs::path& name, const Bytes& bytes) {
    const fs::path path(detail::extended_path(name));
    fs::create_directories(path.parent_path());
    std::ofstream out(path, std::ios::binary);
    out.write(reinterpret_cast<const char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
    require(out.good(), "cannot write fixture file");
}
static void junction(const fs::path& name, const fs::path& target) {
    require(fs::create_directories(name), "fixture junction name in use");
    const detail::Handle link(CreateFileW(name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
    require(link && detail::mount(link.value, fs::path(target).make_preferred().native()), "cannot create fixture junction");
}
static bool present(const fs::path& name) {
    return GetFileAttributesW(detail::extended_path(name).c_str()) != INVALID_FILE_ATTRIBUTES;
}
static RecoveryResult recover(const fs::path& root, const char* scenario) {
    const auto result = recover_retired_resources(root);
    std::cout << scenario << ": junctions=" << result.junctions << " copies=" << result.files
              << " directories=" << result.directories << " blocked=" << result.blocked << '\n';
    return result;
}
static Bytes body(const char* type, bool marker = false) {
    Bytes data(256);
    std::memcpy(data.data(), type, 4);
    if (marker) {
        constexpr wchar_t uri[] = L"GameDesign/NPC/Character/WMPStatic/Private/NPC101_00_003/ed4dce04214d9993_Equip.user";
        std::memcpy(data.data() + 48, uri, sizeof(uri));
    }
    return data;
}
int wmain(int argc, wchar_t** argv) {
    try {
        require(argc == 2, "usage: recovery.exe <new fixture directory>");
        const auto base = fs::path(argv[1]).make_preferred();
        require(base.is_absolute() && fs::create_directory(base), "use a fresh absolute fixture directory");
        const std::string visual = "natives/STM/GameDesign/NPC/Character/Main/NPC101_00_003/Data/NPC101_00_003_VisualSetting.user.3";
        const std::string equipment = "natives/STM/GameDesign/NPC/Character/WMPStatic/Private/NPC101_00_003/ed4dce04214d9993_Equip.user.3";
        const auto data = fs::path(visual).parent_path(), owner = fs::path(equipment).parent_path();
        const auto priv = owner.parent_path();
        const auto public_name = fs::path(visual).filename(), private_name = fs::path(equipment).filename();
        const auto old = L"StaticPayload-" + std::to_wstring(GetCurrentProcessId()) + L"-1";
        const auto store = fs::path(L"reframework/WMPStaticPayloads") / old;
        const auto legacy = fs::path(L"reframework/data/WildsMakeoverProject") / old;
        const auto target = std::find_if(global_templates.begin(), global_templates.end(),
            [&](const auto& state) { return state.asset == visual && state.private_equipment == equipment; });
        require(target != global_templates.end(), "missing Nata template");
        const Bytes visual_bytes(target->visual.begin(), target->visual.end());
        Outfit slots;
        slots.fill({35,1});
        const auto generated = assemble_equipment(target->neutral, target->layout, slots);
        require(generated.has_value() && sha256(visual_bytes) == target->visual_digest, "invalid generated Nata material");
        const auto& equipment_bytes = *generated;
        std::cout << "NPC101_00_003 / VisualSetting bytes=" << visual_bytes.size()
                  << " / five-slot equipment bytes=" << equipment_bytes.size() << '\n';
        const Resource row{visual, equipment, visual_bytes, equipment_bytes, *sha256(visual_bytes), *sha256(equipment_bytes)};
        const auto publish = [&](ProcessResourcePublisher& pub, const fs::path& root) {
            return pub.publish(root, std::span(&row, 1));
        };
        const auto init = [&](const char* key) {
            const auto root = base / key;
            fs::create_directories(root / data.parent_path());
            fs::create_directories(root / priv.parent_path());
            fs::create_directories(root / L"reframework/data/WildsMakeoverProject");
            return root;
        };
        {
            const auto root = init("a");
            const auto group = root / store / "Group-1";
            write(group / public_name, visual_bytes);
            junction(root / data, group);
            require(!present(root / priv) && present(root / visual), "public reference without private target");
            ProcessResourcePublisher before;
            const auto conflict = publish(before, root);
            require(conflict.published == 0 && conflict.failure && std::string_view(conflict.failure) == "no_leasable_resources",
                "missing private should not cure orphaned public entrance");
            std::cout << "unrecovered: " << conflict.failure << " / " << conflict.reasons.at(0) << '\n';
            require(recover(root, "manager removed private").junctions == 1 &&
                    !present(root / data) && present(group / public_name), "retired public alias not detached");
            {
                ProcessResourcePublisher after;
                const auto result = publish(after, root);
                require(result.published == 1 && present(root / visual) && present(root / equipment), "republish failed");
                require(recover(root, "live session").junctions == 0 && present(root / equipment) &&
                        present(root / visual), "removed a live lease");
            }
            require(!present(root / data) && !present(root / priv), "normal exit did not release lease");
            require(recover(root, "normal exit").junctions == 0, "normal exit needed repair");
        }
        {
            const auto root = init("b");
            const fs::path catalog = L"natives/STM/GameDesign/Catalog/01_10";
            const fs::path partner = L"natives/STM/GameDesign/NPC/Partner/Character/NPC101_00_006";
            const fs::path accessory = L"natives/STM/GameDesign/Accessory";
            const fs::path package = data.parent_path() / "Package";
            const auto missing = root / store / "Group-8";
            const auto preserved = root / legacy / "Group-2";
            write(preserved / "keep.bin", equipment_bytes);
            junction(root / priv, preserved);
            junction(root / data, missing);
            junction(root / package, missing);
            junction(root / catalog, root / legacy / "Group-3");
            junction(root / accessory, missing);
            junction(root / partner, missing);
            require(recover(root, "unclean shutdown and missing targets").junctions == 6 &&
                    !present(root / data) && !present(root / priv) && !present(root / catalog) &&
                    !present(root / accessory) && !present(root / partner) && present(preserved / "keep.bin"), "lost targets or retained aliases");
            require(archive_retired_payloads(root) == 1 && present(root / store / "Group-2/keep.bin"),
                    "legacy payload archiving failed");
        }
        {
            const auto root = init("c");
            write(root / store / "Group-0" / owner.filename() / private_name, equipment_bytes);
            write(root / legacy / "Group-1" / public_name, visual_bytes);
            write(root / equipment, equipment_bytes);
            write(root / visual, visual_bytes);
            ProcessResourcePublisher before;
            const auto conflict = publish(before, root);
            require(conflict.published == 0, "physical copies did not block");
            const auto fixed = recover(root, "manager restored physical public and private copies");
            require(fixed.files == 2 && fixed.directories == 2 && !present(root / owner) && !present(root / data) &&
                    present(root / legacy / "Group-1" / public_name), "copy recovery failed");
            ProcessResourcePublisher after;
            require(publish(after, root).published == 1, "physical copy still shadows fresh publication");
        }
        {
            const auto root = init("d");
            const auto group = root / store / "Group-2";
            const auto external = base / "foreign";
            write(external / private_name, equipment_bytes);
            junction(root / priv, external);
            junction(root / data, root / store / "Group-3-not-ours");
            junction(root / "natives/STM/GameDesign/Catalog/First",
                     root / "reframework/WMPStaticPayloads" / detail::generation_name() / "Group-7");
            junction(root / "natives/STM/GameDesign/Catalog/00_00", base / "a" / store / "Group-0");
            junction(root / "natives/STM/GameDesign/Accessory", root / store / "Group-1/more");
            junction(root / "natives/STM/GameDesign/NPC/Character/OtherMod", group);
            write(group / private_name, equipment_bytes);
            const auto safe = recover(root, "foreign, nested, malformed and live junctions");
            require(!safe.junctions && !safe.files && present(root / priv) && present(root / data) &&
                    present(external / private_name), "crossed an unrelated junction");
        }
        {
            const auto root = init("e");
            auto changed = visual_bytes;
            changed.back() = 1;
            write(root / visual, changed);
            write(root / store / "Group-2" / public_name, visual_bytes);
            write(root / store / "Group-3" / private_name, equipment_bytes);
            write(root / equipment, equipment_bytes);
            write(root / owner / "UserFile.user.3", visual_bytes);
            write(root / owner / "ed4dce04214d9993_Face.user.3", equipment_bytes);
            write(root / data / "NPC101_00_003_VisualSetting_01.user.3", equipment_bytes);
            write(root / store / "Group-1/NPC101_00_003_VisualSetting_01.user.3", equipment_bytes);
            const auto safe = recover(root, "changed copies and unrelated files");
            require(!safe.files && safe.blocked && !safe.directories && present(root / visual) &&
                    present(root / data / "NPC101_00_003_VisualSetting_01.user.3") &&
                    present(root / owner / "UserFile.user.3") && present(root / owner / "ed4dce04214d9993_Face.user.3") &&
                    present(root / equipment), "unresolved public copy lost private target");
            require(!recover(root, "repeat").files, "non-idempotent recovery");
        }
        {
            const auto root = init("f");
            write(root / visual, visual_bytes);
            write(root / equipment, equipment_bytes);
            const auto foreign = base / "unrelated";
            write(foreign / private_name, equipment_bytes);
            write(foreign / public_name, visual_bytes);
            junction(root / store / "Group-1", foreign);
            require(!recover(root, "reparse point inside archive").files && present(root / visual) &&
                    present(root / equipment), "untrusted archive accepted");
        }
        {
            const auto root = init("g");
            const auto group = root / store / "Group-0";
            write(group / private_name, equipment_bytes);
            write(root / equipment, equipment_bytes);
            write(root / owner / "UserFile.user.3", visual_bytes);
            const auto result = recover(root, "verified file beside ordinary user file");
            require(result.files == 1 && !result.directories && present(root / owner / "UserFile.user.3") &&
                    !present(root / equipment), "removed a nonempty ordinary directory");
        }
        {
            const auto root = init("h");
            const auto group = root / store / "Group-1";
            write(root / visual, visual_bytes);
            write(group / public_name, visual_bytes);
            junction(root / priv, root / store / "Group-0");
            {
                const detail::Handle lock(CreateFileW(detail::extended_path(root / visual).c_str(), GENERIC_READ,
                    FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr));
                require(static_cast<bool>(lock), "fixture lock");
                const auto risk = recover(root, "locked public file");
                require(risk.blocked && present(root / priv) && present(root / visual), "locked entrance lost private alias");
            }
            const auto fixed = recover(root, "manager released lock");
            require(fixed.junctions == 1 && fixed.files == 1 && !present(root / priv) && !present(root / visual),
                    "released lock not recovered");
        }
        {
            const auto root = init("i");
            const fs::path partner = L"natives/STM/GameDesign/NPC/Partner/Character/NPC101_00_006/NPC101_00_006_PartnerEquipParam.user.3";
            const fs::path zone = L"natives/STM/GameDesign/Catalog/03_00/Data/NpcCustomVariList_U00001_00.user.3";
            const fs::path settlement = L"natives/STM/GameDesign/Accessory/_Prefab/Player/Acc000_051.pfb.18";
            write(root / partner, body("USR", true));
            write(root / zone, body("USR", true));
            write(root / settlement, body("PFB", true));
            write(root / store / "Group-1" / partner.filename(), body("USR", true));
            write(root / store / "Group-2/Data" / zone.filename(), body("USR", true));
            write(root / store / "Group-3/_Prefab/Player" / settlement.filename(), body("PFB", true));
            const auto fixed = recover(root, "partner, catalog and settlement copies");
            require(fixed.files == 3 && fixed.directories == 3 && !fixed.blocked, "special entrance copies remain");
        }
        {
            const auto root = init("j");
            const auto baseline = root / "natives/STM/GameDesign/NPC/Character/WMPBaseline";
            const auto stored = root / "reframework/data/WildsMakeoverProject/Baseline";
            const auto retired = old.substr(detail::payload_prefix.size());
            const auto live = detail::generation_name().substr(detail::payload_prefix.size());
            const auto missing = std::to_wstring(GetCurrentProcessId()) + L"-2";
            const auto mismatched = std::to_wstring(GetCurrentProcessId()) + L"-3";
            write(stored / retired / "keep.user.3", equipment_bytes);
            junction(baseline / retired, stored / retired);
            junction(baseline / missing, stored / missing);
            junction(baseline / mismatched, stored / retired);
            junction(baseline / live, stored / live);
            write(baseline / "12345-12345/keep.user.3", equipment_bytes);
            const auto result = recover(root, "baseline exact target, mismatched, missing, physical and live");
            require(result.junctions == 2 && !result.files && !present(baseline / retired) &&
                    !present(baseline / missing) && present(baseline / mismatched) && present(baseline / live) &&
                    present(baseline / "12345-12345/keep.user.3") && present(stored / retired / "keep.user.3"),
                    "baseline recovery ignored ownership boundary");
        }
        // A rewritten URI can still refer to the original private resources.
        // Even identical archive bytes do not establish ownership of that edit.
        for (const std::string_view mode : {"case", "slashes", "mixed"}) {
            const auto root = init(mode.data());
            const auto group = root / store / "Group-0";
            auto changed = visual_bytes;
            constexpr std::wstring_view uri = L"GameDesign/NPC/Character/WMPStatic/Private/";
            const auto first = reinterpret_cast<const std::uint8_t*>(uri.data());
            const auto last = first + uri.size() * sizeof(wchar_t);
            auto cursor = changed.begin();
            unsigned references = 0;
            while ((cursor = std::search(cursor, changed.end(), first, last)) != changed.end()) {
                if (mode != "mixed" || references > 0) {
                    if (mode != "slashes") *cursor = 'g';
                    if (mode != "case") cursor[uri.find(L'/') * sizeof(wchar_t)] = '\\';
                }
                cursor += last - first;
                ++references;
            }
            require(references >= 2, "missing private URIs in Nata template");
            write(root / visual, changed);
            write(root / store / "Group-1" / public_name, changed);
            write(group / owner.filename() / private_name, equipment_bytes);
            if (mode == "slashes") junction(root / priv, group);
            else write(root / equipment, equipment_bytes);
            const auto result = recover(root, mode.data());
            require(result.blocked && !result.files && !result.junctions && !result.directories &&
                    present(root / visual) && present(root / equipment), "rewritten URI lost its private target");
        }
        std::cout << "PASS\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}

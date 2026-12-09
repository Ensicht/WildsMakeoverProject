#pragma once

#include "PackedFootGeometry.hpp"
#include "ProcessResourcePublisher.hpp"
#include "PublicationStartup.hpp"
#include <future>
#include <optional>

namespace wmp::static_npc::baseline {
namespace fs = std::filesystem;

// The process keeps only immutable resource files. Lua owns any USER objects
// loaded from them, independently of the frozen static publication.
class Resources {
    struct Entry {
        std::string path;
        publication::detail::Handle file;
    };
    std::unordered_map<std::size_t, Entry> entries_;
    std::future<std::unique_ptr<packed_mesh::Index>> pending_index_;
    std::unique_ptr<packed_mesh::Index> index_;
    publication::detail::Handle mount_;
    fs::path payload_;
    std::string prefix_;

    const char* prepare(const fs::path& root) {
        if (mount_) return nullptr;
        using namespace publication::detail;
        const auto birth = process_birth(GetCurrentProcess());
        if (!birth) return "baseline_process_identity_unavailable";
        const auto generation = std::to_string(GetCurrentProcessId()) + "-" + std::to_string(birth);
        payload_ = root / L"reframework/data/WildsMakeoverProject/Baseline" / generation;
        payload_.make_preferred();
        if (!fs::create_directories(payload_)) return "baseline_payload_already_exists";
        const auto parent_path = root / L"natives/STM/GameDesign/NPC/Character/WMPBaseline";
        fs::create_directories(parent_path);
        const Handle parent(CreateFileW(parent_path.c_str(), read_directory,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS, nullptr));
        const auto call = opener();
        if (!parent || !call) return "baseline_parent_unavailable";
        NTSTATUS status{};
        auto lease = open(call, parent.value, fs::path(generation).native(), DELETE | GENERIC_READ | GENERIC_WRITE,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, create, directory | delete_on_close, status);
        if (!lease || !mount(lease.value, payload_.native())) return "baseline_mount_unavailable";
        mount_ = std::move(lease);
        prefix_ = "GameDesign/NPC/Character/WMPBaseline/" + generation + "/";
        return nullptr;
    }

public:
    ~Resources() {
        if (!mount_) return;
        mount_ = publication::detail::Handle{};
        entries_.clear();
        std::error_code ignored;
        fs::remove_all(payload_, ignored);
    }

    struct Reply {
        std::string path;
        const char* reason = nullptr;
    };

    std::optional<std::size_t> source_index(std::string_view asset) const {
        const auto key = publication::normalized_path(asset);
        for (const auto& [index, entry] : entries_) {
            if (key == "natives/stm/" + publication::normalized_path(entry.path) + ".3") return index;
        }
        return std::nullopt;
    }

    Reply get(const fs::path& root, std::size_t index, std::string_view source, const Digest& expected) {
        if (const auto found = entries_.find(index); found != entries_.end()) return {found->second.path};
        if (!index_) {
            if (!pending_index_.valid()) {
                pending_index_ = std::async(std::launch::async, [root] {
                    return std::make_unique<packed_mesh::Index>(root);
                });
                return {{}, "baseline_pending"};
            }
            if (pending_index_.wait_for(std::chrono::seconds(0)) != std::future_status::ready)
                return {{}, "baseline_pending"};
            index_ = pending_index_.get();
        }
        constexpr std::string_view natives = "natives/stm/";
        const auto normalized = publication::normalized_path(source);
        if (!normalized.starts_with(natives)) return {{}, "baseline_source_unavailable"};
        const auto raw = index_->read_user(std::string_view(normalized).substr(natives.size()));
        if (raw.bytes.empty() || sha256({reinterpret_cast<const uint8_t*>(raw.bytes.data()), raw.bytes.size()}) != expected)
            return {{}, "baseline_source_changed"};
        if (const auto* reason = prepare(root)) return {{}, reason};
        const auto name = "VisualSetting_" + std::to_string(index) + ".user.3";
        const auto disk = payload_ / name;
        {
            const publication::detail::Handle output(CreateFileW(disk.c_str(), GENERIC_WRITE, 0, nullptr,
                CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr));
            DWORD written{};
            if (!output || !WriteFile(output.value, raw.bytes.data(), static_cast<DWORD>(raw.bytes.size()), &written, nullptr)
                || written != raw.bytes.size()) return {{}, "baseline_write_failed"};
        }
        publication::detail::Handle pin(CreateFileW(disk.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
            OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr));
        if (!pin) return {{}, "baseline_pin_failed"};
        const auto path = prefix_ + name.substr(0, name.size() - 2);
        entries_.emplace(index, Entry{path, std::move(pin)});
        return {path};
    }
};
} // namespace wmp::static_npc::baseline

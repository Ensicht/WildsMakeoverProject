
#pragma once

#include "ProcessPakConflicts.hpp"
#include <zstd.h>

#include <chrono>
#include <condition_variable>
#include <deque>
#include <memory>
#include <mutex>
#include <optional>
#include <regex>
#include <thread>
#include <tuple>

namespace wmp::static_npc::packed_mesh {
namespace pak = publication::pak;
namespace fs = std::filesystem;
using Key = std::tuple<int, int, int>;

// 游戏根目录的补丁号、chunk 和子包决定叠放顺序。
// pak_mods 单独识别。若多份自定义包给同一路径提供不同记录，不猜其中的优先级。
inline std::optional<Key> root_order(const fs::path& path) {
    static const std::wregex name(LR"(re_chunk_([0-9]+)\.pak(?:\.sub_([0-9]+)\.pak)?(?:\.patch_([0-9]+)\.pak)?)",
                                  std::regex::icase);
    const auto filename = path.filename().wstring();
    std::wsmatch match;
    if (!std::regex_match(filename, match, name)) return {};
    const auto number = [&](unsigned i) {
        return match[i].matched ? std::stoi(match[i].str()) : -1;
    };
    return Key{number(3), number(1), number(2)};
}

inline bool mesh_path(std::string_view path) {
    constexpr std::string_view prefix = "art/model/character/";
    if (path.size() > 245 || !path.starts_with(prefix) || !path.ends_with(".mesh.241111606")) return false;
    const auto stem = path.substr(prefix.size());
    if (stem.size() < 6 || (stem[0] != 'c' && stem[0] != 'm') || stem.substr(1, 2) != "h0" ||
        (stem[3] != '2' && stem[3] != '3') || stem[4] != '/') return false;
    return path.find("..") == std::string_view::npos &&
        std::all_of(path.begin(), path.end(), [](char c) {
            return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
                c == '/' || c == '_' || c == '-' || c == '.';
        });
}

struct Result {
    std::string bytes;
    std::string provider;
};

class Index {
    using Slot = std::pair<std::uint64_t, pak::PackedEntry>;
    struct Archive {
        fs::path path;
        Key order;
        bool custom;
        std::vector<Slot> entries;
    };
    std::vector<Archive> archives;
    bool ready = false;

    static Result extract(const Archive& archive, const pak::PackedEntry& entry, std::string_view magic) {
        constexpr std::uint64_t max_mesh = 32 * 1024 * 1024;
        const auto codec = entry.flags & 15;
        if ((entry.flags & 0x1000000) || (entry.flags & 0x00ff0000) ||
            (codec != 0 && codec != 2) || entry.bytes == 0 || entry.bytes > max_mesh ||
            entry.expanded < (magic == "MESH" ? 160u : 48u) || entry.expanded > max_mesh ||
            (codec == 0 && entry.bytes != entry.expanded)) return {};
        std::ifstream file(archive.path, std::ios::binary | std::ios::ate);
        const auto length = file.tellg();
        if (length < 0 || entry.offset > static_cast<std::uint64_t>(length) ||
            entry.bytes > static_cast<std::uint64_t>(length) - entry.offset) return {};
        std::string stored(static_cast<std::size_t>(entry.bytes), '\0');
        file.seekg(static_cast<std::streamoff>(entry.offset));
        if (!file.read(stored.data(), static_cast<std::streamsize>(stored.size()))) return {};
        std::string bytes;
        if (!codec) {
            bytes = std::move(stored);
        } else {
            bytes.resize(static_cast<std::size_t>(entry.expanded));
            const auto written = ZSTD_decompress(bytes.data(),bytes.size(),stored.data(),stored.size());
            if (ZSTD_isError(written) || written != bytes.size()) return {};
        }
        if (!bytes.starts_with(magic)) return {};
        return {std::move(bytes), archive.path.filename().string()};
    }

public:
    explicit Index(const fs::path& root) {
        std::uint64_t budget = 2'000'000;
        const auto load = [&](const fs::path& path, Key order, bool custom) {
            pak::Entries table;
            std::unordered_set<std::uint64_t> unused;
            if (!pak::index(path, {}, unused, budget, &table)) return false;
            if (table.empty()) return true;
            Archive archive{path,order,custom,{}};
            archive.entries.reserve(table.size());
            for (const auto& [key,entry] : table) archive.entries.emplace_back(key,entry);
            std::sort(archive.entries.begin(),archive.entries.end(),
                      [](const Slot& a,const Slot& b) { return a.first < b.first; });
            archives.push_back(std::move(archive));
            return true;
        };
        for (const auto& entry : fs::directory_iterator(root)) {
            if (entry.is_regular_file()) {
                if (const auto order = root_order(entry.path()); order && !load(entry.path(),*order,false)) return;
            }
        }
        const auto mods = root / L"pak_mods";
        if (fs::is_directory(mods)) {
            for (const auto& entry : fs::recursive_directory_iterator(mods)) {
                if (entry.is_regular_file() && _wcsicmp(entry.path().extension().c_str(), L".pak") == 0 &&
                    !load(entry.path(),Key{},true)) return;
            }
        }
        std::sort(archives.begin(),archives.end(),[](const Archive& a,const Archive& b) {
            return std::tie(a.custom,a.order) > std::tie(b.custom,b.order);
        });
        ready = true;
    }

private:
    Result read_resource(std::string_view path, std::string_view magic) const {
        if (!ready) return {};
        const auto key = pak::key("natives/STM/" + std::string(path));
        const auto same_entry = [](const pak::PackedEntry& a,const pak::PackedEntry& b) {
            return a.offset == b.offset && a.bytes == b.bytes && a.flags == b.flags && a.expanded == b.expanded;
        };
        const Archive* found = nullptr;
        const pak::PackedEntry* selected = nullptr;
        for (const auto& archive : archives) {
            if (found && (!found->custom || !archive.custom)) break;
            const auto lower = std::lower_bound(archive.entries.begin(),archive.entries.end(),key,
                [](const Slot& candidate,std::uint64_t hash) { return candidate.first < hash; });
            if (lower == archive.entries.end() || lower->first != key) continue;
            if (found) return {};
            for (auto other = std::next(lower);other != archive.entries.end() && other->first == key;++other) {
                if (!same_entry(lower->second,other->second)) return {};
            }
            found = &archive;
            selected = &lower->second;
        }
        return found ? extract(*found,*selected,magic) : Result{};
    }

public:
    Result read(std::string_view path) const {
        return mesh_path(path) ? read_resource(path, "MESH") : Result{};
    }

    Result read_user(std::string_view path) const {
        return path.ends_with(".user.3") ? read_resource(path, {"USR\0", 4}) : Result{};
    }
};

struct Reply {
    Result result;
    bool pending = true;
};

struct Requests {
    std::mutex mutex;
    std::condition_variable available;
    std::deque<std::string> queue;
    std::unordered_map<std::string, Reply> replies;
    std::optional<Index> index;
    bool running = false;
    bool tried_index = false;
};

inline void worker(std::shared_ptr<Requests> state, const fs::path& root) {
    if (!state->tried_index) {
        state->tried_index = true;
        try { state->index.emplace(root); } catch (...) {}
    }
    while (true) {
        std::string path;
        {
            std::unique_lock lock(state->mutex);
            if (!state->available.wait_for(lock,std::chrono::seconds(3),[&]{return !state->queue.empty();})) {
                state->running = false;
                return;
            }
            path = std::move(state->queue.front());
            state->queue.pop_front();
        }
        Result result;
        try { if (state->index) result = state->index->read(path); } catch (...) {}
        std::lock_guard lock(state->mutex);
        state->replies.find(path)->second = {std::move(result),false};
    }
}

inline Reply poll(const fs::path& root, std::string path) {
    if (!mesh_path(path)) return {{},false};
    static auto requests = std::make_shared<Requests>();
    std::lock_guard lock(requests->mutex);
    if (auto active = requests->replies.find(path); active != requests->replies.end()) {
        if (active->second.pending) return {};
        auto reply = std::move(active->second);
        requests->replies.erase(active);
        return reply;
    }
    if (!requests->running) {
        // REF 可能重载 Lua。工作线程只读文件，持有自己的队列，不保存 Lua 或游戏对象。
        HMODULE module{};
        if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                reinterpret_cast<LPCWSTR>(&worker), &module)) return {{},false};
        try {
            std::thread(worker,requests,root).detach();
            requests->running = true;
        } catch (...) {
            return {{},false};
        }
    }
    requests->replies.try_emplace(path);
    requests->queue.push_back(std::move(path));
    requests->available.notify_one();
    return {};
}

} // namespace wmp::static_npc::packed_mesh

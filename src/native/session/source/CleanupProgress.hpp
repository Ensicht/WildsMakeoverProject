#pragma once
#include <windows.h>
#include <cstdint>

// 游戏只通过继承的匿名句柄通知配套清理器。不传文件名、目录或任意删除清单。
// 普通退出与明确卸载是两个分开的动作。等待阶段不需要 Lua 回调或轮询。
namespace wmp::static_npc::uninstall {
enum Phase : LONG { idle, cleaning, done, failed };
struct Progress {
    volatile LONG phase, percent, files, folders, failures, prune, notice;
};
inline LONG read_count(volatile LONG& value) noexcept {
    return InterlockedCompareExchange(&value, 0, 0);
}
struct ProgressView {
    Progress* data{};
    ProgressView() = default;
    ProgressView(const ProgressView&) = delete;
    ProgressView& operator=(const ProgressView&) = delete;
    ~ProgressView() { reset(); }
    void reset() noexcept {
        if (data) UnmapViewOfFile(data);
        data = nullptr;
    }
    bool attach(HANDLE mapping) noexcept {
        reset();
        data = static_cast<Progress*>(MapViewOfFile(mapping, FILE_MAP_WRITE, 0, 0, sizeof(Progress)));
        return data != nullptr;
    }
};
} // namespace wmp::static_npc::uninstall

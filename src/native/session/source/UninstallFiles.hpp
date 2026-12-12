#pragma once
#include "ProcessResourcePublisher.hpp"
#include "UninstallArtifacts.hpp"
#include <nlohmann/json.hpp>

// 仅供明确确认后的退出清理使用。配置路径来自此处的固定范围，不读取设置内的路径。
// 所有子级均相对于已打开的普通目录句柄，禁止跨越联接，按句柄只移除已核对的条目。
namespace wmp::static_npc::uninstall {
using namespace publication::detail;
namespace rec = publication::recovery;
namespace fs = std::filesystem;
struct CleanupStats {
    std::size_t files{}, folders{}, mounts{}, retained{}, failed{};
};
inline bool decimal(std::string_view v) {
    return !v.empty() && v.find_first_not_of("0123456789") == v.npos;
}
inline bool data_file(std::string_view name) {
    for (auto key : {"settings.json", "settings.json.schema1.bak", "settings.json.schema2.bak"}) {
        if (name == key) return true;
        if (name.starts_with(key)) {
            auto tail = name.substr(std::strlen(key));
            if (tail.starts_with(".wmp-early-") && tail.ends_with(".tmp") &&
                tail.size() > 15 && decimal(tail.substr(11,tail.size()-15))) return true;
        }
    }
    for (auto key : {"savedoutfits.json","personalfacecache.json","personalfacecache.json.tmp",
             "startup.json","earlystartup.json","stockrefearlystartup.json","report.json","huntersreport.json",
             "settlementdiagnostic.json","settlementdiagsession.json","settlementdiagbones.json"})
        if (name == key) return true;
    return false;
}
inline bool payload_file(std::string_view name) {
    if (rec::private_member(name)) return true;
    if (name.starts_with("acc000_05") && name.size()==17 && name[9]>='0' && name[9]<='3' &&
        name.ends_with(".pfb.18")) return true;
    if (!name.ends_with(".user.3")) return false;
    if (name.starts_with("npccustomvarilist_")) return true;
    if (name.size()<=13 || !rec::npc(name.substr(0,13))) return false;
    return name.substr(13)=="_partnerequipparam.user.3" || name.find("_visualsetting")!=name.npos ||
        name.ends_with("_visualselector.user.3") || name.ends_with("_resident.user.3");
}
inline bool baseline_file(std::string_view name) {
    return name.starts_with("visualsetting_") && name.ends_with(".user.3") &&
           name.size()>21 && decimal(name.substr(14,name.size()-21));
}

struct Cleanup {
    Open call = opener();
    CleanupStats stats{};
    Bytes reference;
    bool resources_safe = false;
    static constexpr ULONG sharing = FILE_SHARE_READ | FILE_SHARE_WRITE;

    Handle child(HANDLE base, const std::wstring& name, bool folder, bool writable) {
        NTSTATUS status{};
        const ACCESS_MASK access=(folder ? rec::list : FILE_READ_ATTRIBUTES | FILE_READ_DATA) | (writable ? DELETE : 0);
        Handle item = open(call, base, name, access, sharing, open_existing, folder ? directory : non_directory, status);
        if (!item) {
            if (!missing(status)) ++stats.failed;
            return Handle{};
        }
        FILE_ATTRIBUTE_TAG_INFO tag{};
        if (!GetFileInformationByHandleEx(item.value,FileAttributeTagInfo,&tag,sizeof(tag)) ||
            (tag.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) ||
            !!(tag.FileAttributes & FILE_ATTRIBUTE_DIRECTORY) != folder) {
            ++stats.retained;
            return Handle{};
        }
        return item;
    }
    void remove_handle(HANDLE h, bool folder) {
        if (rec::discard(h)) { if (folder) ++stats.folders; else ++stats.files; }
        else if (!(folder && GetLastError()==ERROR_DIR_NOT_EMPTY)) ++stats.failed;
    }
    static Bytes contents(HANDLE h) {
        LARGE_INTEGER n{};
        if (!GetFileSizeEx(h, &n) || n.QuadPart<=0 || n.QuadPart>64*1024*1024) return {};
        Bytes bytes(static_cast<std::size_t>(n.QuadPart));
        DWORD count{};
        if (!ReadFile(h,bytes.data(),static_cast<DWORD>(bytes.size()),&count,nullptr) || count!=bytes.size()) return {};
        return bytes;
    }
    static bool index_owned(std::string_view name,const Bytes& bytes) {
        const auto doc=nlohmann::json::parse(bytes.begin(),bytes.end(),nullptr,false);
        if (!doc.is_object() || !doc.contains("source") || !doc.contains("version") || doc["version"]!=1) return false;
        return doc["source"]==(name=="bonesystemindex.json" ?
                 "generated_from_live_bone_system_scan":"generated_from_live_target_scan");
    }
    enum class Scope { empty, data, skeleton, compatibility, store, payload, group, baselines, baseline, derived, geometry };
    void walk(HANDLE parent, Scope zone, unsigned depth=0) {
        if (depth>13) {++stats.retained; return;}
        for (const auto& e:rec::children(parent)) {
            const auto key=rec::lower_name(e.name);
            if (key.empty() || e.link()) {++stats.retained;continue;}
            if (e.dir()) {
                Scope next{};
                if (zone==Scope::data && key=="skeleton") next=Scope::skeleton;
                else if (zone==Scope::data && key=="compatibility") next=Scope::compatibility;
                else if (resources_safe && zone==Scope::data && key=="baseline") next=Scope::baselines;
                else if (resources_safe && (zone==Scope::store || zone==Scope::data) &&
                         retired_generation(e.name)) next=Scope::payload;
                else if (zone==Scope::baselines && retired_generation(std::wstring(payload_prefix)+e.name))
                    next=Scope::baseline;
                else if (zone==Scope::payload && rec::group_name(e.name)) next=Scope::group;
                else if (zone==Scope::group && (rec::npc(key) || rec::category(key) || key=="data" ||
                         key=="package" || key=="character" || key=="player" || key=="_prefab" ||
                         key=="private" || key=="wmpstatic" || key=="first" ||
                         (key.size()==5 && key[2]=='_' && decimal(key.substr(0,2)) && decimal(key.substr(3))))) next=Scope::group;
                else {++stats.retained;continue;}
                Handle sub=child(parent,e.name,true,true);
                if (!sub) continue;
                walk(sub.value,next,depth+1);
                remove_handle(sub.value,true);
                continue;
            }
            const bool index=zone==Scope::skeleton && (key=="bonesystemindex.json" || key=="targetindex.json");
            const bool expected=index || (zone==Scope::data && data_file(key)) ||
                (zone==Scope::skeleton && (key=="command.json" || key=="response.json" || key=="stockbridgereport.json" ||
                                            key=="fornpc_report.json")) ||
                (zone==Scope::compatibility && (key=="lifetimeguard.request" || key=="lifetimeguard.response.json")) ||
                (zone==Scope::group && payload_file(key)) || (zone==Scope::baseline && baseline_file(key)) ||
                (zone==Scope::derived && skeleton_name(key)) || (zone==Scope::geometry && geometry_name(key));
            if (!expected) {++stats.retained;continue;}
            Handle file=child(parent,e.name,false,true);
            if (!file) continue;
            BY_HANDLE_FILE_INFORMATION info{};
            if (!GetFileInformationByHandle(file.value,&info) || (info.nNumberOfLinks!=1 && zone!=Scope::group)) {
                ++stats.retained;continue;
            }
            if ((index && !index_owned(key,contents(file.value))) ||
                (zone==Scope::derived && !skeleton_owned(key,contents(file.value))) ||
                (zone==Scope::geometry && !geometry_owned(key,contents(file.value),reference))) {
                ++stats.retained;continue;
            }
            // 硬链接只移除归属已核对的组内名称，绝不覆写文件数据或其它链接。
            remove_handle(file.value,false);
        }
    }
    void visit(HANDLE base, std::initializer_list<const wchar_t*> path, Scope zone, bool own) {
        std::vector<Handle> handles;
        for (const auto component:path) {
            Handle next=child(base,component,true,own && handles.size()+1==path.size());
            if (!next) return;
            base=next.value; handles.emplace_back(std::move(next));
        }
        if (zone==Scope::geometry) {
            auto ref=child(base,L"WMPAdultSupportPlace48.jcns.102",false,false);
            if (!ref) return;
            reference=contents(ref.value);
        }
        if (zone!=Scope::empty) walk(base,zone);
        if (own) remove_handle(base,true);
    }
    CleanupStats run(const fs::path& root) {
        Handle base(CreateFileW(root.c_str(),read_directory,sharing,nullptr,OPEN_EXISTING,
                               FILE_FLAG_BACKUP_SEMANTICS|FILE_FLAG_OPEN_REPARSE_POINT,nullptr));
        if (!call || !base || !ordinary(base.value)) { ++stats.failed; return stats; }
        const auto cleanup = publication::recover_retired_resources(root);
        stats.mounts=cleanup.junctions;stats.files=cleanup.files;stats.folders=cleanup.directories;
        resources_safe=cleanup.blocked==0;
        stats.failed+=cleanup.blocked;
        if (resources_safe) {
            visit(base.value,{L"reframework",L"WMPStaticPayloads"},Scope::store,true);
            // 杀毒软件等在子项上短暂持有句柄时，父级可能到下一轮才能按空目录移除。
            // 只在退出清理期间核对。保留其他程序的文件和目录。
            Sleep(180);
            visit(base.value,{L"reframework",L"WMPStaticPayloads"},Scope::store,true);
            visit(base.value,{L"natives",L"STM",L"GameDesign",L"NPC",L"Character",L"WMPBaseline"},Scope::empty,true);
        }
        visit(base.value,{L"reframework",L"data",L"WildsMakeoverProject"},Scope::data,true);
        visit(base.value,{L"natives",L"STM",L"WMPSkeleton"},Scope::derived,false);
        // 早期版本将同一种带内容签名的派生骨架留在共享目录。保留原始作者骨架。
        visit(base.value,{L"natives",L"STM",L"BoneSystem"},Scope::derived,false);
        visit(base.value,{L"natives",L"STM",L"BoneSystemForNPC",L"Constraints"},Scope::geometry,false);
        return stats;
    }
};
} // namespace wmp::static_npc::uninstall

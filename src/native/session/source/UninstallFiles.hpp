#pragma once
#include "ProcessResourcePublisher.hpp"
#include "UninstallArtifacts.hpp"
#include "CleanupProgress.hpp"
#include <nlohmann/json.hpp>

// 会话回收只访问已确认的装配目录。仅用户二次确认后才允许清理配置。配置路径来自此处的固定范围，不读取设置内的路径。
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
    name.remove_suffix(7);
    constexpr std::string_view catalog="npccustomvarilist_u";
    if (name.starts_with(catalog)) {
        name.remove_prefix(catalog.size());
        if (name.size()<8 || name[5]!='_' || !decimal(name.substr(0,5))) return false;
        name.remove_prefix(6);
        return name=="first" || (name.size()==2 && decimal(name)) ||
               (name.size()==5 && name[2]=='_' && decimal(name.substr(0,2)) && decimal(name.substr(3)));
    }
    if (name.size()<=13 || !rec::npc(name.substr(0,13))) return false;
    name.remove_prefix(13);
    constexpr std::string_view visual="_visualsetting";
    if (name==visual || name=="_partnerequipparam" || name=="_visualselector" || name=="_resident") return true;
    if (name.size()!=visual.size()+3 || name.front()!='_') return false;
    return (name.ends_with(visual) && decimal(name.substr(1,2))) ||
           (name.starts_with("_visualsetting_") && decimal(name.substr(visual.size()+1)));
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
    enum class Mode { uninstall, stale, exit };
    Mode mode = Mode::uninstall;
    std::wstring owner;
    Progress* progress{};
    HANDLE stop{}, game{};
    bool interrupted{}, pending_folder{};
    std::string notes;
    void issue(std::string_view why, std::string_view path, unsigned long code=0) {
        ++stats.failed;
        if (!progress) return;
        notes += "[";
        notes += why;
        if (code) notes += " " + std::to_string(code);
        notes += "] ";
        notes += path;
        notes += "\r\n";
    }
    bool cancelled() {
        if (mode!=Mode::stale || interrupted) return interrupted;
        // 工作信号是手动复位事件。收到卸载请求或本进程退出时，优先处理它。
        interrupted = (stop && WaitForSingleObject(stop,0)==WAIT_OBJECT_0)
                   || (game && WaitForSingleObject(game,0)==WAIT_OBJECT_0);
        return interrupted;
    }
    bool eligible(std::wstring_view name) const {
        if (!owner.empty() && owner==name) return mode!=Mode::stale;
        return mode!=Mode::exit && retired_generation(name);
    }
    void report(LONG percent) const {
        if (!progress) return;
        InterlockedExchange(&progress->files, static_cast<LONG>(stats.files));
        InterlockedExchange(&progress->folders, static_cast<LONG>(stats.folders));
        if (percent>read_count(progress->percent)) InterlockedExchange(&progress->percent,percent);
    }
    static constexpr ULONG sharing = FILE_SHARE_READ | FILE_SHARE_WRITE;

    Handle child(HANDLE base, const std::wstring& name, bool folder, bool writable, const std::string& path) {
        NTSTATUS status{};
        const ACCESS_MASK access=(folder ? rec::list : FILE_READ_ATTRIBUTES | FILE_READ_DATA) | (writable ? DELETE : 0);
        Handle item = open(call, base, name, access, sharing, open_existing, folder ? directory : non_directory, status);
        if (!item) {
            if (!missing(status))
                issue("无法打开，检查占用和权限 / open NTSTATUS",path,static_cast<unsigned long>(status));
            return Handle{};
        }
        FILE_ATTRIBUTE_TAG_INFO tag{};
        if (!GetFileInformationByHandleEx(item.value,FileAttributeTagInfo,&tag,sizeof(tag))) {
            issue("无法核对属性 / attributes",path,GetLastError());
            return Handle{};
        }
        if ((tag.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) ||
            !!(tag.FileAttributes & FILE_ATTRIBUTE_DIRECTORY) != folder) {
            ++stats.retained;
            return Handle{};
        }
        return item;
    }
    void remove_handle(HANDLE h, bool folder, const std::string& path) {
        if (rec::discard(h)) { if (folder) ++stats.folders; else ++stats.files; return; }
        const auto code=GetLastError();
        if (folder && code==ERROR_DIR_NOT_EMPTY) { pending_folder=true; return; }
        issue("移除失败 / remove",path,code);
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
    enum class Scope { empty, data, skeleton, compatibility, store, payload, group, baselines, baseline, derived, support_template, geometry };
    void walk(HANDLE parent, Scope zone, const std::string& prefix, unsigned depth=0) {
        if (depth>13) {++stats.retained; return;}
        if (cancelled()) return;
        const auto items=rec::children(parent);
        std::size_t ordinal=0;
        for (const auto& e:items) {
            if ((ordinal % 32)==0 && cancelled()) return;
            if (progress && depth==0 && zone==Scope::store)
                report(3+static_cast<LONG>((ordinal*67)/items.size()));
            ++ordinal;
            const auto key=rec::lower_name(e.name);
            if (key.empty() || e.link()) {++stats.retained;continue;}
            if (e.dir()) {
                Scope next{};
                if (mode==Mode::uninstall && zone==Scope::data && key=="skeleton") next=Scope::skeleton;
                else if (mode==Mode::uninstall && zone==Scope::data && key=="compatibility") next=Scope::compatibility;
                else if (resources_safe && zone==Scope::data && key=="baseline") next=Scope::baselines;
                else if (resources_safe && (zone==Scope::store || zone==Scope::data) &&
                         eligible(e.name)) next=Scope::payload;
                else if (zone==Scope::baselines && eligible(std::wstring(payload_prefix)+e.name))
                    next=Scope::baseline;
                else if (zone==Scope::payload && rec::group_name(e.name)) next=Scope::group;
                else if (zone==Scope::group && (rec::npc(key) || rec::category(key) || key=="data" ||
                         key=="package" || key=="character" || key=="player" || key=="_prefab" ||
                         key=="private" || key=="wmpstatic" || key=="first" ||
                         (key.size()==5 && key[2]=='_' && decimal(key.substr(0,2)) && decimal(key.substr(3))))) next=Scope::group;
                else {++stats.retained;continue;}
                const auto path=progress ? prefix+"/"+key : std::string{};
                Handle sub=child(parent,e.name,true,mode==Mode::uninstall || next!=Scope::baselines,path);
                if (!sub) continue;
                const auto kept=stats.retained;
                walk(sub.value,next,path,depth+1);
                if (interrupted) return;
                // 遇到用户文件时保留其父目录，不把预期非空误认为清理延迟。
                if (kept!=stats.retained) continue;
                if (mode==Mode::uninstall || next!=Scope::baselines) remove_handle(sub.value,true,path);
                continue;
            }
            if (mode!=Mode::uninstall && zone!=Scope::group && zone!=Scope::baseline && zone!=Scope::geometry)
                continue;
            const bool index=zone==Scope::skeleton && (key=="bonesystemindex.json" || key=="targetindex.json");
            const bool expected=index || (zone==Scope::data && data_file(key)) ||
                (zone==Scope::skeleton && (key=="command.json" || key=="response.json" || key=="stockbridgereport.json" ||
                                            key=="fornpc_report.json")) ||
                (zone==Scope::compatibility && (key=="lifetimeguard.request" || key=="lifetimeguard.response.json")) ||
                (zone==Scope::group && payload_file(key)) || (zone==Scope::baseline && baseline_file(key)) ||
                (zone==Scope::derived && skeleton_name(key)) || (zone==Scope::geometry && geometry_name(key));
            if (!expected) {++stats.retained;continue;}
            const auto path=progress ? prefix+"/"+key : std::string{};
            if (zone==Scope::geometry && reference.empty()) {
                issue("接地模板缺失或已更改，保留候选文件 / invalid support template",path);
                continue;
            }
            Handle file=child(parent,e.name,false,true,path);
            if (!file) continue;
            BY_HANDLE_FILE_INFORMATION info{};
            if (!GetFileInformationByHandle(file.value,&info)) {
                issue("无法确认文件身份 / file identity",path,GetLastError());continue;
            }
            // 仅对两个固定索引名接受实际长度为零的中断写入。读失败不等同于空文件。
            const bool empty_index = index && info.nFileSizeHigh == 0 && info.nFileSizeLow == 0;
            if ((index && !empty_index && !index_owned(key,contents(file.value))) ||
                (zone==Scope::derived && !skeleton_owned(key,contents(file.value))) ||
                (zone==Scope::geometry && !geometry_owned(key,contents(file.value),reference))) {
                ++stats.retained;continue;
            }
            if (info.nNumberOfLinks!=1 && zone!=Scope::group) {
                // 对非组内共享文件不擅自解除链接，也不能报告已清理。
                issue("保留，存在额外硬链接 / shared file",path);continue;
            }
            // 硬链接只移除归属已核对的组内名称，绝不覆写文件数据或其它链接。
            remove_handle(file.value,false,path);
        }
    }
    void visit(HANDLE base, std::initializer_list<const wchar_t*> path, Scope zone, bool own) {
        std::vector<Handle> handles;
        std::string label;
        for (const auto component:path) {
            if (progress) {
                if (!label.empty()) label+="/";
                label+=rec::lower_name(component);
            }
            Handle next=child(base,component,true,own && handles.size()+1==path.size(),label);
            if (!next) return;
            base=next.value; handles.emplace_back(std::move(next));
        }
        const auto kept=stats.retained;
        // 两处临时曲线统一以本次安装的模板为准，升级后旧目录可能只有生成文件。
        if (zone==Scope::support_template) {
            auto ref=child(base,L"WMPAdultSupportPlace48.jcns.102",false,false,label+"/WMPAdultSupportPlace48.jcns.102");
            reference.clear();
            if (ref) {
                auto data=contents(ref.value);
                if (data.size()==816 && artifacts::key(data)==0xcd99e1bbc4f8bc6eULL)
                    reference=std::move(data);
            }
        } else if (zone!=Scope::empty) walk(base,zone,label);
        if (own && !interrupted && kept==stats.retained) remove_handle(base,true,label);
    }
    CleanupStats run(const fs::path& root) {
        Handle base(CreateFileW(root.c_str(),read_directory,sharing,nullptr,OPEN_EXISTING,
                               FILE_FLAG_BACKUP_SEMANTICS|FILE_FLAG_OPEN_REPARSE_POINT,nullptr));
        if (!call || !base || !ordinary(base.value)) {
            issue("无法验证游戏目录 / game root unavailable","."); return stats;
        }
        const bool full=mode==Mode::uninstall;
        report(1);
        // 启动时主进程已经先恢复旧入口。后台只收已退出的代次，绝不碰现役链接。
        if (mode==Mode::stale) resources_safe=true;
        else {
            const auto r=publication::recover_retired_resources(root,full ? std::wstring_view(owner) : std::wstring_view{},
                progress ? &notes : nullptr);
            stats.mounts=r.junctions;stats.files=r.files;stats.folders=r.directories;
            stats.failed+=r.blocked;
            resources_safe=r.blocked==0;
        }
        if (!resources_safe) {
            if (progress) notes += "[保护中 / retained] natives/STM/GameDesign, reframework/WMPStaticPayloads, "
                                   "reframework/data/WildsMakeoverProject/Baseline\r\n";
            if (!full) return stats;
        }
        // Windows 的目录项有时晚于文件句柄释放。仅重新访问刚才未清空的范围。
        const auto sweep=[&](std::initializer_list<const wchar_t*> path, Scope scope, bool own) {
            const auto previous=stats.failed, length=notes.size();
            for (unsigned pass=0;pass<3;++pass) {
                if (pass) {
                    Sleep(pass==1 ? 180 : 400);
                    if (cancelled()) break;
                    stats.failed=previous;
                    notes.resize(length);
                }
                pending_folder=false;
                visit(base.value,path,scope,own);
                if (interrupted || (!pending_folder && stats.failed==previous)) break;
            }
        };
        if (resources_safe) sweep({L"reframework",L"WMPStaticPayloads"},Scope::store,full);
        if (cancelled()) return stats;
        report(71);
        if (mode!=Mode::stale && resources_safe)
            visit(base.value,{L"natives",L"STM",L"GameDesign",L"NPC",L"Character",L"WMPBaseline"},Scope::empty,true);
        sweep({L"reframework",L"data",L"WildsMakeoverProject"},Scope::data,full);
        if (mode==Mode::stale) return stats;
        report(80);
        // 只回收 WMP 生成的骨架。两份固定人类骨架由管理器卸载。
        if (full) visit(base.value,{L"natives",L"STM",L"WMPSkeleton"},Scope::derived,false);
        report(88);
        // 先回收本版接地曲线。旧路径仅收同一格式的遗留曲线和已经清空的目录。
        visit(base.value,{L"natives",L"STM",L"WildsMakeoverProject",L"Constraints"},Scope::support_template,false);
        sweep({L"natives",L"STM",L"WMPSkeleton",L"Constraints"},Scope::geometry,true);
        report(94);
        sweep({L"natives",L"STM",L"BoneSystemForNPC",L"Constraints"},Scope::geometry,true);
        visit(base.value,{L"natives",L"STM",L"BoneSystemForNPC"},Scope::empty,true);
        report(99);
        return stats;
    }
};
} // namespace wmp::static_npc::uninstall

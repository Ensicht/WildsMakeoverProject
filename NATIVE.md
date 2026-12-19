# 原生模块构建

WMP 的原生模块来自 src/native。Windows SDK、MSVC 和 LLVM-MinGW 由开发者安装。本仓库提供固定的外部库编译输入和许可证。 [完整构建入口](REBUILD.md)

只编译原生模块时，可用 tools/rebuild_native.py 的 --target 参数。MSVC 关闭增量链接，LLVM-MinGW 使用固定时间戳。历史骨架面部桥的两个编译对象在链接前复用冻结版的匿名命名空间标识，源码迁移到其他目录仍可生成同一 DLL。

静态装配模块固定 nlohmann JSON 头文件的断言路径，使重新编译时的诊断信息与本机源码位置无关。

WMPStaticSession 的 `with_global_frame(callback)` 为同步 NPC 重建提供原生 GlobalFrame 作用域，保护原生 setup 交接期间的零引用 Prefab 临时副本。入口按游戏代码特征和展开信息解析；回调正常返回或报错均配对退出，不保存线程上下文。DLL 与调用脚本须使用同一发行包。原始 USER 的进程资源表同时保留已发布私有路径与原始模板的对应关系，取消接管后再次指定或主 Lua 重载后可继续复用原装副本。

### Lua 接口的注册与重载

REF 加载插件后，WMPStaticSession 在主 Lua 状态创建回调中注册 WMPStaticSession.bindings。这里仅解析同目录已加载模块中的固定接口，实际调用继续沿用各模块的能力检查。主状态重载时重建函数表。独立的早期装配状态只使用装配 API。

BoneSystem 的私有脚本状态由原桥接在宿主锁内核验并按需初始化，只获得骨架、表情及卸载所需接口。UBS 沿用主状态。两个脚本状态不互传 Lua 表，也不持有对方的状态指针。安装或更新时一并更换 WMPStaticSession.dll、WMPBoneSystemBridge.dll 和脚本。随附的查表补丁复用原始 DLL 和私有脚本，由 WMP 的统一入口调用。

复编涉及的两个模块时，在 [构建命令](REBUILD.md) 中使用 `--target session --target stock-bridge`，并传入正确的 MSVC、Windows SDK 及 LLVM-MinGW 路径。

### 骨架命令与启动诊断

构建 WMPBoneSystemBridge 时会将 `src/bootstrap/WMPBoneSystemBridge.lua` 的字节嵌入插件。修改入口脚本后要重编桥接插件。已经存在的旧版散装入口不参与新桥接。

主状态在 `wmp_bonesystem_exchange` 可用时同步发送本次请求，私有状态用原有的序列化格式应答。主端校验回执编号、执行结果和原因。失败时不会重放命令，也不会退回旧回执。只有旧接口仍使用 `Command.json` 和 `Response.json`。卸载通知走原有的独立入口。

只有会话接口未注册时，WMP 才会向已经加载的可视性插件查询同目录下 `WMPStaticSession.dll` 的状态。`Startup.json` 中的 `skeleton.backend.native_status` 和 `win32` 可辅助判断文件缺失、占用、访问被拒、未加载或未注册。具体加载失败原因还要结合当次 REF 日志。工具不主动加载被系统拒绝的插件。

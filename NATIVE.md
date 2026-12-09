# 原生模块构建

WMP 的原生模块来自 src/native。Windows SDK、MSVC 和 LLVM-MinGW 由开发者安装。本仓库提供固定的外部库编译输入和许可证。 [完整构建入口](REBUILD.md)

只编译原生模块时，可用 tools/rebuild_native.py 的 --target 参数。MSVC 关闭增量链接，LLVM-MinGW 使用固定时间戳。历史骨架面部桥的两个编译对象在链接前复用冻结版的匿名命名空间标识，源码迁移到其他目录仍可生成同一 DLL。

静态装配模块固定 nlohmann JSON 头文件的断言路径，使重新编译时的诊断信息与本机源码位置无关。

WMPStaticSession 的 `with_global_frame(callback)` 为同步 NPC 重建提供原生 GlobalFrame 作用域，保护原生 setup 交接期间的零引用 Prefab 临时副本。入口按游戏代码特征和展开信息解析；回调正常返回或报错均配对退出，不保存线程上下文。DLL 与调用脚本须使用同一发行包。原始 USER 的进程资源表同时保留已发布私有路径与原始模板的对应关系，取消接管后再次指定或主 Lua 重载后可继续复用原装副本。

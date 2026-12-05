# 原生模块构建

WMP 的原生模块来自 src/native。Windows SDK、MSVC 和 LLVM-MinGW 由开发者安装。本仓库提供固定的外部库编译输入和许可证。 [完整构建入口](REBUILD.md)

只编译原生模块时，可用 tools/rebuild_native.py 的 --target 参数。MSVC 关闭增量链接，LLVM-MinGW 使用固定时间戳。历史骨架面部桥的两个编译对象在链接前复用冻结版的匿名命名空间标识，源码迁移到其他目录仍可生成同一 DLL。

静态装配模块固定 nlohmann JSON 头文件的断言路径，使重新编译时的诊断信息与本机源码位置无关。

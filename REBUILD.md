# 从源码重建

本次发行构建 BoneSystem 和 UBS 两版。两个安装 ZIP 与项目 LICENSE、licenses/ 共用一个 `WildsMakeoverProject_v1.2.2` 文件夹。安装包从源码读取 `README.md` 与 `README_ADVANCED.md`。改好说明后直接重建即可同步到安装 ZIP。

在此源码目录运行。默认构建中文包，生成后可按字节核对整个交付目录。

~~~powershell
python -B tools/build_release.py --out dist
python -B tools/build_release.py --out dist --check
~~~

源码可以独立成包。`source_manifest.json` 和 `variants/UBS/manifest.json` 固定运行文件和所需资源。共用组件从 `src/runtime` 构建，UBS 专属实现由 `variants/UBS` 提供。需要重编原生模块时用 [原生模块编译](NATIVE.md) 的入口。

## 便携源码复建

1.2.2 源码 ZIP 包含重编全部 10 个 WMP 原生模块所需的固定输入。安装 [原生编译](NATIVE.md) 列出的工具链后，用下面的命令生成 BoneSystem 和 UBS 两个安装 ZIP。

~~~powershell
python -B tools/build.py --mingw "C:/tools/llvm-mingw/bin" --msvc-root "C:/tools/MSVC/14.44.35207" --sdk-root "C:/Program Files (x86)/Windows Kits/10"
~~~

发行构建使用 Python 3.14.6 和 zlib 1.3.1.zlib-ng。同一次重建可沿用封存的独立兼容补丁。加上 --check 可重编并核对交付物。

## 首次菜单语言

本地交付使用中文默认值。后续需要英文默认包时，用 `--default-language en` 和单独的输出目录。游戏设置中保存的语言优先，菜单中可随时修改。

## 随包兼容补丁与 build 交付

`compatibility/manifest.json` 记录随包补丁的独立 ZIP 摘要、运行路径和适用版本。构建器从同一份独立包提取运行文件及许可证。两版均内带 LifetimeGuard 1.0.0 和 SKS 兼容补丁 1.1.0。BoneSystem 版还内带 BoneSystem 查表补丁 1.0.0。所需的骨骼前置本体由其作者提供。

随源码封存的独立 ZIP 与单独交付文件相同。重编补丁后，把各兼容补丁的重建 ZIP 放入同一目录，用 `--compatibility` 指向它。LifetimeGuard 的源码在工作区 `projects/LifetimeGuard/update-20261203/source`，BoneSystem 查表的源码在 `projects/BoneSystem/lookup_fix_20261026/release/1.0.0/source`，SKS 的构建入口在 `projects/WMPDependencyCompatibility/artifacts/sks-1.24-upstream/AdaptSKS124.py`。在该脚本目录运行 `python -B AdaptSKS124.py --version 1.1.0 --readme release/1.1.0/README.md --out release/1.1.0/dist` 可独立重建。沿用 [原生模块编译](NATIVE.md) 的工具链和各组件的复建说明。

```powershell
python -B tools/build_release.py --out dist --native native-build --compatibility rebuilt-patches
python -B tools/build_release.py --out dist --check
```

WMP 的合并交付目录和独立兼容补丁集中在 `NPCStaticReplacement_Work/build`。同目录的 AVM test23 用于合并参考。

后续版本在独立源码目录更新 source_manifest.json 中的版本及 Main.lua 中的显示版本，刷新被改文件的 SHA-256。构建会校对两处版本，原版安装包可继续按相应源码重建。

## 静态入口延迟发布回归

在项目根目录用 Lua 5.4 运行 `lua54 tests/static_compensation.lua`。测试使用真实装配代码，覆盖原始 USER 先于发布被持有、共享 Catalog 被阻断、无访问日志时旧引用仍被使用、静态成功、动态模式、拒绝回滚及场景退役。使用 Python 与 `lupa.lua54` 可运行 `python -B tests/frozen_faces.py`，核对冻结脸源及随源码提供的真实脸部图谱合成。两项均为离线验证；游戏验收需另行核对 NPC 实例的实际装配。

`lua54 tests/private_skeleton_startup.lua` 在没有 autorun 模块搜索路径的隔离环境中执行完整骨骼入口，核对 BoneSystem 独立 VM 的依赖加载。游戏 SDK 和回调注册由测试替身提供，不代表真实游戏中的骨骼验收。

`lua54 tests/avm_catalog.lua` 核对 AVM 原版材质名不改变同套五部件编号，覆盖早期静态 Catalog、运行时 Catalog、冻结计划，以及已保存搭配的明确混搭。

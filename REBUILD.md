# 从源码重建 WMP 1.1.0

## 构建工具

- Windows x64，Python 3.14.6。本次发行使用 zlib 1.3.1.zlib-ng。
- Microsoft C++ x64 14.44.35207 和 Windows SDK 10.0.26100.0。
- LLVM-MinGW 20260616-ucrt-x86_64，Clang 22.1.8。
- vendor/framework 提供固定的 REFramework、Lua、nlohmann JSON、Zydis 和 Zycore 编译输入。对应许可证见 licenses/。

建议在较短的路径解压或克隆源码。深层 Windows 目录可用 Git 的 core.longpaths=true 选项。

从源码目录运行，路径换成本机工具链位置。x64 Visual Studio 开发者命令环境也可提供 VCToolsInstallDir 和 WindowsSdkDir。

~~~powershell
python -B tools/build.py --mingw "C:/tools/llvm-mingw/bin" --msvc-root "C:/tools/MSVC/14.44.35207" --sdk-root "C:/Program Files (x86)/Windows Kits/10"
~~~

构建会编译 10 个 WMP DLL，并按源码清单的 SHA-256 核对。随后使用同一份源码、固定的兼容组件 ZIP 和必要资源生成两个中文安装包。构建全程可离线执行，无需游戏目录。

## 产物

dist/WildsMakeoverProject_v1.1.0/ 内有两个可安装 ZIP、LICENSE 和 licenses/。根据已安装的骨骼前置选择其中一个安装 ZIP。 [安装与使用](README.md) · [进阶规则](README_ADVANCED.md)

给同一命令增加 --check，会重新编译并核对已生成的交付目录。out/native/native-rebuild.json 保存各原生模块的摘要。

兼容组件属于独立发行输入。两版使用 LifetimeGuard 1.0.0 和 SKS 兼容补丁 1.1.0，BoneSystem 版还带查表补丁 1.0.0。其独立 ZIP 和摘要在 compatibility/。重新构建这些组件后，可以用 tools/build_release.py 的 --compatibility 指向包含相同三份 ZIP 的目录。

以下 SHA-256 对应 GitHub 上的 v1.1.0 标签。

~~~
BoneSystem  SHA-256 2d001d36661c35f791ff3f8cbf54dbafdc3702ef99adc5ef108a315cfb19a345
UBS         SHA-256 d64c4f6642596dcde2c973e853e555341254dcda2d8eabb98ed34e91b972735c
~~~

修改 README.md 或 README_ADVANCED.md 后重建，两个安装包会同时收录修改。 [原生构建](NATIVE.md)

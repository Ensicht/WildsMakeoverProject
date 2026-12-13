# 从源码重建

WMP 对 BoneSystem 和 UBS 始终构建同一个安装包 `WildsMakeoverProject_v1.3.3-test31.zip`，与项目 LICENSE、licenses/ 共用一个 `WildsMakeoverProject_v1.3.3-test31` 文件夹。安装包从源码读取 `README.md` 与 `README_ADVANCED.md`。改好说明后，先在 `source_manifest.json` 中更新对应文件的 SHA-256，再重建安装 ZIP。

交付的 `WildsMakeoverProject_v<版本>_Source.zip` 包含源码和 `native-inputs/`。在解压后的项目目录运行。默认构建中文包，重建无需读取游戏目录。

~~~powershell
python -B tools/build_release.py --native native-inputs --out dist
python -B tools/build_release.py --native native-inputs --out dist --check
~~~

构建器按 `source_manifest.json` 校验每个原生文件及资源，生成安装 ZIP 后可按字节核对整个交付目录。发行构建使用 Python 3.14.6 和 zlib 1.3.1.zlib-ng。GitHub 自动生成的源码档案不含 `native-inputs/`，复建已发安装包时请用发行页的项目源码包。

## 原生模块复编

源码 ZIP 包含 10 个 DLL 和 1 个退出清理器的 C++ 源码及固定依赖。按 [原生编译](NATIVE.md) 的说明使用 `tools/rebuild_native.py`。复建已发安装包时，直接用源码包附带的 `native-inputs/` 即可。

### 骨架与接地资源

两个骨架后端共用 `natives/STM/WMPSkeleton`。安装包在该目录下仅放两份原生人类骨架，固定约束统一放在 `natives/STM/WildsMakeoverProject/Constraints`。普通退出回收 `WMPSkeleton/Constraints` 中生成的接地曲线并移除空目录，确认卸载时才另外回收通过结构与内容校验的派生骨架。清理器不扫描 BoneSystem。旧版 BoneSystemForNPC/Constraints 仅清理同格式、同模板的生成曲线和空目录。安装资源仍由 Mod 管理器处理。

### 会话清理器与静态装配模块

`WMPUninstall.exe` 和 `WMPStaticSession.dll` 配套发布。两者共用静态资源清理代码，DLL 启动清理器前还会核对 EXE 的 SHA-256。游戏启动后由 WMP 在后台启动配套清理器，回收旧会话的装配目录，随后休眠等待信号。正常退出后清理本轮发布目录、原版外观副本和可再生鞋底约束，保留设置和派生骨架。菜单二次确认卸载后，WMP 先停用并解除本轮发布，再由清理器在游戏运行期间处理配置、缓存和派生文件，返回进度或失败状态。无需手动运行。

1.3.2 的这两个目标用 MSVC 14.44.35207 和 Windows SDK 10.0.26100.0 编译。下面的命令在项目根目录运行。将示例路径换成本机工具目录。`--mingw` 是构建器的必填参数，这两个目标都由 MSVC 编译。

~~~powershell
python -B tools/rebuild_native.py --target uninstall --target session --msvc-root "C:/VS/VC/Tools/MSVC/14.44.35207" --sdk-root "C:/Program Files (x86)/Windows Kits/10" --mingw "C:/llvm-mingw/bin" --out out/native
~~~

对照 `out/native/native-rebuild.json`，两个目标的 `identical` 都应为 `true`。失败时查看对应子目录的 `compile.log` 和实际摘要。只复编这两个目标时，打包还需要其余 9 个 DLL。

改动清理器或共用代码后，按以下顺序更新发行输入。

1. 先单独编译 `--target uninstall`。确认编译成功，取 `out/native/uninstall/WMPUninstall.exe` 的 SHA-256。新文件与旧清单不同，构建器会报告摘要不符。
2. 将这 32 个字节按原顺序写入 `src/native/session/source/UninstallToolDigest.hpp` 的 `tool_digest`，再单独编译 `--target session`，得到 `out/native/session/WMPStaticSession.dll`。
3. 在 `source_manifest.json` 中更新 `reframework/plugins/` 下这两项的 SHA-256，再运行上面的双目标命令核对。将这两个文件按各自子目录放入包含其余原生输入的构建目录，使用 `tools/build_release.py --native` 指向该目录，构建后再用 `--check` 复核。

`lua54 tests/uninstall.lua` 核对菜单确认、取消、停用失败重试与进度。原生清理握手测试 `tests/native_uninstall.cpp` 仅在独立测试目录中使用。另用 `tests/native_retired_identity.cpp` 核对旧进程号复用和访问受限时的识别。`tests/native_static_recovery.cpp` 用新的本地 NTFS 目录核对旧静态资源的清理和保留范围，两个测试都不需要安装游戏。

## 首次菜单语言

本地交付使用中文默认值。后续需要英文默认包时，用 `--default-language en` 和单独的输出目录。游戏设置中保存的语言优先，菜单中可随时修改。

## 随包兼容补丁与 build 交付

`compatibility/manifest.json` 记录随包补丁的独立 ZIP 摘要、运行路径和适用版本。构建器从同一份独立包提取运行文件及许可证。统一包内带 LifetimeGuard 1.0.0、SKS 兼容补丁 1.1.1-test22 和 BoneSystem 查表补丁 1.0.0；后者的入口仅在选择 BS 后启动。封存的独立补丁保持原字节，构建器将原查表入口放入 Compatibility，由统一入口按前置调用。所需的骨骼前置本体由其作者提供。

随源码封存的独立 ZIP 与单独交付文件相同。重编补丁后，把各兼容补丁的重建 ZIP 放入同一目录，用 `--compatibility` 指向它。LifetimeGuard 的源码在工作区 `projects/LifetimeGuard/update-20261203/source`，BoneSystem 查表的源码在 `projects/BoneSystem/lookup_fix_20261026/release/1.0.0/source`，SKS 兼容补丁按下方的复编命令构建，封存的 1.1.0 是重编基线。沿用 [原生模块编译](NATIVE.md) 的工具链和各组件的复建说明。

```powershell
python -B tools/build_release.py --out dist --native native-build --compatibility rebuilt-patches
python -B tools/build_release.py --out dist --native native-build --compatibility rebuilt-patches --check
```

WMP 的合并交付目录和独立兼容补丁集中在 `NPCStaticReplacement_Work/build`。同目录的 AVM test23 用于合并参考。

后续版本更新 source_manifest.json、Main.lua、Remote/Runtime.lua 和 modinfo.ini 的版本，并刷新清单中被改文件的 SHA-256。构建会校对两处版本，原版安装包可继续按相应源码重建。

## SKS 兼容补丁复编

下载原版 [SKS 1.26.0 发布页](https://github.com/Dimcirui/ShapeKeySystem/releases/tag/v1.26.0) 的安装 ZIP 交给构建器核对，不需要安装到游戏。以下脚本从仓库内的兼容层源码和已封存的兼容补丁基线复编。输出包含独立兼容 ZIP 和匹配回执。

~~~powershell
python -B tools/sks_compatibility/BuildSKS126.py --legacy-project <WMPDependencyCompatibility目录> --upstream <ShapeKeySystem-1.26.0.zip> --out rebuilt-sks --transformed-out rebuilt-sks/inspect --expect-126 cleanup_gc --expect-126 native_expression_policy --expect-126 registered_npc_faces --expect-126 native_facehold_animated_pose_batch --expect-126 scene_lifetime --expect-126 same_scene_actor_retirement --expect-126 native_weight_buffers --expect-126 wilds_signature_addresses --expect-126 deferred_watched_pose --expect-126 expired_source_joints --expect-126 early_expired_replica --expect-126 sculpt_single_owner --test22 --expect-126 current_part_walk --expect-126 wilds_scan_names --expect-126 wilds_signature_workspace --expect-126 native_facehold_lists --expect-126 sculpt_view_rows --expect-126 sculpt_scan_indices --expect-126 buffered_signal_rules --expect-126 sculpt_copy_rows --expect-126 scene_channel_keys --expect-126 sculpt_scalar_inventory --expect-126 rig_refresh_scratch --expect-126 signature_class_calls --expect-126 scene_stream_digest --expect-126 late_target_weights --expect-126 sculpt_owner_masks --expect-126 actor_debug_rows
lua tools/sks_compatibility/TestActorPolicy.lua rebuilt-sks/inspect <本轮ZIP的SHA256>
~~~

本轮命令显式选择 `--test22`，用同一套 REFramework SDK 编译兼容层和 `tools/sks_compatibility/pose` 中的表情插件。改用 `--test21` 可复建上一版，不指定测试参数可复建 test11 对照及其原版插件。支持按角色清理联机捏脸网格登记。在单次扫描中复用部件对象和接口。已确认离场的单目标联机猎人可跳过失效的表情读取。使用 --test10、--test9 或 --test8 可复建相应对照版。大厅其他猎人切区时，确认本人身份后只撤销这名猎人的旧登记。使用 --test7 可复建之前的同场版本。TestStage.lua 覆盖角色复用、任务与大厅的差异、等待和超时。

从 test7 开始，在 SKS 已完成表情固定且没有目标或待恢复动画层时，确认由有效转为整组失效的旧关节后撤销该组写入。用 --test6 可构建不含这项改动的对照。详见 build.json 中的 replay → 1.26.0 → expiry。

从 test5 开始，在原生批处理、监看关节、表情采样和标定代码均匹配时，直接用当帧的姿态数字计算标定值。其他脚本仍可按原接口读取位置、旋转和缩放对象。若第三方替换了读取或计算函数，继续调用当前的函数。

仅运行离线回放时，在上面的 Python 命令中保留输入参数，将输出参数换成 `--match`。仅回放时结果打印至终端。正式构建后查看 `build.json` 的 `replay → 1.26.0 → deferred_pose`，其中包含原版与补丁的表情回放和六组对照。对象由 Lua 测试替身提供，实际游戏耗时和回收需另测。

复建旧的 test4 对照包时请使用独立目录。

~~~powershell
python -B tools/sks_compatibility/BuildSKS126.py --legacy-project <WMPDependencyCompatibility目录> --upstream <ShapeKeySystem-1.26.0.zip> --test4 --out rebuilt-sks-test4 --transformed-out rebuilt-sks-test4/inspect
~~~

test4 安装 ZIP 的 SHA-256 为 `2dcb892ef82e6ec403a8d0da3d7ab9101cd83d206583acea2eb90517384f0c10`。

发行源码里已固定兼容 ZIP 字节。普通 WMP 源码重建直接使用该文件。要测试改过的兼容补丁，请在 `compatibility/manifest.json` 更新对应 ZIP 名和 SHA-256，使用上文构建器接口核对。SKS 本体仍由玩家单独安装。

切图回收由 WMP 的原生加载回调协调。已匹配的 SKS 兼容入口以同一次切图的票据确认原有退场流程收尾，随后 WMP 最多发起一次 REF 主 Lua 收集。过期确认交给 REF 常规回收。场景内单个角色退场仍走实例级清理，兼容模块按原生接口和源码结构识别能力。UBS 路线中，WMP 会在原生加载期释放主 Lua 内已隔离的旧骨架登记。BoneSystem 路线的独立 Lua 继续由其原有入口管理。

在项目根目录分别运行 lua tests/npc_scene_reclamation.lua 和 lua tools/sks_compatibility/TestSceneLifetime.lua，核对加载窗口、当前票据、重入和旧伴随接口。

## 静态 NPC 接管回归

在项目根目录用 Lua 5.4 运行 `lua54 tests/npc_static_input.lua`。测试覆盖游戏先持有原始 USER、有无访问日志、资源晚就绪、原生装配接受与回滚，以及场景或实例变化时取消过期提交。自动装配回归同时核对同一角色的不同状态、仅有相遇抽选时的启动、发布冲突保留和只换脸时沿用本次抽中的套装。`python -B tests/frozen_faces.py` 使用 `lupa.lua54` 核对冻结脸源和真实脸部图谱的合成。

`tests/native_static_setup.cpp` 使用 Session 的生产编译输入，验证真实 PAK 支持的静态发布。将测试程序命名为 `MonsterHunterWilds.exe`，分别在与游戏同盘的两个新目录内运行，参数为已安装游戏的绝对路径和 `observed` 或 `unobserved`。测试在独立目录硬链接原版 PAK，核对公共入口、缓存后只发布私有资源和第三方外观冲突。游戏验收仍需核对实际控制器采用的 USER、装备和捏脸。

`lua54 tests/private_skeleton_startup.lua` 在没有 autorun 模块搜索路径的隔离环境中执行完整骨骼入口，核对 BoneSystem 独立 VM 的依赖加载。游戏 SDK 和回调注册由测试替身提供，不代表真实游戏中的骨骼验收。

`lua54 tests/avm_catalog.lua` 核对 AVM 原版材质名不改变同套五部件编号，覆盖早期静态 Catalog、运行时 Catalog、冻结计划，以及已保存搭配的明确混搭。

`lua54 tests/npc_avm_presets.lua` 核对分组顺序、默认项、全局组显隐及每个 NPC 的独立保存。`lua54 tests/npc_skeleton_reload.lua` 同时覆盖两种后端的现役差分刷新、恢复默认和过期输入拒绝。

在项目根目录运行 `lua54 tests/early_static_startup.lua`，核对提前静态准备、已发布会话复用及隔离环境中的实际模块加载。`lua54 tests/ubs_private_skeleton.lua` 核对 UBS 私有骨架的底层资源身份，以及共享就绪检查和即时换装收尾使用的读取接口。

## 统一骨骼后端回归

`lua54 tests/skeleton_backend.lua` 核对 BS、UBS、无前置、双前置冲突，以及 BS 专属查表入口和兼容扩展的隔离。`tests/private_skeleton_startup.lua` 继续验证 BS 私有 VM 和 UBS 主 VM 各自的实际客户端协议。

`python -B tests/unified_package.py` 直接从当前统一 ZIP 运行启动、热加载和显隐消费者，并执行打包后的 BS 查表入口隔离测试；可用第一个参数指定其它安装 ZIP。

`lua54 tests/ubs_native_restore.lua` 运行实际 UBS 观察器和适配器，复现换回原装后没有注册胸甲、前置更新提前返回的时序，核对原骨架、动作 Rig、姿态混合及足部修正的恢复；同时覆盖延迟关节构造、前置名册移除、缺少 Rig 和过期来源。

## NPC 即时应用回归

`lua54 tests/npc_policy_reload.lua` 核对指定 NPC 的选择失效及无关角色的会话选择保留。`lua54 tests/npc_reload_changes.lua` 核对套装、脸源与无关设置的影响范围。`lua54 tests/npc_live_reload.lua` 核对排队、请求接受、模型就绪后的骨骼收尾、连续修改与场景切换；`lua54 tests/npc_live_menu.lua` 核对共用菜单在各后端中的中英文反馈。`tests/npc_static_input.lua` 同时覆盖静态与动态的即时覆盖、原始来源恢复、拒绝回滚、未就绪时保留当前模型，以及重复提交同一套装时保留显隐验收回执。

`lua54 tests/npc_baseline_loading.lua` 核对异步原始 USER 的单次创建与持有。`lua54 tests/npc_face_prefab_loading.lua` 核对脸部模板的 Standby、Ready 与引用持有；共享 Prefab 的并存和退役由 `tests/npc_static_input.lua` 覆盖。`lua54 tests/npc_live_native.lua` 核对原生重建适配器及体格消费者，并复现恢复无捏脸输入时旧角色编辑控制器继续生成头部部件的时序与提交失败回滚。 同时核对主 Lua 重载后无 URI 输入的实际来源恢复，以及身体就绪、头部仍生成时的完成屏障。

`tests/native_baseline.cpp` 使用真实游戏 PAK 读取纳塔、阿尔玛的原始 USER，并在独立测试目录核对私有资源租约、取消后私有路径的来源反查与 Lua 重载后的重复复用；不修改游戏目录。使用与 Session 相同的 MSVC、SDK 和 Zstandard 输入编译，运行参数依次为游戏根目录、尚不存在的绝对测试目录。游戏验收需在同一场景切换套装和捏脸，核对实际 VisualSetting、五部件与渲染 Mesh，并区分请求接受与装配完成。

`tests/native_global_frame.cpp` 核对同步原生作用域的正常返回、错误传播、嵌套与当前线程上下文，并覆盖 Prefab 临时引用降到零后再交给 Creator 的生命周期。测试程序参数为游戏 EXE 的绝对路径，以只读映射验证解析入口。游戏日志中的请求前、作用域内与返回后计数用于核对真实调用边界，不能用离线结果替代实例验收。

`lua54 tests/npc_skeleton_reload.lua` 在完整私有骨骼入口中复现同一 NPC 根对象命中旧缓存后换装，核对定向刷新、原装骨架独立持有、取消恢复、构造完成回读及玩家隔离。`tests/private_skeleton_startup.lua` 同时核对 BoneSystem、UBS 和无骨骼前置时的跨 VM 收尾协议。游戏验收还需检查实际骨架路径、关节构造和头发显隐。

`lua54 tests/npc_adult_leg_reload.lua` 使用完整骨架字节和实际派生、缓存模块，核对跨套装重新生成成人腿部修正、同源复用和连续双向切换。`npc_skeleton_reload.lua` 同时核对 BS、UBS 换装后复用原始腿部参考，不从已替换的关节重新采样。

`lua54 tests/npc_visibility_late_head.lua` 运行实际显隐适配器、事件路由与材质策略，核对晚登记的头发和眉毛、晚就绪材质、当前脸部归属及本角色显隐队列完成；保留原注册子物和 UBS 独立头发契约。

`lua54 tests/npc_head_appearance.lua` 核对普通装备的原生头盔适配、同显示模式下晚生成的头发、当前实例绑定和过期对象拒写。`npc_skeleton_reload.lua` 同时覆盖 MOD 与普通男女装备的切换、通用骨架实际挂载和构造完成，以及取消后的原装恢复；UBS 的动作、姿态与足部清理由 `ubs_native_restore.lua` 验证。

联机猎人的即时修改由 `tests/remote_live_queue.lua`、`tests/remote_live_native.lua` 和 `tests/remote_live_face.lua` 覆盖。依次核对规则差异与短猎人 ID、只改当前本机复制体、原生完成读回、固定预设和保留原脸。

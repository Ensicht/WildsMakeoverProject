
"""Rebuild WMP's native inputs into a separate directory."""

from argparse import ArgumentParser
import json
import os
import re
from pathlib import Path
import subprocess

from build_current import no_links, sha256

ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT / "src/native"
TARGETS = {
    "uninstall": "WMPUninstall.exe",
    "session": "WMPStaticSession.dll",
    "guard-status": "WMPLifetimeGuardStatus.dll",
    "forefoot": "WMPForefoot.dll",
    "adult-forefoot": "WMPAdultForefoot.dll",
    "adult-forward": "WMPAdultForward.dll",
    "adult-support": "WMPAdultSupport.dll",
    "npc-face": "WMPNpcFace.dll",
    "stock-bridge": "WMPBoneSystemBridge.dll",
    "stock-face-gate": "WMPStockFaceGate.dll",
    "visibility": "WMPVisibility.dll",
}
CLANG = ["-std=c++20", "-O2", "-static", "-Wall", "-Wextra", "-Werror"]
SHARED = ["-shared", "-Wl,--no-insert-timestamp"]


def pins():
    base = json.loads((ROOT / "source_manifest.json").read_bytes())["files"]
    entries = {Path(path).name: value["sha256"] for path, value in base.items()
               if path.endswith(".dll") or path=="reframework/plugins/WMPUninstall.exe"}
    return {component: entries[name] for component, name in TARGETS.items()}


def msvc_environment(msvc, kits):
    version = "10.0.26100.0"
    binary = msvc / "bin/Hostx64/x64"
    env = {k: v for k, v in os.environ.items() if k.upper() not in {"CL", "_CL_", "LINK", "_LINK_"}}
    env["PATH"] = os.pathsep.join((str(binary), env["PATH"]))
    env["INCLUDE"] = os.pathsep.join(map(str, (msvc / "include", *(
        kits / f"Include/{version}/{part}" for part in ("ucrt", "shared", "um")))))
    env["LIB"] = os.pathsep.join(map(str, (msvc / "lib/x64", *(
        kits / f"Lib/{version}/{part}/x64" for part in ("ucrt", "um")))))
    return binary / "cl.exe", env


def msvc(component, target, framework, msvc_root, sdk_root):
    compiler, env = msvc_environment(msvc_root, sdk_root)
    sdk = framework / "REFramework"
    lua = sdk / "dependencies/lua/src"
    lib = framework / "build/lua.lib"
    source = NATIVE / component
    standard = [compiler, "/nologo", "/std:c++20", "/EHsc", "/W4", "/WX", "/utf-8",
                "/O2", "/MT"]
    command = []
    if component == "session":
        command = [*standard, "/permissive-", "/DNOMINMAX", "/D_WIN32_WINNT=0x0A00",
                   "/DNTDDI_VERSION=0x0A000000", f"/I{sdk / 'include'}",
                   f"/I{sdk / 'dependencies'}", f"/I{lua}", f"/I{source / 'generated'}",
                   f"/I{ROOT / 'vendor/zstd'}", "/LD", source / "source/Session.cpp",
                   NATIVE / "guard-status/LifetimeGuardStatus.cpp", "zstddeclib.obj", lib, "bcrypt.lib"]
    elif component == "uninstall":
        command = [*standard, "/permissive-", "/DNOMINMAX", "/D_WIN32_WINNT=0x0A00",
                   "/DNTDDI_VERSION=0x0A000000", f"/I{sdk / 'dependencies'}", source / "Uninstall.cpp",
                   "bcrypt.lib", "user32.lib"]
    elif component == "guard-status":
        command = [compiler, "/nologo", "/std:c++17", "/W4", "/WX", "/O2", "/MT",
                   f"/I{lua}", "/LD", source / "LifetimeGuardStatus.cpp", lib]
    else:
        flags = [*standard, "/bigobj", "/external:W0", f"/external:I{sdk / 'include'}",
                 f"/external:I{lua}", "/DNDEBUG"]
        if component == "stock-face-gate":
            deps = framework / "build/_deps"
            zydis = deps / "zydis-src"
            command = [*flags, "/DZYDIS_STATIC_BUILD", "/DZYCORE_STATIC_BUILD",
                       f"/I{source / 'native'}",
                       f"/external:I{zydis / 'include'}",
                       f"/external:I{zydis / 'dependencies/zycore/include'}",
                       "/LD", source / "native/Plugin.cpp", source / "resolver/resolver.cpp",
                       lib, deps / "zydis-build/Zydis.lib", deps / "zydis-build/zycore/Zycore.lib"]
        else:
            command = [*flags, "/LD", source / "Plugin.cpp", lib]
    return [*command, f"/Fe:{target}", "/link", "/INCREMENTAL:NO", "/Brepro"], env


def mingw(component, target, bin_dir, framework):
    compiler = bin_dir / "clang++.exe"
    source = NATIVE / component
    if component == "stock-bridge":
        flags = ["-std=c++17", "-O2", "-Wall", "-Wextra", "-Werror", "-static"]
        return [compiler, *flags, f"-I{source}", *SHARED, source / "bridge.cpp",
                "-lbcrypt", "-o", target]
    if component == "adult-forward":
        return [bin_dir / "x86_64-w64-mingw32-clang++.exe", "-std=c++23", "-O2", "-Wall",
                "-Wextra", "-Werror", "-Wno-unused-function", "-static", "-D_WIN32_WINNT=0x0A00",
                "-DABSOLUTE_RDX_EMBED", "-DWMP_ENDPOINT_FORWARD", *SHARED, "-Wl,--exclude-all-symbols",
                f"-I{source}", f"-I{source / 'native'}", source / "AdultForwardSolver.cpp",
                source / "native/absolute_rdx.cpp", source / "native/trampolines.S", "-o", target]
    if component == "npc-face":
        sdk = framework / "REFramework"
        flags = [*CLANG, "-Wno-extern-c-compat", "-fms-extensions", "-fno-fast-math",
                 "-ffp-contract=off", f"-I{sdk / 'include'}", f"-I{sdk / 'dependencies/lua/src'}"]
        unit = "Plugin.cpp"
    else:
        flags = CLANG
        unit = {"adult-forefoot": "adult_forefoot_plugin.cpp",
                "adult-support": "adult_support_pair_plugin.cpp"}.get(component, "forefoot_plugin.cpp")
    return [compiler, *flags, f"-I{source}", *SHARED, source / unit, "-o", target]


def run(command, folder, env):
    proc = subprocess.run(list(map(str, command)), cwd=folder, env=env, capture_output=True)
    with (folder / "compile.log").open("ab") as report:
        report.write(proc.stdout + proc.stderr)
    proc.check_returncode()


def link_stock_gate(command, folder, env):
    # Reuse the frozen release's anonymous namespace identifiers so moving
    # the source tree does not change the MSVC object symbols.
    identities = {"Plugin.obj": b"?A0x20863f9f", "resolver.obj": b"?A0x4b674e62"}
    sources = [unit for unit in command if isinstance(unit, Path) and unit.suffix == ".cpp"]
    split = command.index("/LD") + 1
    run([*command[:split], "/c", *sources], folder, env)
    objects = {}
    for unit in sources:
        obj = folder / (unit.stem + ".obj")
        raw = obj.read_bytes()
        names = set(re.findall(rb"\?A0x[0-9a-fA-F]{8}", raw))
        if len(names) != 1:
            raise RuntimeError(f"unexpected anonymous namespace metadata in {obj.name}")
        obj.write_bytes(raw.replace(next(iter(names)), identities[obj.name]))
        objects[unit] = obj.name
    run([objects.get(arg, arg) for arg in command], folder, env)


def build(component, folder, framework, bin_dir, msvc_root, sdk_root):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "compile.log").write_bytes(b"")
    target = folder / TARGETS[component]
    if component in {"uninstall", "session", "guard-status", "stock-face-gate", "visibility"}:
        command, env = msvc(component, target, framework, msvc_root, sdk_root)
        if component == "session":
            run([command[0], "/nologo", "/c", "/TC", "/O2", "/MT", "/W3", "/Brepro",
                 ROOT / "vendor/zstd/zstddeclib.c", "/Fozstddeclib.obj"], folder, env)
    else:
        command, env = mingw(component, target, bin_dir, framework), os.environ.copy()
    env["TEMP"] = env["TMP"] = str(folder)
    if component == "stock-face-gate":
        link_stock_gate(command, folder, env)
    else:
        run(command, folder, env)
    return {"file": target.name, "sha256": sha256(target.read_bytes())}


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--framework", type=Path, default=ROOT / "vendor/framework")
    parser.add_argument("--msvc-root", type=Path, default=os.environ.get("VCToolsInstallDir"),
                        help="MSVC 14.44.35207 tool directory")
    parser.add_argument("--sdk-root", type=Path, default=os.environ.get("WindowsSdkDir"),
                        help="Windows Kits/10 directory")
    parser.add_argument("--mingw", required=True, type=Path, help="LLVM-MinGW bin directory")
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--target", action="append", choices=TARGETS)
    options = parser.parse_args()
    destination = options.out.absolute()
    no_links(destination)
    expected = pins()
    if not (options.msvc_root and options.sdk_root):
        parser.error("supply --msvc-root and --sdk-root or use an x64 Visual Studio developer shell")
    msvc_root, sdk_root = options.msvc_root.resolve(), options.sdk_root.resolve()
    all_ok, result = True, {}
    for component in options.target or TARGETS:
        folder = destination / component
        no_links(folder)
        try:
            data = build(component, folder, options.framework.resolve(), options.mingw.resolve(),
                         msvc_root, sdk_root)
            data["expected"] = expected[component]
            data["identical"] = data["sha256"] == data["expected"]
        except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
            data = {"identical": False, "error": str(error)}
        all_ok &= data["identical"]
        result[component] = data
        print(component, "identical" if data["identical"] else "check compile.log or digest", flush=True)
    (destination / "native-rebuild.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    if not all_ok:
        raise SystemExit(1)


if __name__ == "__main__":
    main()

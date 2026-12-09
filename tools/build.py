"""Compile WMP and build the unified installation ZIP on Windows x64."""
from argparse import ArgumentParser
from pathlib import Path
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--mingw", required=True, type=Path, help="LLVM-MinGW bin directory")
    parser.add_argument("--msvc-root", type=Path, help="MSVC 14.44.35207 tool directory")
    parser.add_argument("--sdk-root", type=Path, help="Windows Kits/10 directory")
    parser.add_argument("--out", type=Path, default=ROOT / "dist")
    parser.add_argument("--default-language", choices=("zh", "en"), default="zh")
    parser.add_argument("--check", action="store_true", help="recompile and compare existing output files")
    args = parser.parse_args()

    native = ROOT / "out/native"
    compiler = [sys.executable, "-B", ROOT / "tools/rebuild_native.py",
                "--mingw", args.mingw.resolve(), "--out", native]
    for flag, path in (("--msvc-root", args.msvc_root), ("--sdk-root", args.sdk_root)):
        if path is not None:
            compiler.extend((flag, path.resolve()))
    subprocess.run(compiler, cwd=ROOT, check=True)

    package = [sys.executable, "-B", ROOT / "tools/build_release.py",
               "--native", native, "--out", args.out.resolve(),
               "--default-language", args.default_language]
    if args.check:
        package.append("--check")
    subprocess.run(package, cwd=ROOT, check=True)


if __name__ == "__main__":
    main()

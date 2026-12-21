#!/usr/bin/env python3
"""Relocate a Homebrew TDLib bottle and its non-system dylibs inside the app."""
import os
import pathlib
import shutil
import subprocess
import sys

source = pathlib.Path(sys.argv[1]).resolve(strict=True)
target = pathlib.Path(sys.argv[2])
resources = pathlib.Path(sys.argv[3])
target.mkdir(parents=True, exist_ok=True)
resources.mkdir(parents=True, exist_ok=True)
tools = ("otool", "install_name_tool", "codesign", "lipo")

def run(*args):
    return subprocess.check_output(args, text=True)

def dependencies(path):
    output = run("otool", "-L", str(path)).splitlines()[1:]
    return [line.strip().split(" (compatibility", 1)[0] for line in output if " (compatibility" in line]

def identity(path):
    value = run("otool", "-D", str(path)).splitlines()
    return value[1].strip() if len(value) > 1 else None

def resolve(dep, original):
    if dep.startswith("/opt/homebrew/"):
        return pathlib.Path(dep).resolve(strict=True)
    if dep.startswith("@loader_path/"):
        return (original.parent / dep[len("@loader_path/"):]).resolve(strict=True)
    if dep.startswith("@rpath/"):
        name = dep[len("@rpath/"):]
        folders = [original.parent, pathlib.Path("/opt/homebrew/lib")]
        load = run("otool", "-l", str(original)).splitlines()
        for i, line in enumerate(load):
            if line.strip() == "cmd LC_RPATH":
                for item in load[i+1:i+5]:
                    if item.strip().startswith("path "):
                        raw = item.strip()[5:].split(" (offset", 1)[0]
                        if raw.startswith("@loader_path/"):
                            folders.append(original.parent / raw[len("@loader_path/"):])
                        elif raw.startswith("/opt/homebrew/"):
                            folders.append(pathlib.Path(raw))
        for folder in folders:
            candidate = folder / name
            if candidate.is_file():
                return candidate.resolve(strict=True)
        for formula in ["openssl@4", "openssl@3", "readline", "tdlib"]:
            candidate = pathlib.Path("/opt/homebrew/opt") / formula / "lib" / name
            if candidate.is_file():
                return candidate.resolve(strict=True)
    if dep.startswith(("/usr/lib/", "/System/Library/")):
        return None
    raise RuntimeError(f"Unresolved non-system library: {dep}")

copied = {}
notices = set()

def bundle(original, name):
    path = target / name
    if name in copied:
        if copied[name] != original:
            raise RuntimeError(f"Conflicting library name: {name}")
        return
    copied[name] = original
    shutil.copy2(original, path)
    path.chmod(0o755)
    run("lipo", str(path), "-verify_arch", "arm64")
    ident = identity(original)
    changes = []
    for dep in dependencies(original):
        if dep == ident:
            continue
        resolved = resolve(dep, original)
        if resolved is None:
            continue
        child = pathlib.Path(dep).name
        # Preserve install-name basename, not the resolved bottle symlink name.
        bundle(resolved, child)
        changes += ["-change", dep, "@loader_path/" + child]
    if ident:
        changes += ["-id", "@loader_path/" + name]
    if changes:
        run("install_name_tool", *changes, str(path))
    run("codesign", "--force", "--sign", "-", str(path))
    # Homebrew bottles retain project license files next to their lib directory.
    formula = original.parent.parent
    if formula not in notices:
        notices.add(formula)
        for item in formula.iterdir():
            if item.is_file() and item.name.upper().startswith(("LICENSE", "COPYING", "NOTICE")):
                dest = resources / (formula.parent.name + "-" + item.name)
                shutil.copy2(item, dest)

bundle(source, "libtdjson.dylib")
(resources / "TDLib-source.txt").write_text("TDLib: https://github.com/tdlib/td (Boost Software License 1.0)\nHomebrew formula and dependency licenses: https://formulae.brew.sh/formula/tdlib\n")

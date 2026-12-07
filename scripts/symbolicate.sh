#!/bin/bash
# Turns MoShot's addresses in a crash report back into function names and line numbers.
#
#   scripts/symbolicate.sh MoShot-2026-12-07-153002.ips          a crash report from a diagnostics package
#   scripts/symbolicate.sh summary.txt                           or the crash summary pasted into an issue
#   scripts/symbolicate.sh report.ips path/to/MoShot.app.dSYM    with a dSYM (or its zip) other than the default
#   ALL_THREADS=1 scripts/symbolicate.sh report.ips              every thread, not only the one that crashed
#
# Without a dSYM argument it uses dist/MoShot-<version>.dSYM.zip, the version being the one the
# report names; scripts/build-app.sh writes that file and every release carries it. A dSYM only
# fits the build it was made with, so the script compares their UUIDs first.
# For a pasted summary of an Intel crash, set ARCH=x86_64.
set -euo pipefail
[[ $# -ge 1 && -f "$1" ]] || { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
cd_root="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

exec python3 - "$1" "${2:-}" "$cd_root" "$WORK" <<'PYTHON'
import json, os, re, subprocess, sys

report_path, dsym, root, work = sys.argv[1:5]
text = open(report_path, encoding="utf-8", errors="replace").read()
own = ("MoShot", "MoShot.debug.dylib")

def fail(message):
    sys.exit("symbolicate: " + message)

def find_dsym(version):
    path = dsym or os.path.join(root, "dist", f"MoShot-{version}.dSYM.zip")
    if not os.path.exists(path):
        fail(f"no dSYM at {path}; download MoShot-{version}.dSYM.zip from the release, or pass one")
    if path.endswith(".zip"):
        subprocess.run(["ditto", "-x", "-k", path, work], check=True)
        path = work
    for folder, _, files in os.walk(path):
        if folder.endswith(os.path.join("Contents", "Resources", "DWARF")) and files:
            return os.path.join(folder, files[0])
    fail(f"no DWARF file inside {path}")

def uuids(dwarf):
    out = subprocess.run(["dwarfdump", "--uuid", dwarf], capture_output=True, text=True).stdout
    return {m.group(2): m.group(1).lower() for m in re.finditer(r"UUID: (\S+) \((\S+)\)", out)}

def resolve(dwarf, arch, offsets):
    if not offsets:
        return {}
    out = subprocess.run(["atos", "-o", dwarf, "-arch", arch, "-offset"] + [hex(o) for o in offsets],
                         capture_output=True, text=True).stdout.splitlines()
    return dict(zip(offsets, out))

try:
    first, rest = text.split("\n", 1)
    header, body = json.loads(first), json.loads(rest)
except ValueError:
    header = body = None

if body is None:
    # A summary as MoShot writes it: "4  MoShot +0x1ebf34  symbol".
    version = re.search(r"^\s*MoShot: (\S+)", text, re.M)
    if not version:
        fail("this is neither a crash report nor a crash summary")
    dwarf = find_dsym(version.group(1))
    arch = os.environ.get("ARCH", "arm64")
    pattern = re.compile(r"^(\s*\d+\s+MoShot(?:\.debug\.dylib)?) \+0x([0-9a-f]+).*$", re.M)
    names = resolve(dwarf, arch, sorted({int(m.group(2), 16) for m in pattern.finditer(text)}))
    print(pattern.sub(lambda m: f"{m.group(1)} +0x{m.group(2)}  {names[int(m.group(2), 16)]}", text))
    sys.exit(0)

images = body.get("usedImages", [])
mine = [i for i, image in enumerate(images) if image.get("name") in own]
if not mine:
    fail("the report has no MoShot image")
image = images[mine[0]]
dwarf = find_dsym(header.get("app_version", "?"))
arch = image.get("arch", "arm64")
found = uuids(dwarf)
if found.get(arch) != image.get("uuid", "").lower():
    fail(f"the dSYM does not fit this report: the report's MoShot is {image.get('uuid')} ({arch}), "
         f"the dSYM has {found or 'no UUID'}. It needs the dSYM of exactly that build.")

threads = body.get("threads", [])
crashed = body.get("faultingThread")
shown = range(len(threads)) if os.environ.get("ALL_THREADS") else [crashed] if crashed is not None else range(len(threads))
offsets = sorted({f["imageOffset"] for t in shown for f in threads[t].get("frames", []) if f.get("imageIndex") in mine})
names = resolve(dwarf, arch, offsets)

exception = body.get("exception", {})
print(f"MoShot {header.get('app_version')} ({header.get('build_version')}) on {header.get('os_version')}, {header.get('timestamp')}")
print(f"{exception.get('type', '')} ({exception.get('signal', '')})  {body.get('termination', {}).get('indicator', '')}")
for lines in (body.get("asi") or {}).values():
    for line in lines:
        print("  " + line)
for t in shown:
    thread = threads[t]
    label = thread.get("queue") or thread.get("name") or ""
    print(f"\nThread {t}{' (crashed)' if t == crashed else ''}  {label}")
    for n, frame in enumerate(thread.get("frames", [])):
        index = frame.get("imageIndex")
        name = images[index].get("name", "?") if index is not None and index < len(images) else "?"
        if index in mine:
            symbol = names.get(frame["imageOffset"], "?")
        else:
            symbol = f"{frame.get('symbol', '?')} + {frame.get('symbolLocation', 0)}"
        print(f"{n:<3} {name:<28} {symbol}")
PYTHON

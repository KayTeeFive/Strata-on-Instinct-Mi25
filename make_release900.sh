#!/usr/bin/env bash
# Build a gfx900 engine archive in the layout of the upstream Strata engine packages:
#   release/strata-engine-<version>-linux-x86_64-hip-gfx900.tar.gz
# Compiles through run_build900.sh (RELEASE=1), then only packs the result.
# Variables: JOBS, CLEAN=1, SKIP_BUILD=1 (only repack)
set -euo pipefail

ROOT=$(dirname "$(readlink -f "$0")")
IMAGE=strata900:forky
B=build-900-release

if [ "${SKIP_BUILD:-0}" != 1 ]; then
    RELEASE=1 BUILD_DIR=$B "$ROOT/run_build900.sh"
fi
[ -x "$ROOT/src/$B/strata" ] || { echo "ERROR: src/$B/strata not found" >&2; exit 1; }
mkdir -p "$ROOT/release"

docker run --rm -i -v "$ROOT/src":/src -v "$ROOT/release":/release -w /src \
    -e B="$B" -e OWNER="$(id -u):$(id -g)" "$IMAGE" bash -s <<'INNER'
set -euo pipefail
command -v patchelf >/dev/null || { apt-get update -qq && apt-get install -y -qq patchelf >/dev/null; }

python3 - <<'PY'
import glob, json, os, re, shutil, subprocess, sys
from pathlib import Path

src, out, b = Path("/src"), Path("/release"), Path("/src") / os.environ["B"]
sys.path[:0] = [str(src / "terminal"), str(src / "tools/packaging")]
from strata_control import engine_component as ec
import feed_tool

version = re.search(r'STRATA_VERSION=\\*"([0-9.]+)', (b / "build.ninja").read_text()).group(1)
commit = subprocess.run(["git", "-c", "safe.directory=/src", "rev-parse", "HEAD"],
                        capture_output=True, text=True, check=True).stdout.strip()
folder = out / f"{version}-linux-x86_64-hip-gfx900"
shutil.rmtree(folder, ignore_errors=True)
(folder / "licenses").mkdir(parents=True)
shutil.copy2(b / "strata", folder / "strata")

# libraries the target system provides (C/C++ runtime, DRM); everything else is bundled
SYSTEM = re.compile(r"^(ld-linux.*|lib(c|m|dl|rt|pthread|gcc_s|stdc\+\+)\.so.*|libdrm.*)$")

def deps(path):
    text = subprocess.run(["ldd", str(path)], capture_output=True, text=True, check=True).stdout
    if "not found" in text:
        sys.exit(f"missing libraries for {path}:\n{text}")
    return re.findall(r"^\s*(\S+) => (/\S+)", text, re.M)

wanted = dict(deps(folder / "strata"))
# comgr is loaded with dlopen, so ldd does not list it
for p in glob.glob("/usr/lib/x86_64-linux-gnu/libamd_comgr.so.[0-9]"):
    wanted[os.path.basename(p)] = p
    wanted.update(deps(p))

libs = []
for name, path in sorted(wanted.items()):
    if SYSTEM.match(name):
        continue
    real = os.path.realpath(path)
    shutil.copy2(real, folder / name)
    libs.append(folder / name)
    owner = subprocess.run(["dpkg", "-S", real], capture_output=True, text=True).stdout
    if not owner:                       # /usr merge: dpkg may know the path without /usr
        owner = subprocess.run(["dpkg", "-S", real.removeprefix("/usr")], capture_output=True, text=True).stdout
    pkg = owner.split(":")[0]
    notice = Path("/usr/share/doc") / pkg / "copyright"
    if pkg and notice.is_file():
        shutil.copy2(notice, folder / "licenses" / f"{pkg}.txt")
    else:
        print(f"WARNING: no license notice found for {name}")

# rocBLAS kernels: gfx900 files and the files that are not tied to an architecture
for d in glob.glob("/usr/lib/x86_64-linux-gnu/rocblas/*/library"):
    for f in Path(d).iterdir():
        if f.is_file() and ("gfx900" in f.name or "gfx" not in f.name):
            (folder / "rocblas/library").mkdir(parents=True, exist_ok=True)
            shutil.copy2(f, folder / "rocblas/library" / f.name)

for f in [folder / "strata", *libs]:
    subprocess.run(["patchelf", "--set-rpath", "$ORIGIN", str(f)], check=True)
(folder / "strata").chmod(0o755)
for f in src.glob("LICENSE*"):
    shutil.copy2(f, folder / f.name)

build = {"version": version, "source": commit, "variant": "gfx900", "archs": ["gfx900"], "portable": True}
(folder / "BUILD.json").write_text(json.dumps(build) + "\n")

files = [{"path": p.relative_to(folder).as_posix(), "sha256": feed_tool._sha256(p), "bytes": p.stat().st_size}
         for p in sorted(folder.rglob("*")) if p.is_file()]
manifest = {"schema_version": ec.SCHEMA_VERSION, "id": ec.COMPONENT_ID, "name": ec.COMPONENT_ID,
            "version": version, "platform": "linux-x86_64", "backend": "hip", "archs": ["gfx900"],
            "min_driver": {}, "build_id": commit[:9] + "+gfx900", "entrypoint": "strata",
            "files": files, "signature": None, "variant": "gfx900",
            "notes": "Unofficial experimental gfx900 build: engine only, no picture readers"}
(folder / ec.MANIFEST).write_text(json.dumps(manifest, indent=1) + "\n")

# the upstream checker and the upstream archiver
ec.verify(ec.read_manifest(folder, ec.COMPONENT_ID), full=True)
entry = feed_tool.pack_engine(folder, out)
name = entry["url"].split("/")[-1]
(out / (name + ".sha256")).write_text(f"{entry['sha256']}  {name}\n")
print(f"OK: release/{name} ({entry['size'] / 2**20:.0f} MiB, {len(files)} files)")
PY
chown -R "$OWNER" /release
INNER

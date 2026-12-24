# Installing the custom gfx900 engine into Strata // TBD

Experimental and unofficial. The commands follow the Strata sources, but these steps have not been tested on a machine.

The archive replaces **only the engine**. The server, the web UI and the model tools stay those of Strata.

## Requirements

- Strata installed, or a checkout of it with a Python environment (step 5 covers a fresh one)
- Debian forky or sid, x86_64: the engine libraries come from forky
- One or two `gfx900` cards, `/dev/kfd`, your user in the `render` and `video` groups
- `ulimit -l` prints `unlimited`

## Desktop app (AppImage)

The desktop app is not supported with this engine: Strata setup does not list
`gfx900`, so the app cannot create a run config for these cards. Use the server
and its web UI instead (steps 5 and 6), then open http://127.0.0.1:8080.

## 1. Unpack to a permanent directory

The rocBLAS kernels are used from here, so do not unpack to `/tmp`.

```sh
sha256sum -c strata-engine-*-hip-gfx900.tar.gz.sha256
E=$HOME/strata900/engine
mkdir -p "$E"
tar -xzf strata-engine-*-hip-gfx900.tar.gz -C "$E"
```

## 2. Check that it runs

```sh
ldd "$E/strata" | grep 'not found'     # no output expected
"$E/strata" --version
```

## 3. Register it in Strata (optional)

```sh
strata components add-build "$HOME/strata900/engine" --backend hip
strata components engines              # shown as a local build
```

Strata copies `strata`, its libraries and `BUILD.json` into `~/.local/share/strata/components/engine/` and switches to it. It does **not** copy `rocblas/`, so keep the directory from step 1.

Registering alone is not enough on `gfx900`: Strata setup does not list this architecture, so `strata launch` is not expected to create a run config for it. Use steps 4 and 6.

## 4. Point a run config to the engine

If you already have a run config (`strata-*.json`), this changes the engine in a copy of it. Replace the path in `CFG`:

```sh
CFG=/path/to/strata-model.json python3 - <<'PY'
import json, os
src = os.environ["CFG"]
engine = os.path.expanduser("~/strata900/engine")
cfg = json.load(open(src))
cfg["exe"] = engine + "/strata"
cfg.setdefault("env", {}).update({
    "ROCBLAS_TENSILE_LIBPATH": engine + "/rocblas/library",
    "STRATA_SM90_PERF": "0",
})
out = src.removesuffix(".json") + "-gfx900.json"
json.dump(cfg, open(out, "w"), indent=2)
print(out)
PY
```

The config's `args` must contain `--spec 2` or higher and `--prefill` for IQ packs.

## 5. No run config yet

Get the server files from the commit the engine was built from and pack the model:

```sh
sudo apt install git python3-venv
cd ~/strata900
git clone https://github.com/Niko1221/Strata.git src
git -C src checkout "$(python3 -c 'import json;print(json.load(open("engine/BUILD.json"))["source"])')"
python3 -m venv venv
venv/bin/pip install numpy regex jinja2 gguf

M=$HOME/Documents/Strata/Models/IQ2_XS
export S1=$M/Qwen3.8-Flash-Next-GSQ-RCO-IQ2_XS-00001-of-00002.gguf
export S2=${S1/-00001-of-/-00002-of-}
venv/bin/python src/terminal/tools/iq_pack.py --gguf "$S1" --out pack --experts-bin

python3 - <<'PY'
import json, os
home = os.path.expanduser("~/strata900")
cfg = {
    "exe": home + "/engine/strata",
    "args": ["--pack", home + "/pack",
             "--native", os.environ["S1"], "--ple-gguf", os.environ["S2"],
             "--expert-profile", home + "/src/terminal/data/expert-profile.bin",
             "--expert-cache", "auto", "--prefill", "512", "--spec", "3",
             "--max-context", "131072", "--kv", "int8", "--kv-resident", "32768",
             "--mmap-experts"],
    "env": {"ROCBLAS_TENSILE_LIBPATH": home + "/engine/rocblas/library",
            "STRATA_SM90_PERF": "0"},
    "cwd": home,
    "tokenizer": home + "/pack/tokenizer",
    "model_name": "qwen3.8-flash-next-iq2_xs",
    "reasoning_effort": "medium",
    "log": home + "/strata.log",
    "host": "127.0.0.1",
    "port": 8080,
}
json.dump(cfg, open(home + "/strata.json", "w"), indent=2)
PY
```

For two GPUs add `"--layer-split", "auto"` to `args`, and `"backend": "hip", "gpu": [1, 0]` to the config. Coder models need `expert-profile-coder.bin`.

## 6. Start

With the config from step 5:

```sh
cd ~/strata900
venv/bin/python src/terminal/serve/server.py --engine strata --config strata.json --port 8080
```

With the config from step 4, run the same command with the `server.py`, Python environment and config of your installation.

Ask it `What is 17*23?` through `http://127.0.0.1:8080` and expect 391.

## Revert

- Run your original config again.
- If you did step 3: `strata components use newest`, then `strata components remove <folder>` with the name shown by `strata components engines`.
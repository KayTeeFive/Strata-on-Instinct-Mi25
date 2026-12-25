# Strata on gfx900 (Instinct MI25, Radeon Pro WX 9100)

Build and run scripts for [Strata](https://github.com/Niko1221/Strata) on Vega 10 (`gfx900`) cards.

Upstream Strata does not support `gfx900`. This repository reuses its `gfx906` compatibility build, adds a small patch and builds everything in Docker with Debian's ROCm packages.

## Status: experimental

| Item | State |
| --- | --- |
| Build for `gfx900` | Uses the `gfx906` compat layer plus `patches/gfx900-build.patch` |
| GPU detection | HIP 6.4.3 (Debian forky) sees two WX 9100 |
| Inference | **Not verified yet.** Check the answers before relying on them |
| MI25 | Same GPU architecture, not tested |

Expect lower speed than on MI50: `gfx900` has no packed dot product instruction, so it is emulated.

## Requirements

- Linux with the `amdgpu` kernel driver (`/dev/kfd` present). Developed on Debian
- Docker and Git. ROCm is **not** needed on the host
- One or two `gfx900` cards (tested hardware: 2x WX 9100 16 GB)
- About 32 GB RAM and a fast SSD
- Free disk space for the model, the packed copy (about 35 GB for IQ2_XS) and Docker images

## Model

Both GGUF shards of an IQ2_XS model from [ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-GGUF](https://huggingface.co/ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-GGUF). Put them in a directory of their own:

```text
~/Documents/Strata/Models/IQ2_XS/
├── Qwen3.8-Flash-Next-GSQ-RCO-IQ2_XS-00001-of-00002.gguf
└── Qwen3.8-Flash-Next-GSQ-RCO-IQ2_XS-00002-of-00002.gguf
```

## Build

```sh
./run_build900.sh
```

The script builds the `strata900:forky` image, clones Strata into `src/`, applies the patch and compiles. The log is in `build900.log`.

## Run

```sh
./strata900.sh            # one GPU
GPUS=1,0 ./strata900.sh     # two GPUs, layer split
```

The first start creates a Python environment and packs the model. The API is OpenAI-compatible at `http://127.0.0.1:8080/v1`.

| Variable | Default | Meaning |
| --- | --- | --- |
| `MODEL_DIR` | `~/Documents/Strata/Models/IQ2_XS` | Directory with the GGUF shards |
| `MODEL_NAME` | `qwen3.8-flash-next-iq2_xs` | Model name exposed by the API |
| `GPUS` | `0` | card numbers, main last: `0`, `1,0` |
| `HOST` | `127.0.0.1` | Listen address, `0.0.0.0` for all interfaces |
| `PORT` | `8080` | Listen port |
| `API_KEY` | empty | Require `Authorization: Bearer <key>` |
| `HSA_OVERRIDE` | empty | Sets `HSA_OVERRIDE_GFX_VERSION` |
| `LAYER_SPLIT` | `auto` | `auto` or a layer number (needs `GPUS=1,0`) |
| `CONTEXT` | `131072` | Context window in tokens |
| `REASONING` | `medium` | `none`, `low`, `medium` or `high` |
| `PIPELINE` | `0` | `1` adds `--pipeline-windows 2` (needs `GPUS=1,0`) |
| `TRIM` | `0` | `1` adds `--trim-stage-weights` (needs `GPUS=1,0`) |
| `LOOKUP_MAX_T` | `0` on one GPU | Widest prompt-lookup window, `0` to `16`; `0` is off |

Set `API_KEY` whenever the server is reachable from the network.

### Test

```sh
curl -s http://127.0.0.1:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen3.8-flash-next-iq2_xs","messages":[{"role":"user","content":"What is 17*23?"}],"max_tokens":300,"temperature":0}'
```

The expected answer is 391.

`./test900.sh http://HOST:PORT` runs a short and a long request and prints the speed of each. Run it with `GPUS=0` and `GPUS=1,0`.

## Card roles

`GPU_ROLES` (in `.env` or on the command line) picks the cards and overrides the `GPUS` list:

```sh
GPU_ROLES=3=main,2=helper,1=helper,0=off ./run_strata900.sh
```

Exactly one card is `main`; unlisted cards are off. Card numbers are HIP device numbers. Engine order is helpers by number, then main. With three or more cards, a manual `LAYER_SPLIT` lists the first layer of each later card (`16,32`). More than two cards is untested on `gfx900`.

## Layer split

With `GPUS=1,0` the engine places the split by itself (`LAYER_SPLIT=auto`), based on the free VRAM of each card. A number sets the first layer of the second GPU: `LAYER_SPLIT=24` gives 24 layers to each. `strata-900.auto.json` is regenerated on every start.

Two optional modes are off by default:

```sh
GPUS=1,0 PIPELINE=1 ./strata900.sh          # first GPU starts the next window early
GPUS=1,0 PIPELINE=1 TRIM=1 ./strata900.sh   # plus trimmed stage weights
```

Upstream reports about +36% decode for pipelining and +2% more for trimming on two MI50. Neither mode has been tested on `gfx900`, so compare speed and answers with a run without them.

## Repository layout

```text
.
├── docker/Dockerfile            # Debian forky with ROCm packages
├── patches/gfx900-build.patch   # source fixes
├── build900.sh                  # compile step, runs inside the container
├── run_build900.sh              # image, clone, patch, build
├── strata900.sh                 # start the server
├── test900.sh                   # smoke test of a running server
└── src/                         # Strata checkout (created, not committed)
```

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `No compatible code objects found` | The binary was built for another architecture. Rebuild |
| `hipErrorNoDevice`, `Fail allocation host memory` | Seen with HIP 5.7.1 (Debian trixie). Use the forky image |
| One GPU stops after a few tokens or during warm-up, then `non-finite logits` | 12-token lookup windows. Keep `LOOKUP_MAX_T` unset or `0` |
| `unknown target 'strata'` | The CMake option must be `STRATA_HIP_GFX906=ON`, also for `gfx900` |
| `git apply` fails | Upstream changed. Check out the commit the patch was made for |

Server log: `src/strata-900.log`. Container files in `src/` belong to root.

`debian:forky` and upstream Strata both change over time, so a later build may need new fixes.

## Credits and license

Strata is developed by [its authors](https://github.com/Niko1221/Strata) and has its own license. See `LICENSE` for this repository. Please do not report `gfx900` problems upstream as if it were a supported card.

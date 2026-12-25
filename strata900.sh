#!/usr/bin/env bash
# Run Strata on gfx900 (Radeon Instinct MI25, Radeon Pro WX 9100). Experimental.
# Keep this script in the repository root, next to src/ and docker/.
# Run run_build900.sh first, then: ./strata900.sh
# Variables: MODEL_DIR MODEL_NAME GPUS=0|1,0 HOST PORT API_KEY HSA_OVERRIDE
# Two or more GPUs: LAYER_SPLIT=auto|K PIPELINE=1 TRIM=1
# Decode: LOOKUP_MAX_T=0..16 (default: 0 on one GPU)
# Control vector: CVEC_DIR CVEC_NAME CVEC_SCALE CVEC_FROM CVEC_TO

set -euo pipefail

ROOT=$(dirname "$(readlink -f "$0")")
SRC="$ROOT/src"
USER_HOME=$(getent passwd "${SUDO_USER:-$(id -un)}" | cut -d: -f6)

MODEL_DIR=${MODEL_DIR:-$USER_HOME/Documents/Strata/Models/IQ2_XS}
MODEL_NAME=${MODEL_NAME:-qwen3.8-flash-next-iq2_xs}
GPUS=${GPUS:-0}                  # card numbers, main last: 0 or 1,0
# Card roles, e.g. 3=main,2=helper,1=helper,0=off (empty = use GPUS)
GPU_ROLES=${GPU_ROLES:-}
HOST=${HOST:-127.0.0.1}
PORT=${PORT:-8080}
PIPELINE=${PIPELINE:-0}
TRIM=${TRIM:-0}
LAYER_SPLIT=${LAYER_SPLIT:-auto}
# Widest prompt-lookup window in tokens; 0 = off, empty = the default below
LOOKUP_MAX_T=${LOOKUP_MAX_T:-}

# Coder models need their own expert profile (picked by "coder" in MODEL_DIR)
if [[ ${MODEL_DIR,,} == *coder* ]]; then DEF=expert-profile-coder.bin; else DEF=expert-profile.bin; fi
EXPERT_PROFILE=${EXPERT_PROFILE:-$DEF}

REASONING=${REASONING:-medium}
CONTEXT=${CONTEXT:-131072}

# Control vector
# CVEC_DIR is a host directory; CVEC_NAME is only the GGUF filename.
CVEC_DIR=${CVEC_DIR:-$USER_HOME/Documents/Strata/Vectors}
CVEC_NAME=${CVEC_NAME:-}
CVEC=""
VECTOR_MOUNT=()

CVEC_SCALE=${CVEC_SCALE:-1.0}
CVEC_FROM=${CVEC_FROM:-4}
CVEC_TO=${CVEC_TO:-44}

IMAGE=strata900:forky

die() { echo "ERROR: $*" >&2; exit 1; }

command -v docker >/dev/null || die "docker is not installed"
[ -x "$SRC/build-900/strata" ] || die "$SRC/build-900/strata not found, run run_build900.sh first"
[ -e /dev/kfd ] || die "/dev/kfd not found (is the amdgpu driver loaded?)"
[ -d "$MODEL_DIR" ] || die "model directory $MODEL_DIR not found (set MODEL_DIR=...)"

# GPU_ROLES overrides GPUS. Engine order: helpers by number, then main.
if [ -n "$GPU_ROLES" ]; then
    GPU_ROLES=${GPU_ROLES//[[:space:]]/}
    GPU_ROLES=${GPU_ROLES,,}
    main="" helpers=() seen=" "
    IFS=, read -ra PARTS <<< "$GPU_ROLES"
    for part in "${PARTS[@]}"; do
        [[ $part =~ ^(0|[1-9][0-9]?)=(main|helper|off)$ ]] || die "GPU_ROLES: bad entry '$part' (use N=main|helper|off)"
        n=${BASH_REMATCH[1]} role=${BASH_REMATCH[2]}
        [[ $seen != *" $n "* ]] || die "GPU_ROLES: card $n is listed twice"
        seen+="$n "
        case $role in
            main) [ -z "$main" ] || die "GPU_ROLES: only one card can be main"; main=$n ;;
            helper) helpers+=("$n") ;;
        esac
    done
    [ -n "$main" ] || die "GPU_ROLES: one card must be main"
    if [ ${#helpers[@]} -gt 0 ]; then
        mapfile -t helpers < <(printf '%s\n' "${helpers[@]}" | sort -n)
    fi
    ORDER=("${helpers[@]}" "$main")
    GPUS=$(IFS=,; echo "${ORDER[*]}")
    echo ">> GPU roles: $GPU_ROLES (engine order: $GPUS)"
fi

GPUS=${GPUS//[[:space:]]/}
[[ $GPUS =~ ^(0|[1-9][0-9]?)(,(0|[1-9][0-9]?))*$ ]] || die "GPUS must be card numbers, e.g. 0 or 1,0"
IFS=, read -ra CARDS <<< "$GPUS"
[ -z "$(printf '%s\n' "${CARDS[@]}" | sort | uniq -d)" ] || die "GPUS: a card is listed twice"
NGPU=${#CARDS[@]}
[[ $HOST =~ ^[A-Za-z0-9.-]+$ ]] || die "HOST must be an IPv4 address or a host name"
[[ $PIPELINE =~ ^[01]$ && $TRIM =~ ^[01]$ ]] || die "PIPELINE and TRIM must be 0 or 1"

if [ "$PIPELINE$TRIM" != 00 ] && [ "$NGPU" -lt 2 ]; then
    die "PIPELINE and TRIM need at least 2 GPUs"
fi

[[ $LAYER_SPLIT =~ ^(auto|[0-9]+(,[0-9]+)*)$ ]] || die "LAYER_SPLIT must be auto or layer numbers, e.g. 16,32"
# Upstream turns 12-token lookup windows on for one GPU only; they hang on gfx900
[ -z "$LOOKUP_MAX_T" ] && [ "$NGPU" = 1 ] && LOOKUP_MAX_T=0
[[ $LOOKUP_MAX_T =~ ^([0-9]|1[0-6])?$ ]] || die "LOOKUP_MAX_T must be empty or 0..16"

[[ $REASONING =~ ^(none|low|medium|high)$ ]] || die "REASONING must be none, low, medium or high"
[[ $CONTEXT =~ ^[0-9]+$ ]] && [ "$CONTEXT" -ge 4096 ] || die "CONTEXT must be a number of tokens, at least 4096"
[[ $PORT =~ ^[0-9]+$ ]] || die "PORT must be a number"
[[ $MODEL_NAME =~ ^[A-Za-z0-9._-]+$ ]] || die "MODEL_NAME may contain only letters, digits, . _ -"

# Prepare the control vector mount only when a vector filename is configured.
if [ -n "$CVEC_NAME" ]; then
    [[ "$CVEC_NAME" != */* && "$CVEC_NAME" != "." && "$CVEC_NAME" != ".." ]] \
        || die "CVEC_NAME must be a filename, not a path"

    [ -d "$CVEC_DIR" ] || die "vectors directory not found: $CVEC_DIR"

    HOST_CVEC="$CVEC_DIR/$CVEC_NAME"
    [ -f "$HOST_CVEC" ] || die "control vector not found on host: $HOST_CVEC"

    CVEC="/vectors/$CVEC_NAME"
    VECTOR_MOUNT=(-v "$CVEC_DIR":/vectors:ro)

    echo ">> Control vector: $HOST_CVEC"
    echo ">> Control vector scale=$CVEC_SCALE layers=$CVEC_FROM-$CVEC_TO"
fi

if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo ">> Building Docker image $IMAGE"
    docker build -t "$IMAGE" "$ROOT/docker"
fi

ENVS=(
    -e "GPUS=$GPUS"
    -e "GPU_ROLES=$GPU_ROLES"
    -e "HOST=$HOST"
    -e "PORT=$PORT"
    -e "PIPELINE=$PIPELINE"
    -e "TRIM=$TRIM"
    -e "LAYER_SPLIT=$LAYER_SPLIT"
    -e "LOOKUP_MAX_T=$LOOKUP_MAX_T"
    -e "REASONING=$REASONING"
    -e "CONTEXT=$CONTEXT"
    -e "EXPERT_PROFILE=$EXPERT_PROFILE"
    -e "MODEL_NAME=$MODEL_NAME"
    -e "CVEC=$CVEC"
    -e "CVEC_SCALE=$CVEC_SCALE"
    -e "CVEC_FROM=$CVEC_FROM"
    -e "CVEC_TO=$CVEC_TO"
    -e STRATA_SM90_PERF=0
)

[ -n "${HSA_OVERRIDE:-}" ] && ENVS+=(-e "HSA_OVERRIDE_GFX_VERSION=$HSA_OVERRIDE")

if [ -n "${API_KEY:-}" ]; then
    export STRATA_API_KEY=$API_KEY
    ENVS+=(-e STRATA_API_KEY)
elif [ "$HOST" != 127.0.0.1 ] && [ "$HOST" != localhost ]; then
    echo "WARNING: listening on $HOST without API_KEY" >&2
fi

TTY=()
[ -t 0 ] && TTY=(-it)

docker rm -f strata900-run >/dev/null 2>&1 || true

exec docker run --rm --init "${TTY[@]}" --name strata900-run \
    --device=/dev/kfd --device=/dev/dri --group-add video \
    --ipc=host --ulimit memlock=-1 --network host \
    -v "$SRC":/src \
    -v "$MODEL_DIR":/models:ro \
    "${VECTOR_MOUNT[@]}" \
    "${ENVS[@]}" -w /src "$IMAGE" bash -c '
set -euo pipefail

T=terminal
[ -f terminal/serve/server.py ] || T=.

if [ ! -f .venv-900/.ready ]; then
    echo ">> Preparing Python environment"
    python3 -m venv .venv-900
    .venv-900/bin/pip install numpy regex jinja2 psutil
    .venv-900/bin/python -c "import gguf" 2>/dev/null || .venv-900/bin/pip install gguf
    touch .venv-900/.ready
fi

GG=$(find /src /models -type d -path "*gguf-py/gguf" -print -quit 2>/dev/null || true)
if [ -n "$GG" ]; then export STRATA_GGUF_PY=$(dirname "$GG"); fi

mapfile -t SHARDS < <(find -L /models -name "*-00001-of-00002.gguf")

[ ${#SHARDS[@]} -eq 1 ] || {
    echo "ERROR: expected exactly one *-00001-of-00002.gguf in MODEL_DIR, found ${#SHARDS[@]}"
    exit 1
}

S1=${SHARDS[0]}
S2=${S1/-00001-of-/-00002-of-}

[ -f "$S2" ] || {
    echo "ERROR: second shard is missing: $S2"
    exit 1
}

# one pack per GGUF model
export PACK=packs/$(basename "$S1" -00001-of-00002.gguf)

if [ ! -f "$PACK/.done" ]; then
    echo ">> Packing the model (first run only, takes a while)"
    .venv-900/bin/python $T/tools/iq_pack.py --gguf "$S1" --out "$PACK" --experts-bin
    touch "$PACK/.done"
fi

S1="$S1" S2="$S2" T="$T" .venv-900/bin/python - <<PY
import json, os

e = os.environ

args = [
    "--pack", e["PACK"],
    "--native", e["S1"],
    "--ple-gguf", e["S2"],
    "--expert-profile", e["T"] + "/data/" + e["EXPERT_PROFILE"],
    "--expert-cache", "auto",
    "--prefill", "512",
    "--spec", "3",
    "--max-context", e["CONTEXT"],
    "--kv", "int8",
    "--kv-resident", str(min(32768, int(e["CONTEXT"])))
]

cfg = {
    "exe": "build-900/strata",
    "args": args,
    "cwd": ".",
    "tokenizer": e["PACK"] + "/tokenizer",
    "model_name": e["MODEL_NAME"],
    "reasoning_effort": e["REASONING"],
    "log": "strata-900.log",
    "host": e["HOST"],
    "port": int(e["PORT"])
}

with open("/proc/meminfo") as f:
    mem = dict(l.split(":") for l in f)

available = int(mem["MemAvailable"].split()[0]) * 1024

# mmap the experts unless they fit in RAM with 8 GiB to spare
if available < os.path.getsize(e["PACK"] + "/experts.bin") + 8 * 2**30:
    args.append("--mmap-experts")

# Explicitly select HIP backend and GPU devices.
gpus = [int(n) for n in e["GPUS"].split(",")]
ngpu = len(gpus)
cfg.update(backend="hip", gpu=gpus, gpu_order="as_given")

if e["GPU_ROLES"]:
    cfg["gpu_roles"] = dict(p.split("=") for p in e["GPU_ROLES"].split(","))

if ngpu > 1:
    args += ["--layer-split", e["LAYER_SPLIT"]]

    if e["PIPELINE"] == "1":
        args += ["--pipeline-windows", "2"]

    if e["TRIM"] == "1":
        args.append("--trim-stage-weights")

# Prompt-lookup window limit (empty: the engine decides)
if e["LOOKUP_MAX_T"]:
    args += ["--lookup-max-t", e["LOOKUP_MAX_T"]]

# Control vector (optional)
cvec = e.get("CVEC", "")

if cvec:
    if os.path.isfile(cvec):
        scale = e.get("CVEC_SCALE", "1.0")
        layer_from = e.get("CVEC_FROM", "4")
        layer_to = e.get("CVEC_TO", "44")

        args += [
            "--control-vector-scaled", f"{cvec}:{scale}",
            "--control-vector-layer-range", layer_from, layer_to,
            "--cvec-mode", "project",
            "--cvec-dir", "per-layer"
        ]

        print(
            f">> Control vector: {cvec} "
            f"(scale={scale}, layers={layer_from}-{layer_to})"
        )
    else:
        raise SystemExit(f"ERROR: control vector not found: {cvec}")

with open("strata-900.auto.json", "w") as f:
    json.dump(cfg, f, indent=2)
PY

echo ">> Server: http://$HOST:$PORT"
exec .venv-900/bin/python $T/serve/server.py --engine strata --config strata-900.auto.json --host "$HOST" --port "$PORT"
'

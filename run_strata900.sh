#!/usr/bin/env bash
# Launcher for strata900.sh. Edit the values below, then run: ./run_strata900.sh
# A variable set on the command line wins: GPUS=0 PORT=9000 ./run_strata900.sh
set -euo pipefail

DIR=$(dirname "$(readlink -f "$0")")

# Load .env defaults (variables already set on the command line are kept)
if [ -f "$DIR/.env" ]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
        [[ "$line" != *=* ]] && continue
        key="${line%%=*}"
        [[ -v "$key" ]] && continue
        eval "export $line"
    done < "$DIR/.env"
fi

# Model
## IQ2_XS (file: Qwen3.8-Flash-Next-GSQ-RCO-IQ2_XS-***.gguf)
#MODEL_DIR=${MODEL_DIR:-$HOME/Documents/Strata/Models/IQ2_XS}
#MODEL_NAME=${MODEL_NAME:-qwen3.8-flash-next-iq2_xs}

## Coder IQ1_M (file: Qwen3.8-Flash-Next-GSQ-RCO-IQ1_M-***.gguf)
MODEL_DIR=${MODEL_DIR:-$HOME/Documents/Strata/Models/IQ1_M}
MODEL_NAME=${MODEL_NAME:-qwen3.8-flash-next-iq1_m}

EXPERT_PROFILE=${EXPERT_PROFILE:-}  # Expert profile file (binary)
REASONING=${REASONING:-medium}      # thinking level: none, low, medium, high
CONTEXT=${CONTEXT:-131072}          # context window in tokens: 131072 = 128K

# GPUs and extra modes
GPUS=${GPUS:-1,0}                   # card numbers, main last
PIPELINE=${PIPELINE:-1}             # 1 = --pipeline-windows 2 (2 GPUs only)
TRIM=${TRIM:-1}                     # 1 = --trim-stage-weights (2 GPUs only)

# Network
HOST=${HOST:-127.0.0.1}             # 0.0.0.0 = all interfaces
PORT=${PORT:-8080}
API_KEY=${API_KEY:-}                # empty = no key

# Advanced
HSA_OVERRIDE=${HSA_OVERRIDE:-}      # normally empty
LAYER_SPLIT=${LAYER_SPLIT:-auto}    # auto, or a layer number (24 = 50/50)

LOOKUP_MAX_T=${LOOKUP_MAX_T:-}      # empty = automatic (0 on one GPU), 0 = off

# Control vector
# Host directory containing vector files
CVEC_DIR=${CVEC_DIR:-$HOME/Documents/Strata/Vectors}

# GGUF vector filename, empty = off
CVEC_NAME=${CVEC_NAME:-}

CVEC_SCALE=${CVEC_SCALE:-1.0}
CVEC_FROM=${CVEC_FROM:-4}
CVEC_TO=${CVEC_TO:-44}

GPU_ROLES=${GPU_ROLES:-}            # e.g. 3=main,2=helper,1=helper,0=off; overrides GPUS

# The extra modes need two or more GPUs
if [ -n "$GPU_ROLES" ]; then
    NGPU=$(tr ',' '\n' <<< "${GPU_ROLES,,}" | grep -cE '=[[:space:]]*(main|helper)' || true)
else
    NGPU=$(tr ',' '\n' <<< "$GPUS" | grep -c . || true)
fi

if [ "$NGPU" = 1 ]; then
    PIPELINE=0
    TRIM=0
fi

export MODEL_DIR MODEL_NAME EXPERT_PROFILE
export GPUS GPU_ROLES PIPELINE TRIM
export REASONING CONTEXT LAYER_SPLIT HSA_OVERRIDE
export HOST PORT API_KEY LOOKUP_MAX_T
export CVEC_DIR CVEC_NAME CVEC_SCALE CVEC_FROM CVEC_TO

echo ">> GPUS=$GPUS PIPELINE=$PIPELINE TRIM=$TRIM LAYER_SPLIT=$LAYER_SPLIT HOST=$HOST PORT=$PORT"
echo ">> MODEL_DIR=$MODEL_DIR"
echo ">> EXPERT_PROFILE=$EXPERT_PROFILE"

if [ -n "$CVEC_NAME" ]; then
    echo ">> CVEC_DIR=$CVEC_DIR"
    echo ">> CVEC_NAME=$CVEC_NAME SCALE=$CVEC_SCALE LAYERS=$CVEC_FROM-$CVEC_TO"
else
    echo ">> Control vector: disabled"
fi

exec "$DIR/strata900.sh" "$@"

#!/usr/bin/env bash
# Ask which models to download, then download them one by one.
# Downloaded models are detected and skipped; checksums can be verified.
# Variables: BASE_DIR (default ~/Documents/Strata/Models)
set -euo pipefail

BASE_DIR=${BASE_DIR:-$HOME/Documents/Strata/Models}
REPO=ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-GGUF
CODER_REPO=ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-Coder-GGUF

# name | repository | folder in the repository | local dir | size in GB (both shards)
MODELS=(
    "Coder_IQ1_M|$CODER_REPO|IQ1_M|$BASE_DIR/Coder_IQ1_M|58.4"
    "IQ2_XS|$REPO|IQ2_XS|$BASE_DIR|68.0"
    "IQ3_XXS|$REPO|IQ3_XXS|$BASE_DIR|75.8"
    "IQ3_S|$REPO|IQ3_S|$BASE_DIR|83.6"
)

die() { echo "ERROR: $*" >&2; exit 1; }

confirm() {
    local answer
    read -r -p "$1 [y/N] " answer || die "no input"
    [[ ${answer,,} == y || ${answer,,} == yes ]]
}

# Install pipx and the hf tool if they are missing
ensure_hf() {
    PATH="$PATH:$HOME/.local/bin"
    if command -v hf >/dev/null; then
        echo "hf: found"
        return
    fi
    echo "hf: not found"
    if ! command -v pipx >/dev/null; then
        confirm "Install pipx (sudo apt install pipx)?" || die "pipx is required"
        sudo apt-get update
        sudo apt-get install -y pipx
    fi
    confirm "Install huggingface_hub with pipx?" || die "hf is required"
    pipx install --force huggingface_hub
    # for future terminals; this script already has ~/.local/bin in PATH
    pipx ensurepath
    hash -r
    command -v hf >/dev/null || die "hf is still not available, check: pipx list"
}

ensure_hf

mkdir -p "$BASE_DIR"
free_gb() { df -B1 --output=avail "$BASE_DIR" | tail -1 | awk '{printf "%.1f", $1 / 1e9}'; }

echo "Target directory: $BASE_DIR (free: $(free_gb) GB)"
echo

# number of finished shards of a model in the given directory (0..2)
shards() {
    local n=0 f
    for f in "$1"/*-0000[12]-of-00002.gguf; do
        if [ -s "$f" ]; then n=$((n + 1)); fi
    done
    echo "$n"
}

# Show what is already on disk and offer a checksum verification
declare -A PRESENT=()
echo "Status:"
for m in "${MODELS[@]}"; do
    IFS='|' read -r name repo folder dir size <<<"$m"
    case $(shards "$dir/$folder") in
        2) state="downloaded"; PRESENT["$repo|$dir"]=1 ;;
        1) state="incomplete (1 of 2 shards)" ;;
        *) state="not downloaded" ;;
    esac
    printf '  %-12s %s\n' "$name" "$state"
done
echo

if [ ${#PRESENT[@]} -gt 0 ] && confirm "Verify checksums of downloaded models (reads all files, slow)?"; then
    for key in "${!PRESENT[@]}"; do
        IFS='|' read -r repo dir <<<"$key"
        echo "=== Verifying $dir ==="
        hf cache verify "$repo" --local-dir "$dir" ||
            echo "WARNING: verification failed, see above. Delete the bad file and download it again."
    done
    echo
fi

SELECTED=()
TOTAL=0
for m in "${MODELS[@]}"; do
    IFS='|' read -r name repo folder dir size <<<"$m"
    if [ "$(shards "$dir/$folder")" = 2 ]; then
        confirm "$name is already downloaded. Check for updates?" || continue
        SELECTED+=("$m")
    elif confirm "Download $name ($size GB)?"; then
        SELECTED+=("$m")
        TOTAL=$(awk -v a="$TOTAL" -v b="$size" 'BEGIN {printf "%.1f", a + b}')
    fi
done

[ ${#SELECTED[@]} -gt 0 ] || { echo "Nothing selected."; exit 0; }

echo
echo "New downloads: $TOTAL GB, free: $(free_gb) GB"
if awk -v t="$TOTAL" -v f="$(free_gb)" 'BEGIN {exit !(t > f)}'; then
    echo "WARNING: there may not be enough space (files already downloaded are not counted)."
fi
confirm "Start?" || exit 0

FAILED=()
for m in "${SELECTED[@]}"; do
    IFS='|' read -r name repo folder dir size <<<"$m"
    echo
    echo "=== $name -> $dir ==="
    if ! hf download "$repo" --include "$folder/*" --local-dir "$dir"; then
        FAILED+=("$name")
    fi
done

echo
if [ ${#FAILED[@]} -gt 0 ]; then
    die "failed: ${FAILED[*]} (run the script again to resume)"
fi
echo "Done."
#!/usr/bin/env bash
# List AMD GPUs with the numbers HIP (and Strata) use, and suggest GPU_ROLES.
# Reads sysfs only: no ROCm, no Docker, no root.
set -euo pipefail
shopt -s nullglob
SYS=${SYS:-/sys}

prop() { awk -v k="$2" '$1==k{print $2}' "$1"; }

nodes=("$SYS"/class/kfd/kfd/topology/nodes/*)
[ ${#nodes[@]} -gt 0 ] || { echo "ERROR: no KFD topology (is amdgpu loaded?)" >&2; exit 1; }

idx=0 good=() mon=() off=()
printf '%-4s %-13s %-7s %-7s %-10s %-8s %s\n' NUM PCI GFX VRAM RENDER DISPLAY NAME
# node order (numeric) is the HIP device order; CPU nodes have simd_count 0
while read -r node; do
    p="$node/properties"
    [ -r "$p" ] || { echo "WARNING: cannot read $p, numbers may be wrong" >&2; continue; }
    [ "$(prop "$p" simd_count)" -gt 0 ] 2>/dev/null || continue
    v=$(prop "$p" gfx_target_version)
    gfx=$(printf 'gfx%d%x%x' $((v / 10000)) $((v / 100 % 100)) $((v % 100)))
    loc=$(prop "$p" location_id)
    pci=$(printf '%04x:%02x:%02x.%x' "$(prop "$p" domain)" $((loc >> 8)) $(((loc >> 3) & 31)) $((loc & 7)))
    minor=$(prop "$p" drm_render_minor)
    dev="$SYS/class/drm/renderD$minor/device"
    vram="?"
    [ -r "$dev/mem_info_vram_total" ] && vram="$(( ($(cat "$dev/mem_info_vram_total") + 536870912) / 1073741824 ))G"
    display=no
    for s in "$dev"/drm/card*/card*-*/status; do
        [ "$(cat "$s")" = connected ] && display=YES
    done
    name=""
    command -v lspci >/dev/null && name=$(lspci -s "$pci" 2>/dev/null | sed 's/^[^ ]* [^:]*: //')
    printf '%-4s %-13s %-7s %-7s %-10s %-8s %s\n' "$idx" "$pci" "$gfx" "$vram" "renderD$minor" "$display" "$name"
    if [ "$gfx" != gfx900 ]; then off+=("$idx")
    elif [ "$display" = YES ]; then mon+=("$idx")
    else good+=("$idx"); fi
    idx=$((idx + 1))
done < <(printf '%s\n' "${nodes[@]}" | sort -V)

# a gfx900 card with a monitor is used only when there is no other
if [ ${#good[@]} -eq 0 ]; then good=("${mon[@]}"); else off+=("${mon[@]}"); fi
[ ${#good[@]} -gt 0 ] || { echo "No gfx900 card found." >&2; exit 1; }

roles="${good[-1]}=main"
for ((i = ${#good[@]} - 2; i >= 0; i--)); do roles+=",${good[i]}=helper"; done
for i in "${off[@]}"; do roles+=",$i=off"; done
echo
echo "Suggested for .env:"
echo "GPU_ROLES=$roles"


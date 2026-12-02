
#!/usr/bin/env bash
# Detect the installed NVIDIA GPU, match its per-GPU ROM directory,
# edit a ROM, then normalize it into the final Vix loader payload.
# Run as the normal user; no root privileges are needed.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

printf '\n========================================\n'
printf '       NVIDIA VBIOS RUNNER - BUILD\n'
printf '========================================\n'

EDITOR_DIR="$(expand_path "$EDITOR_DIR")"
EDITOR_NVBios="$(expand_path "$EDITOR_NVBios")"

[[ -d "$EDITOR_DIR" ]] || fail "Vix Editor project directory does not exist: $EDITOR_DIR"
[[ -x "$EDITOR_NVBios" ]] || fail "Vix Editor CLI is missing or not executable: $EDITOR_NVBios"

prompt_directory ROM_ROOT "ROM library root" "$(expand_path "$DEFAULT_ROM_ROOT")"

# Detect the installed GPU and offer the best matching system folder.
select_gpu_system_directory SYSTEM_ROOT "$ROM_ROOT"

SYSTEM_ROOT="$(realpath -e -- "$SYSTEM_ROOT")"
ROM_ROOT_CANON="$(realpath -e -- "$ROM_ROOT")"

case "$SYSTEM_ROOT" in
    "$ROM_ROOT_CANON"/*) ;;
    *) fail "Selected system folder is not inside the ROM library root." ;;
esac

printf '\n===== ACTIVE GPU WORKSPACE =====\n'
printf 'System/GPU directory: %s\n' "$SYSTEM_ROOT"
printf 'ROM search scope:     %s\n' "$SYSTEM_ROOT"

select_file_from_tree ORIGINAL_ROM "$SYSTEM_ROOT" "Available ROMs for the selected GPU"

[[ -s "$ORIGINAL_ROM" ]] || fail "Selected source ROM does not exist or is empty: $ORIGINAL_ROM"

ORIGINAL_ROM_CANON="$(realpath -e -- "$ORIGINAL_ROM")"

case "$ORIGINAL_ROM_CANON" in
    "$SYSTEM_ROOT"/*) ;;
    *) fail "The source ROM must remain inside the selected GPU directory: $SYSTEM_ROOT" ;;
esac

# Choose output directory.
default_output_dir="$SYSTEM_ROOT/vbios/modded"

printf '\nDefault output directory: %s\n' "$default_output_dir"
read -r -p "Output directory [$default_output_dir]: " output_answer

output_answer="${output_answer:-$default_output_dir}"
output_answer="$(expand_path "$output_answer")"
OUTPUT_ROM_DIR_CANON="$(realpath -m -- "$output_answer")"

case "$OUTPUT_ROM_DIR_CANON" in
    "$SYSTEM_ROOT"/*) ;;
    *) fail "Output directory must remain inside the selected GPU directory: $SYSTEM_ROOT" ;;
esac

source_name="$(basename -- "$ORIGINAL_ROM")"
source_stem="${source_name%.*}"
source_ext=".${source_name##*.}"

[[ "$source_name" == *.* ]] || source_ext=".bin"

# Inspect the original source ROM.
inspect_report="$(mktemp)"
trap 'rm -f "$inspect_report"' EXIT

printf '\n===== SOURCE ROM INSPECTION =====\n'

if ! "$EDITOR_NVBios" inspect "$ORIGINAL_ROM" | tee "$inspect_report"; then
    fail "Vix Editor could not inspect the selected source ROM."
fi

printf '\nThe selected ROM will be edited and then normalized.\n'
printf 'Normalization will be the final ROM-processing operation.\n'

# Only the explicit runtime power-limit field is eligible for this opt-in.
# The inspection output may be JSON (field objects with key/current) or
# human-readable text (runtime_power_limit_unlock: 0).
RUNTIME_POWER_LIMIT_VALUE="$(
python3 - "$inspect_report" <<'PYDETECT'
import json
import re
import sys
from pathlib import Path

content = Path(sys.argv[1]).read_text(errors="replace")

def find_field(obj):
    if isinstance(obj, dict):
        if obj.get("key") == "runtime_power_limit_unlock" and "current" in obj:
            return obj["current"]

        if "runtime_power_limit_unlock" in obj:
            value = obj["runtime_power_limit_unlock"]
            if isinstance(value, (int, float, str)):
                return value

        for value in obj.values():
            found = find_field(value)
            if found is not None:
                return found

    elif isinstance(obj, list):
        for value in obj:
            found = find_field(value)
            if found is not None:
                return found

    return None

value = None

try:
    value = find_field(json.loads(content))
except (json.JSONDecodeError, TypeError):
    pass

if value is None:
    # Strictly match this one field; do not infer from other power-limit fields.
    match = re.search(
        r"(?im)^\s*[\"\']?runtime_power_limit_unlock[\"\']?\s*[:=]\s*([01])(?:\.0+)?\s*(?:[,}]|$)",
        content,
    )

    if match:
        value = match.group(1)

if value in (0, 0.0, "0", "0.0"):
    print("0")
elif value in (1, 1.0, "1", "1.0"):
    print("1")
else:
    print("unknown")
PYDETECT
)"

UNLOCK_POWER_LIMIT=false

case "$RUNTIME_POWER_LIMIT_VALUE" in
    0)
        printf '\nDetected runtime_power_limit_unlock = 0 in the source ROM.\n'

        if confirm_action "Enable runtime power-limit control by setting runtime_power_limit_unlock to 1? (No = Skip)"; then
            UNLOCK_POWER_LIMIT=true
        else
            printf 'Skipping runtime power-limit unlock; source value will be preserved.\n'
        fi
        ;;

    1)
        printf '\nruntime_power_limit_unlock is already 1; leaving it unchanged (no prompt).\n'
        ;;

    *)
        printf '\nruntime_power_limit_unlock was not found or its value could not be read; leaving it unchanged.\n'
        ;;
esac

# Requested memory offset.
prompt_value MEMORY_OFFSET_MIN_MHZ \
    "Requested memory_offset_min_mhz (MHz)" \
    "$DEFAULT_MEMORY_OFFSET_MIN_MHZ"

# Optional feature tags in the output filename.
power_suffix=""

if [[ "$UNLOCK_POWER_LIMIT" == true ]]; then
    if confirm_action "Append -pwr-limit-unlock to the output ROM filename?"; then
        power_suffix="-pwr-limit-unlock"
    fi
fi

memory_suffix=""

if confirm_action "Append a memory-offset tag (-mem-offset-<value>MHz) to the output ROM filename?"; then
    memory_tag="$MEMORY_OFFSET_MIN_MHZ"
    memory_tag="${memory_tag//-/neg}"
    memory_tag="${memory_tag//+/}"
    memory_tag="${memory_tag//./p}"
    memory_tag="$(printf '%s' "$memory_tag" | tr -cd '[:alnum:]_')"

    [[ -n "$memory_tag" ]] || fail "Could not create a safe memory-offset filename tag."

    memory_suffix="-mem-offset-${memory_tag}MHz"
fi

# Build suggested output name.
default_output_stem="$source_stem"

for suffix in "$power_suffix" "$memory_suffix"; do
    [[ -n "$suffix" ]] || continue

    if [[ "${default_output_stem,,}" != *"${suffix,,}"* ]]; then
        default_output_stem+="$suffix"
    fi
done

default_output_name="${default_output_stem}${source_ext}"

prompt_value OUTPUT_ROM_NAME \
    "Output ROM filename (edit the suggested name if desired)" \
    "$default_output_name"

[[ "$OUTPUT_ROM_NAME" != */* ]] || fail "Enter a filename only; choose its directory in the previous prompt."
[[ "$OUTPUT_ROM_NAME" != "." && "$OUTPUT_ROM_NAME" != ".." ]] || fail "Invalid output ROM filename."

output_rom_stem="${OUTPUT_ROM_NAME%.*}"

[[ -n "$output_rom_stem" ]] || fail "Could not derive output directory name from ROM filename."

OUTPUT_ROM_DIR="$OUTPUT_ROM_DIR_CANON/$output_rom_stem"

# Intermediate edited ROM.
EDITED_ROM="$OUTPUT_ROM_DIR/$OUTPUT_ROM_NAME"

# Final normalized Turing loader payload.
MODIFIED_ROM="$OUTPUT_ROM_DIR/${output_rom_stem}-loader.bin"

# Create output parent directory.
if [[ ! -d "$OUTPUT_ROM_DIR_CANON" ]]; then
    if confirm_action "Create output parent directory $OUTPUT_ROM_DIR_CANON?"; then
        mkdir -p -- "$OUTPUT_ROM_DIR_CANON"
    else
        fail "Output parent directory was not created."
    fi
fi

# Create output directory.
if [[ ! -d "$OUTPUT_ROM_DIR" ]]; then
    if confirm_action "Create ROM output directory $OUTPUT_ROM_DIR?"; then
        mkdir -p -- "$OUTPUT_ROM_DIR"
    else
        fail "ROM output directory was not created."
    fi
fi

[[ "$ORIGINAL_ROM_CANON" != "$EDITED_ROM" ]] \
    || fail "Input and intermediate output ROM paths must be different."

# Check intermediate output overwrite.
if [[ -e "$EDITED_ROM" ]]; then
    confirm_action "Edited ROM already exists. Overwrite $EDITED_ROM?" \
        || fail "Build cancelled; existing edited ROM was preserved."
fi

# Check normalized output overwrite.
if [[ -e "$MODIFIED_ROM" ]]; then
    confirm_action "Normalized loader payload already exists. Overwrite $MODIFIED_ROM?" \
        || fail "Build cancelled; existing normalized payload was preserved."
fi

printf '\n===== BUILD CONFIGURATION =====\n'

printf 'Editor project:       %s\n' "$EDITOR_DIR"
printf 'Editor CLI:           %s\n' "$EDITOR_NVBios"
printf 'GPU workspace:        %s\n' "$SYSTEM_ROOT"
printf 'Source ROM:           %s\n' "$ORIGINAL_ROM"
printf 'Edited intermediate:  %s\n' "$EDITED_ROM"
printf 'Final normalized:     %s\n' "$MODIFIED_ROM"
printf 'Normalize ROM:        true\n'
printf 'Power-limit setting:  %s\n' \
    "runtime_power_limit_unlock=$RUNTIME_POWER_LIMIT_VALUE (enable: $UNLOCK_POWER_LIMIT)"
printf 'Memory offset:        %s MHz\n\n' "$MEMORY_OFFSET_MIN_MHZ"

confirm_action "Proceed with VBIOS edit and normalization?" \
    || fail "Build cancelled by user."

# ============================================================
# STEP 1: EDIT THE ORIGINAL ROM
# ============================================================

printf '\n===== EDIT SOURCE ROM =====\n'

edit_args=(edit "$ORIGINAL_ROM" "$EDITED_ROM")

if [[ "$UNLOCK_POWER_LIMIT" == true ]]; then
    edit_args+=(--set "runtime_power_limit_unlock=1")
fi

edit_args+=(--set "memory_offset_min_mhz=$MEMORY_OFFSET_MIN_MHZ")

"$EDITOR_NVBios" "${edit_args[@]}"

[[ -s "$EDITED_ROM" ]] || fail "The editor did not produce a non-empty edited ROM."

# Verify the edited ROM before normalization.
printf '\n===== VERIFY EDITED ROM BEFORE NORMALIZATION =====\n'

"$EDITOR_NVBios" inspect "$EDITED_ROM"

# ============================================================
# STEP 2: NORMALIZE THE EDITED ROM
# This is the final ROM-processing operation.
# ============================================================

printf '\n===== NORMALIZE EDITED ROM =====\n'

printf 'Input ROM:       %s\n' "$EDITED_ROM"
printf 'Output payload:  %s\n\n' "$MODIFIED_ROM"

"$EDITOR_NVBios" normalize "$EDITED_ROM" "$MODIFIED_ROM"

[[ -s "$MODIFIED_ROM" ]] \
    || fail "Normalization did not produce a non-empty loader payload."

# ============================================================
# NORMALIZATION IS COMPLETE.
# Do not edit, patch, rewrite, or normalize the payload again.
# Only read-only hashing and optional installation follow.
# ============================================================

printf '\n===== FINAL NORMALIZED PAYLOAD =====\n'
printf '%s\n' "$MODIFIED_ROM"

printf '\n===== SHA-256 =====\n'
sha256sum "$ORIGINAL_ROM" "$EDITED_ROM" "$MODIFIED_ROM"

printf '\nBuild complete.\n'
printf 'Edited intermediate ROM:\n  %s\n' "$EDITED_ROM"
printf '\nFinal normalized loader payload:\n  %s\n' "$MODIFIED_ROM"

printf '\nThe normalized payload is the final output.\n'
printf 'No further ROM processing will be performed.\n'

# ============================================================
# STEP 3: OPTIONAL INSTALLATION
# Pass the normalized .bin payload, not the intermediate .rom.
# ============================================================

if confirm_action "Run install.sh now using this newly normalized payload?"; then
    "$SCRIPT_DIR/install.sh" "$MODIFIED_ROM"
else
    printf '\nSkipping installation.\n'
    printf 'You can run install.sh later and select:\n  %s\n' "$MODIFIED_ROM"
fi

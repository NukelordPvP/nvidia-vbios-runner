#!/usr/bin/env bash
# Interactively edit and inspect a source VBIOS ROM.
# Run as the normal user; no root privileges are needed.

set -Eeuo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

printf '\n========================================\n'
printf '       NVIDIA VBIOS RUNNER - BUILD\n'
printf '========================================\n'

prompt_directory EDITOR_DIR "Vix Editor project directory" "$(expand_path "$DEFAULT_EDITOR_DIR")"
prompt_file_path EDITOR_NVBios "Vix Editor CLI executable" "$EDITOR_DIR/nvbios"
[[ -x "$EDITOR_NVBios" ]] || fail "Editor CLI is missing or not executable: $EDITOR_NVBios"

prompt_directory ROM_ROOT "ROM search root (subdirectories are searched)" "$(expand_path "$DEFAULT_ROM_ROOT")"
select_file_from_tree ORIGINAL_ROM "$ROM_ROOT" "Available source ROMs"

default_output_dir="$(dirname -- "$ORIGINAL_ROM")"
prompt_directory OUTPUT_ROM_DIR "Output directory for modified ROM" "$default_output_dir" create

source_name="$(basename -- "$ORIGINAL_ROM")"
if [[ "$source_name" == *.* ]]; then
    source_stem="${source_name%.*}"
    source_ext=".${source_name##*.}"
else
    source_stem="$source_name"
    source_ext=".bin"
fi
default_output_name="${source_stem}-modified${source_ext}"
prompt_value OUTPUT_ROM_NAME "Output ROM filename" "$default_output_name"
[[ "$OUTPUT_ROM_NAME" != */* ]] || fail "Enter a filename only; choose its directory in the previous prompt."
MODIFIED_ROM="$OUTPUT_ROM_DIR/$OUTPUT_ROM_NAME"
[[ "$ORIGINAL_ROM" != "$MODIFIED_ROM" ]] || fail "Input and output ROM paths must be different."
if [[ -e "$MODIFIED_ROM" ]]; then
    confirm_action "Output already exists. Overwrite $MODIFIED_ROM?" || fail "Build cancelled; existing output was preserved."
fi

prompt_value MEMORY_OFFSET_MIN_MHZ "Requested memory_offset_min_mhz (MHz)" "$DEFAULT_MEMORY_OFFSET_MIN_MHZ"

printf '\n===== BUILD CONFIGURATION =====\n'
printf 'Editor project: %s\nEditor CLI:     %s\nSource ROM:     %s\nOutput ROM:     %s\nMemory offset:  %s MHz\n\n' \
    "$EDITOR_DIR" "$EDITOR_NVBios" "$ORIGINAL_ROM" "$MODIFIED_ROM" "$MEMORY_OFFSET_MIN_MHZ"

confirm_action "Proceed with VBIOS edit?" || fail "Build cancelled by user."

"$EDITOR_NVBios" edit \
    "$ORIGINAL_ROM" \
    "$MODIFIED_ROM" \
    --set "memory_offset_min_mhz=$MEMORY_OFFSET_MIN_MHZ"

[[ -s "$MODIFIED_ROM" ]] || fail "The editor did not produce a non-empty output ROM."

printf '\n===== VERIFY MODIFIED ROM =====\n'
"$EDITOR_NVBios" inspect "$MODIFIED_ROM"

printf '\n===== SHA-256 =====\n'
sha256sum "$ORIGINAL_ROM" "$MODIFIED_ROM"

printf '\nBuild complete. Modified ROM:\n%s\n' "$MODIFIED_ROM"
printf 'When running install.sh, select this ROM as the loader input.\n'

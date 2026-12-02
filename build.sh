#!/usr/bin/env bash
# Build the modified RTX 2070 Max-Q VBIOS payload using the separate Vix Editor.
# Run as the normal user; root is not required for offline ROM editing.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

[[ -d "$EDITOR_DIR" ]] || fail "Vix Editor directory not found: $EDITOR_DIR"
[[ -x "$EDITOR_NVBios" ]] || fail "Editor CLI is missing or not executable: $EDITOR_NVBios"
[[ -f "$ORIGINAL_ROM" ]] || fail "Original ROM not found: $ORIGINAL_ROM"
[[ "$ORIGINAL_ROM" != "$MODIFIED_ROM" ]] || fail "Input and output ROM paths must be different."

printf '\n===== NVIDIA VBIOS RUNNER: BUILD =====\n'
printf 'Runner:        %s\n' "$RUNNER_DIR"
printf 'Vix Editor:    %s\n' "$EDITOR_DIR"
printf 'Editor CLI:    %s\n' "$EDITOR_NVBios"
printf 'Input ROM:     %s\n' "$ORIGINAL_ROM"
printf 'Output ROM:    %s\n' "$MODIFIED_ROM"
printf 'Memory floor:  %s MHz\n\n' "$MEMORY_OFFSET_MIN_MHZ"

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
printf 'Next: run ./install.sh from this repository.\n'

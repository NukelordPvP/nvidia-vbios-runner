#!/usr/bin/env bash
# Interactively prepare, enroll, and reconcile a Vix Loader profile.
# Run as the normal user; privileged operations are invoked through sudo.

set -Eeuo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

command -v sudo >/dev/null 2>&1 || fail "sudo is required."
command -v bootctl >/dev/null 2>&1 || fail "bootctl is required."

printf '\n========================================\n'
printf '      NVIDIA VBIOS RUNNER - INSTALL\n'
printf '========================================\n'

prompt_directory LOADER_DIR "Vix Loader project directory" "$(expand_path "$DEFAULT_LOADER_DIR")"
prompt_file_path LOADER_NVBios "Vix Loader CLI executable" "$LOADER_DIR/nvbios"
[[ -x "$LOADER_NVBios" ]] || fail "Loader CLI is missing or not executable: $LOADER_NVBios"

prompt_directory ROM_ROOT "ROM search root (subdirectories are searched)" "$(expand_path "$DEFAULT_ROM_ROOT")"
select_file_from_tree MODIFIED_ROM "$ROM_ROOT" "Select the modified ROM to install"

prompt_directory DRIVER_SOURCE "NVIDIA driver source directory" "$DEFAULT_DRIVER_SOURCE"
prompt_directory ESP "EFI system partition mount directory" "$DEFAULT_ESP"

default_output_dir="$LOADER_DIR/$(basename -- "$MODIFIED_ROM")-profile"
prompt_directory OUTPUT_DIR "Output directory for generated loader profile and files" "$default_output_dir" create
prompt_file_path PROFILE "Profile JSON path" "$OUTPUT_DIR/profile.json"

prompt_value DEVICE "GPU PCI device address" "$DEFAULT_DEVICE"
prompt_value BOOT_BACKEND "Boot backend" "$DEFAULT_BOOT_BACKEND"
prompt_value INITRAMFS "Initramfs generator" "$DEFAULT_INITRAMFS"
prompt_value USERSPACE "Userspace package manager" "pacman"
prompt_value KERNEL "Kernel version to reconcile" "$(uname -r)"

[[ -s "$MODIFIED_ROM" ]] || fail "Selected ROM does not exist or is empty: $MODIFIED_ROM"
[[ -d "$DRIVER_SOURCE" ]] || fail "Driver source directory does not exist: $DRIVER_SOURCE"
[[ -d "$ESP" ]] || fail "EFI mount directory does not exist: $ESP"

printf '\n===== INSTALL CONFIGURATION =====\n'
printf 'Loader project: %s\nLoader CLI:     %s\nSelected ROM:   %s\nDriver source:  %s\nESP:            %s\nOutput dir:     %s\nProfile:        %s\nGPU device:     %s\nBoot backend:   %s\nInitramfs:      %s\nUserspace:      %s\nKernel:         %s\n\n' \
    "$LOADER_DIR" "$LOADER_NVBios" "$MODIFIED_ROM" "$DRIVER_SOURCE" "$ESP" \
    "$OUTPUT_DIR" "$PROFILE" "$DEVICE" "$BOOT_BACKEND" "$INITRAMFS" "$USERSPACE" "$KERNEL"

confirm_action "Proceed with loader preparation, enrollment, and reconciliation?" || fail "Installation cancelled by user."

get_vbios_entry_ids() {
    sudo bootctl list --no-pager | awk '
        /^[[:space:]]*id:/ {
            id = $2
            if (id ~ /^vbios-[^[:space:]]*\.conf$/) print id
        }
    ' | sort -u
}

mapfile -t PREVIOUS_VBIOS_ENTRIES < <(get_vbios_entry_ids)

sudo "$LOADER_NVBios" system prepare \
    --device "$DEVICE" \
    "$MODIFIED_ROM" \
    --driver-source "$DRIVER_SOURCE" \
    --userspace "$USERSPACE" \
    --boot-backend "$BOOT_BACKEND" \
    --initramfs "$INITRAMFS" \
    --esp "$ESP" \
    --output "$OUTPUT_DIR"

[[ -s "$PROFILE" ]] || fail "Prepared profile was not created: $PROFILE"

sudo "$LOADER_NVBios" system enroll --profile "$PROFILE"
sudo "$LOADER_NVBios" system reconcile --kernel "$KERNEL" --select-default

printf '\n===== LOADER STATUS =====\n'
sudo "$LOADER_NVBios" system status
printf '\n===== SYSTEMD-BOOT ENTRIES =====\n'
sudo bootctl list --no-pager
printf '\n===== DEFAULT BOOT ENTRY =====\n'
sudo bootctl status --no-pager

mapfile -t CURRENT_VBIOS_ENTRIES < <(get_vbios_entry_ids)
NEW_VBIOS_ENTRIES=()
OLD_VBIOS_ENTRIES=()

for current_id in "${CURRENT_VBIOS_ENTRIES[@]}"; do
    was_present=false
    for previous_id in "${PREVIOUS_VBIOS_ENTRIES[@]}"; do
        [[ "$current_id" == "$previous_id" ]] && was_present=true && break
    done
    [[ "$was_present" == false ]] && NEW_VBIOS_ENTRIES+=("$current_id")
done

if ((${#NEW_VBIOS_ENTRIES[@]})); then
    for previous_id in "${PREVIOUS_VBIOS_ENTRIES[@]}"; do
        still_present=false
        for current_id in "${CURRENT_VBIOS_ENTRIES[@]}"; do
            [[ "$previous_id" == "$current_id" ]] && still_present=true && break
        done
        [[ "$still_present" == true ]] && OLD_VBIOS_ENTRIES+=("$previous_id")
    done
fi

if ((${#NEW_VBIOS_ENTRIES[@]} == 0)); then
    printf '\nNo new unique VBIOS boot entry detected; skipping old-entry cleanup.\n'
elif ((${#OLD_VBIOS_ENTRIES[@]} == 0)); then
    printf '\nNo previous VBIOS entry detected for cleanup.\n'
else
    printf '\n===== PREVIOUS VBIOS ENTRY CLEANUP =====\n'
    printf 'New entries:\n'; printf '  %s\n' "${NEW_VBIOS_ENTRIES[@]}"
    printf 'Previous entries still present:\n'; printf '  %s\n' "${OLD_VBIOS_ENTRIES[@]}"
    if ((${#OLD_VBIOS_ENTRIES[@]} == 1)); then
        OLD_ENTRY_ID="${OLD_VBIOS_ENTRIES[0]}"
        if confirm_action "Delete previous VBIOS entry '$OLD_ENTRY_ID'?"; then
            sudo bootctl remove "$OLD_ENTRY_ID"
            printf 'Removed: %s\n' "$OLD_ENTRY_ID"
        else
            printf 'Keeping: %s\n' "$OLD_ENTRY_ID"
        fi
    else
        printf '\nEnter an exact old entry ID, ALL to delete all listed old VBIOS entries, or Enter to keep them.\n'
        read -r -p 'Selection: ' DELETE_SELECTION
        if [[ "$DELETE_SELECTION" == "ALL" || "$DELETE_SELECTION" == "all" ]]; then
            for OLD_ENTRY_ID in "${OLD_VBIOS_ENTRIES[@]}"; do
                sudo bootctl remove "$OLD_ENTRY_ID"
                printf 'Removed: %s\n' "$OLD_ENTRY_ID"
            done
        elif [[ -n "$DELETE_SELECTION" ]]; then
            found=false
            for OLD_ENTRY_ID in "${OLD_VBIOS_ENTRIES[@]}"; do
                [[ "$DELETE_SELECTION" == "$OLD_ENTRY_ID" ]] && found=true && break
            done
            [[ "$found" == true ]] || fail "Selection is not one of the detected old VBIOS entries: $DELETE_SELECTION"
            sudo bootctl remove "$DELETE_SELECTION"
            printf 'Removed: %s\n' "$DELETE_SELECTION"
        else
            printf 'Keeping all previous VBIOS entries.\n'
        fi
    fi
fi

printf '\n===== FINAL SYSTEMD-BOOT ENTRIES =====\n'
sudo bootctl list --no-pager
printf '\nInstall/reconciliation commands completed.\n'
printf 'Verify the generated override, normal OS entry, and fallback entry before rebooting.\n'
printf 'After reboot: uname -r; nvidia-smi; sudo dmesg | grep -iE "vbios_override|GSP|RmInitAdapter"\n'
printf 'Inspect offsets: nvidia-settings -q GPUPerfModes\n'
printf '               nvidia-settings -q GPUMemoryTransferRateOffsetAllPerformanceLevels\n'

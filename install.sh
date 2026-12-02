#!/usr/bin/env bash
# Prepare and enroll the modified VBIOS loader profile using the separate Vix Loader.
# Run as the normal user; privileged operations are invoked through sudo.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

command -v sudo >/dev/null 2>&1 || fail "sudo is required."
command -v bootctl >/dev/null 2>&1 || fail "bootctl is required."
[[ -d "$LOADER_DIR" ]] || fail "Vix Loader directory not found: $LOADER_DIR"
[[ -x "$LOADER_NVBios" ]] || fail "Loader CLI is missing or not executable: $LOADER_NVBios"
[[ -s "$MODIFIED_ROM" ]] || fail "Modified ROM not found or empty: $MODIFIED_ROM (run ./build.sh first)"
[[ -d "$DRIVER_SOURCE" ]] || fail "NVIDIA driver source directory not found: $DRIVER_SOURCE"
[[ -d "$ESP" ]] || fail "EFI system partition mount point not found: $ESP"

KERNEL="$(uname -r)"

# Return IDs for generated NVIDIA VBIOS systemd-boot entries only.
get_vbios_entry_ids() {
    sudo bootctl list --no-pager | awk '
        /^[[:space:]]*id:/ {
            id = $2
            if (id ~ /^vbios-[^[:space:]]*\.conf$/) print id
        }
    ' | sort -u
}

# Snapshot existing entries before preparing/enrolling the new generation.
mapfile -t PREVIOUS_VBIOS_ENTRIES < <(get_vbios_entry_ids)

printf '\n===== NVIDIA VBIOS RUNNER: INSTALL =====\n'
printf 'Runner:        %s\n' "$RUNNER_DIR"
printf 'Vix Loader:    %s\n' "$LOADER_DIR"
printf 'Loader CLI:    %s\n' "$LOADER_NVBios"
printf 'Device:        %s\n' "$DEVICE"
printf 'Driver source: %s\n' "$DRIVER_SOURCE"
printf 'Kernel:        %s\n' "$KERNEL"
printf 'Modified ROM:  %s\n' "$MODIFIED_ROM"
printf 'Output:        %s\n\n' "$OUTPUT_DIR"

sudo "$LOADER_NVBios" system prepare \
    --device "$DEVICE" \
    "$MODIFIED_ROM" \
    --driver-source "$DRIVER_SOURCE" \
    --userspace pacman \
    --boot-backend "$BOOT_BACKEND" \
    --initramfs "$INITRAMFS" \
    --esp "$ESP" \
    --output "$OUTPUT_DIR"

[[ -s "$PROFILE" ]] || fail "Prepared profile was not created: $PROFILE"

sudo "$LOADER_NVBios" system enroll --profile "$PROFILE"

sudo "$LOADER_NVBios" system reconcile \
    --kernel "$KERNEL" \
    --select-default

printf '\n===== LOADER STATUS =====\n'
sudo "$LOADER_NVBios" system status

printf '\n===== SYSTEMD-BOOT ENTRIES =====\n'
sudo bootctl list --no-pager

printf '\n===== DEFAULT BOOT ENTRY =====\n'
sudo bootctl status --no-pager

# Offer cleanup only after the new profile has been reconciled and entries
# have been displayed. Only consider old vbios-*.conf entries that still
# exist and are not part of the newly-created entry set.
mapfile -t CURRENT_VBIOS_ENTRIES < <(get_vbios_entry_ids)
NEW_VBIOS_ENTRIES=()
OLD_VBIOS_ENTRIES=()

for current_id in "${CURRENT_VBIOS_ENTRIES[@]}"; do
    was_present=false
    for previous_id in "${PREVIOUS_VBIOS_ENTRIES[@]}"; do
        if [[ "$current_id" == "$previous_id" ]]; then
            was_present=true
            break
        fi
    done
    if [[ "$was_present" == false ]]; then
        NEW_VBIOS_ENTRIES+=("$current_id")
    fi
done

if ((${#NEW_VBIOS_ENTRIES[@]} > 0)); then
    for previous_id in "${PREVIOUS_VBIOS_ENTRIES[@]}"; do
        still_present=false
        for current_id in "${CURRENT_VBIOS_ENTRIES[@]}"; do
            if [[ "$previous_id" == "$current_id" ]]; then
                still_present=true
                break
            fi
        done
        if [[ "$still_present" == true ]]; then
            OLD_VBIOS_ENTRIES+=("$previous_id")
        fi
    done
fi

if ((${#NEW_VBIOS_ENTRIES[@]} == 0)); then
    printf '\nNo new unique VBIOS boot entry was detected.\n'
    printf 'Skipping old-entry cleanup to avoid removing an entry that may have been reused.\n'
elif ((${#OLD_VBIOS_ENTRIES[@]} == 0)); then
    printf '\nNo previous VBIOS boot entry was detected for cleanup.\n'
else
    printf '\n===== PREVIOUS VBIOS ENTRY CLEANUP =====\n'
    printf 'New VBIOS entry/entries detected:\n'
    printf '  %s\n' "${NEW_VBIOS_ENTRIES[@]}"
    printf '\nPrevious VBIOS entry/entries still present:\n'
    printf '  %s\n' "${OLD_VBIOS_ENTRIES[@]}"

    if ((${#OLD_VBIOS_ENTRIES[@]} == 1)); then
        OLD_ENTRY_ID="${OLD_VBIOS_ENTRIES[0]}"
        read -r -p "Delete the previous VBIOS entry '$OLD_ENTRY_ID'? [y/N]: " DELETE_OLD
        case "$DELETE_OLD" in
            y|Y|yes|YES)
                sudo bootctl remove "$OLD_ENTRY_ID"
                printf 'Removed previous entry: %s\n' "$OLD_ENTRY_ID"
                ;;
            *)
                printf 'Keeping previous entry: %s\n' "$OLD_ENTRY_ID"
                ;;
        esac
    else
        printf '\nEnter the exact old entry ID to delete, '
        printf 'ALL to delete all listed old VBIOS entries, or press Enter to keep them.\n'
        read -r -p 'Selection: ' DELETE_SELECTION
        if [[ "$DELETE_SELECTION" == "ALL" || "$DELETE_SELECTION" == "all" ]]; then
            for OLD_ENTRY_ID in "${OLD_VBIOS_ENTRIES[@]}"; do
                sudo bootctl remove "$OLD_ENTRY_ID"
                printf 'Removed previous entry: %s\n' "$OLD_ENTRY_ID"
            done
        elif [[ -n "$DELETE_SELECTION" ]]; then
            found=false
            for OLD_ENTRY_ID in "${OLD_VBIOS_ENTRIES[@]}"; do
                if [[ "$DELETE_SELECTION" == "$OLD_ENTRY_ID" ]]; then
                    found=true
                    break
                fi
            done
            [[ "$found" == true ]] || fail "Selection is not one of the detected old VBIOS entries: $DELETE_SELECTION"
            sudo bootctl remove "$DELETE_SELECTION"
            printf 'Removed previous entry: %s\n' "$DELETE_SELECTION"
        else
            printf 'Keeping all previous VBIOS entries.\n'
        fi
    fi
fi

printf '\n===== FINAL SYSTEMD-BOOT ENTRIES =====\n'
sudo bootctl list --no-pager

printf '\nInstall/reconciliation commands completed.\n'
printf 'Do not reboot until the generated override, normal EndeavourOS entry, and fallback entry are verified.\n'
printf 'After reboot, verify: uname -r; nvidia-smi; sudo dmesg | grep -iE "vbios_override|GSP|RmInitAdapter"\n'
printf 'Inspect offsets: nvidia-settings -q GPUPerfModes\n'
printf '               nvidia-settings -q GPUMemoryTransferRateOffsetAllPerformanceLevels\n'

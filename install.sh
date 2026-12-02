
#!/usr/bin/env bash
# Interactively prepare, enroll, and reconcile a Vix Loader profile.
# Expects a normalized Vix loader payload (*-loader.bin).
# Run as the normal user; privileged operations are invoked through sudo.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

# ============================================================
# INITIAL VALIDATION
# ============================================================

command -v sudo >/dev/null 2>&1 || fail "sudo is required."
command -v bootctl >/dev/null 2>&1 || fail "bootctl is required."

[[ "$EUID" -ne 0 ]] \
    || fail "Do not run install.sh as root. Run it as your normal user."

INSTALL_USER="$(id -un)"
INSTALL_GROUP="$(id -gn)"

printf '\n========================================\n'
printf '      NVIDIA VBIOS RUNNER - INSTALL\n'
printf '========================================\n'

LOADER_DIR="$(expand_path "$LOADER_DIR")"
LOADER_NVBios="$(expand_path "$LOADER_NVBios")"

[[ -d "$LOADER_DIR" ]] \
    || fail "Vix Loader project directory does not exist: $LOADER_DIR"

[[ -x "$LOADER_NVBios" ]] \
    || fail "Vix Loader CLI is missing or not executable: $LOADER_NVBios"

# ============================================================
# SELECT NORMALIZED LOADER PAYLOAD
# ============================================================

if (($# > 1)); then
    fail "Usage: $0 [path-to-normalized-loader-payload]"
fi

if (($# == 1)); then
    MODIFIED_ROM="$(expand_path "$1")"

    [[ -s "$MODIFIED_ROM" ]] \
        || fail "Passed normalized loader payload does not exist or is empty: $MODIFIED_ROM"

    [[ "${MODIFIED_ROM,,}" == *-loader.bin ]] \
        || fail "Expected a normalized Vix loader payload ending in -loader.bin: $MODIFIED_ROM"

    printf '\nUsing the normalized loader payload produced by build.sh:\n  %s\n' "$MODIFIED_ROM"

else
    prompt_directory ROM_ROOT \
        "ROM search root (subdirectories are searched)" \
        "$(expand_path "$DEFAULT_ROM_ROOT")"

    mapfile -t MODDED_CANDIDATES < <(
        find -L "$ROM_ROOT" -type f -path '*/vbios/modded/*' \
            -iname '*-loader.bin' -print 2>/dev/null | sort
    )

    if (("${#MODDED_CANDIDATES[@]}")); then
        printf '\nFound normalized loader payloads under vbios/modded:\n'

        for i in "${!MODDED_CANDIDATES[@]}"; do
            printf '  %2d) %s\n' "$((i + 1))" "${MODDED_CANDIDATES[$i]}"
        done

        printf '   0) Search the entire ROM library / enter a different path\n'
        read -r -p 'Select a normalized loader payload by number: ' choice

        [[ "$choice" =~ ^[0-9]+$ ]] || fail "Please enter a number."

        if (( choice >= 1 && choice <= ${#MODDED_CANDIDATES[@]} )); then
            MODIFIED_ROM="${MODDED_CANDIDATES[$((choice - 1))]}"
        elif (( choice == 0 )); then
            select_file_from_tree MODIFIED_ROM "$ROM_ROOT" \
                "Select the normalized Vix loader payload to install"
        else
            fail "Selection is out of range."
        fi
    else
        printf '\nNo normalized loader payloads were found under vbios/modded.\n'
        select_file_from_tree MODIFIED_ROM "$ROM_ROOT" \
            "Select the normalized Vix loader payload to install"
    fi

    [[ "${MODIFIED_ROM,,}" == *-loader.bin ]] \
        || fail "Selected file is not a normalized Vix loader payload ending in -loader.bin: $MODIFIED_ROM"
fi

[[ -s "$MODIFIED_ROM" ]] \
    || fail "Normalized loader payload does not exist or is empty: $MODIFIED_ROM"

# ============================================================
# COLLECT INSTALLATION CONFIGURATION
# ============================================================

prompt_directory DRIVER_SOURCE \
    "NVIDIA driver source directory" \
    "$DEFAULT_DRIVER_SOURCE"

prompt_directory ESP \
    "EFI system partition mount directory" \
    "$DEFAULT_ESP"

payload_name="$(basename -- "$MODIFIED_ROM")"
payload_stem="${payload_name%.*}"

default_output_dir="$LOADER_DIR/${payload_stem}-profile"

# The Loader creates this directory itself.
# Do not pre-create it.
prompt_value OUTPUT_DIR \
    "Output directory for generated loader profile and files" \
    "$default_output_dir"

OUTPUT_DIR="$(expand_path "$OUTPUT_DIR")"
PROFILE="$OUTPUT_DIR/profile.json"

[[ ! -e "$OUTPUT_DIR" ]] \
    || fail "Output directory already exists. Choose a new, nonexistent directory: $OUTPUT_DIR"

OUTPUT_PARENT="$(dirname -- "$OUTPUT_DIR")"

[[ -d "$OUTPUT_PARENT" ]] \
    || fail "Output parent directory does not exist: $OUTPUT_PARENT"

[[ -w "$OUTPUT_PARENT" ]] \
    || fail "You do not have write permission for the output parent directory: $OUTPUT_PARENT"

prompt_value DEVICE "GPU PCI device address" "$DEFAULT_DEVICE"
prompt_value BOOT_BACKEND "Boot backend" "$DEFAULT_BOOT_BACKEND"
prompt_value INITRAMFS "Initramfs generator" "$DEFAULT_INITRAMFS"
prompt_value USERSPACE "Userspace package manager" "pacman"
prompt_value KERNEL "Kernel version to reconcile" "$(uname -r)"

# ============================================================
# VALIDATE INPUTS
# ============================================================

[[ -s "$MODIFIED_ROM" ]] \
    || fail "Normalized loader payload does not exist or is empty: $MODIFIED_ROM"

[[ -d "$DRIVER_SOURCE" ]] \
    || fail "Driver source directory does not exist: $DRIVER_SOURCE"

[[ -d "$ESP" ]] \
    || fail "EFI mount directory does not exist: $ESP"

# ============================================================
# DISPLAY CONFIGURATION
# ============================================================

printf '\n===== INSTALL CONFIGURATION =====\n'

printf 'Install user:         %s\n' "$INSTALL_USER"
printf 'Install group:        %s\n' "$INSTALL_GROUP"
printf 'Loader project:       %s\n' "$LOADER_DIR"
printf 'Loader CLI:           %s\n' "$LOADER_NVBios"
printf 'Normalized payload:   %s\n' "$MODIFIED_ROM"
printf 'Driver source:        %s\n' "$DRIVER_SOURCE"
printf 'ESP:                  %s\n' "$ESP"
printf 'Output dir:           %s\n' "$OUTPUT_DIR"
printf 'Profile:              %s\n' "$PROFILE"
printf 'GPU device:           %s\n' "$DEVICE"
printf 'Boot backend:         %s\n' "$BOOT_BACKEND"
printf 'Initramfs:            %s\n' "$INITRAMFS"
printf 'Userspace:            %s\n' "$USERSPACE"
printf 'Kernel:               %s\n\n' "$KERNEL"

confirm_action "Proceed with loader preparation, enrollment, and reconciliation?" \
    || fail "Installation cancelled by user."

# ============================================================
# SYSTEMD-BOOT ENTRY HELPERS
# ============================================================

get_vbios_entry_ids() {
    sudo bootctl list --no-pager | awk '
        /^[[:space:]]*id:/ {
            id = $2
            if (id ~ /^vbios-[^[:space:]]*\.conf$/) print id
        }
    ' | sort -u
}

mapfile -t PREVIOUS_VBIOS_ENTRIES < <(get_vbios_entry_ids)

# ============================================================
# STEP 1: PREPARE LOADER PROFILE
# ============================================================

printf '\n===== PREPARE VIX LOADER =====\n'
printf 'Production preparation requires root privileges.\n'
printf 'Generated files will be transferred to %s afterward.\n\n' "$INSTALL_USER"

if sudo "$LOADER_NVBios" system prepare \
    --device "$DEVICE" \
    "$MODIFIED_ROM" \
    --driver-source "$DRIVER_SOURCE" \
    --userspace "$USERSPACE" \
    --boot-backend "$BOOT_BACKEND" \
    --initramfs "$INITRAMFS" \
    --esp "$ESP" \
    --output "$OUTPUT_DIR"; then

    printf '\nVix Loader preparation command completed.\n'

else
    PREPARE_STATUS=$?

    if [[ -d "$OUTPUT_DIR" ]]; then
        printf '\nPreparation failed. Recovering output ownership...\n'
        sudo chown -R -- "$INSTALL_USER:$INSTALL_GROUP" "$OUTPUT_DIR" || true
    fi

    fail "Vix Loader preparation failed with exit code $PREPARE_STATUS."
fi

# ============================================================
# STEP 1B: RESTORE OUTPUT OWNERSHIP
# ============================================================

printf '\n===== RESTORE OUTPUT OWNERSHIP =====\n'

[[ -d "$OUTPUT_DIR" ]] \
    || fail "Vix Loader did not create the requested output directory: $OUTPUT_DIR"

sudo chown -R -- "$INSTALL_USER:$INSTALL_GROUP" "$OUTPUT_DIR"

# ============================================================
# VERIFY PREPARED PROFILE
# ============================================================

[[ -s "$PROFILE" ]] \
    || fail "Prepared profile was not created at the expected path: $PROFILE"

PROFILE_OWNER="$(stat -c '%U' "$PROFILE")"
OUTPUT_OWNER="$(stat -c '%U' "$OUTPUT_DIR")"

[[ "$PROFILE_OWNER" == "$INSTALL_USER" ]] \
    || fail "Profile ownership verification failed: expected $INSTALL_USER, found $PROFILE_OWNER"

[[ "$OUTPUT_OWNER" == "$INSTALL_USER" ]] \
    || fail "Output directory ownership verification failed: expected $INSTALL_USER, found $OUTPUT_OWNER"

printf '\n===== PREPARED PROFILE VERIFIED =====\n'
printf 'Profile: %s\n' "$PROFILE"
printf 'Owner:   %s\n' "$PROFILE_OWNER"
printf 'Output:  %s\n' "$OUTPUT_DIR"
printf 'Owner:   %s\n' "$OUTPUT_OWNER"

# ============================================================
# STEP 2: ENROLL PROFILE
# ============================================================

printf '\n===== ENROLL VIX LOADER PROFILE =====\n'

sudo "$LOADER_NVBios" system enroll --profile "$PROFILE"

# ============================================================
# STEP 3: RECONCILE KERNEL
# ============================================================

printf '\n===== RECONCILE KERNEL =====\n'

sudo "$LOADER_NVBios" system reconcile \
    --kernel "$KERNEL" \
    --select-default

# ============================================================
# STEP 4: VERIFY LOADER STATUS
# ============================================================

printf '\n===== LOADER STATUS =====\n'
sudo "$LOADER_NVBios" system status

printf '\n===== SYSTEMD-BOOT ENTRIES =====\n'
sudo bootctl list --no-pager

printf '\n===== DEFAULT BOOT ENTRY =====\n'
sudo bootctl status --no-pager

# ============================================================
# STEP 5: DETECT NEW VBIOS ENTRIES
# ============================================================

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

    [[ "$was_present" == false ]] && NEW_VBIOS_ENTRIES+=("$current_id")
done

if (("${#NEW_VBIOS_ENTRIES[@]}")); then
    for previous_id in "${PREVIOUS_VBIOS_ENTRIES[@]}"; do
        still_present=false

        for current_id in "${CURRENT_VBIOS_ENTRIES[@]}"; do
            if [[ "$previous_id" == "$current_id" ]]; then
                still_present=true
                break
            fi
        done

        [[ "$still_present" == true ]] && OLD_VBIOS_ENTRIES+=("$previous_id")
    done
fi

# ============================================================
# STEP 6: OPTIONAL OLD ENTRY CLEANUP
# ============================================================

if (("${#NEW_VBIOS_ENTRIES[@]}" == 0)); then
    printf '\nNo new unique VBIOS boot entry detected; skipping old-entry cleanup.\n'

elif (("${#OLD_VBIOS_ENTRIES[@]}" == 0)); then
    printf '\nNo previous VBIOS entry detected for cleanup.\n'

else
    printf '\n===== PREVIOUS VBIOS ENTRY CLEANUP =====\n'

    printf 'New entries:\n'
    printf '  %s\n' "${NEW_VBIOS_ENTRIES[@]}"

    printf '\nPrevious entries still present:\n'
    printf '  %s\n' "${OLD_VBIOS_ENTRIES[@]}"

    if (("${#OLD_VBIOS_ENTRIES[@]}" == 1)); then
        OLD_ENTRY_ID="${OLD_VBIOS_ENTRIES[0]}"

        if confirm_action "Delete previous VBIOS entry '$OLD_ENTRY_ID'?"; then
            sudo bootctl unlink "$OLD_ENTRY_ID"
            printf 'Unlinked: %s\n' "$OLD_ENTRY_ID"
        else
            printf 'Keeping: %s\n' "$OLD_ENTRY_ID"
        fi

    else
        printf '\nEnter an exact old entry ID, ALL to delete all listed old VBIOS entries, or Enter to keep them.\n'

        read -r -p 'Selection: ' DELETE_SELECTION

        if [[ "$DELETE_SELECTION" == "ALL" || "$DELETE_SELECTION" == "all" ]]; then
            for OLD_ENTRY_ID in "${OLD_VBIOS_ENTRIES[@]}"; do
                sudo bootctl unlink "$OLD_ENTRY_ID"
                printf 'Unlinked: %s\n' "$OLD_ENTRY_ID"
            done

        elif [[ -n "$DELETE_SELECTION" ]]; then
            found=false

            for OLD_ENTRY_ID in "${OLD_VBIOS_ENTRIES[@]}"; do
                if [[ "$DELETE_SELECTION" == "$OLD_ENTRY_ID" ]]; then
                    found=true
                    break
                fi
            done

            [[ "$found" == true ]] \
                || fail "Selection is not one of the detected old VBIOS entries: $DELETE_SELECTION"

            sudo bootctl unlink "$DELETE_SELECTION"
            printf 'Unlinked: %s\n' "$DELETE_SELECTION"

        else
            printf 'Keeping all previous VBIOS entries.\n'
        fi
    fi
fi

# ============================================================
# STEP 7: FINAL BOOT ENTRY VERIFICATION
# ============================================================

printf '\n===== FINAL SYSTEMD-BOOT ENTRIES =====\n'
sudo bootctl list --no-pager

printf '\n===== FINAL BOOT STATUS =====\n'
sudo bootctl status --no-pager

printf '\nInstall/reconciliation commands completed.\n'
printf 'Verify the generated override, normal OS entry, and fallback entry before rebooting.\n'

printf '\nAfter reboot:\n'
printf '  uname -r\n'
printf '  nvidia-smi\n'
printf '  sudo dmesg | grep -iE "vbios_override|GSP|RmInitAdapter"\n'

printf '\nInspect offsets:\n'
printf '  nvidia-settings -q GPUPerfModes\n'
printf '  nvidia-settings -q GPUMemoryTransferRateOffsetAllPerformanceLevels\n'

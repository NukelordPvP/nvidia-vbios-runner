#!/usr/bin/env bash
# Shared configuration for nvidia-vbios-runner.
# Paths beginning with ~, ~/ or ~username/ are expanded automatically.

# Resolve this repository regardless of the caller's working directory.
RUNNER_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# Expand shell-style home-directory prefixes in a path stored in a variable.
# Bash does not perform tilde expansion after ordinary variable assignment.
expand_path() {
    local path="${1-}"
    local username=""
    local user_home=""

    case "$path" in
        '~')
            path="${HOME:?HOME is not set}"
            ;;
        '~/'*)
            path="${HOME:?HOME is not set}/${path:2}"
            ;;
        '~'*)
            username="${path#~}"
            username="${username%%/*}"
            if [[ -z "$username" ]]; then
                path="${HOME:?HOME is not set}${path:1}"
            else
                user_home="$(getent passwd "$username" | cut -d: -f6)"
                if [[ -z "$user_home" ]]; then
                    printf 'ERROR: Cannot expand home directory in path: %s\n' "$path" >&2
                    return 1
                fi
                path="${user_home}${path#~$username}"
            fi
            ;;
    esac

    printf '%s\n' "$path"
}

# Parent directory containing the separate Vix Editor and Vix Loader projects.
NVIDIA_AUTOMATION_DIR="$(expand_path "${NVIDIA_AUTOMATION_DIR:-~/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia}")"

# External tool project locations.
EDITOR_DIR="$(expand_path "${EDITOR_DIR:-$NVIDIA_AUTOMATION_DIR/nvidia-vbios-vix-editor}")"
LOADER_DIR="$(expand_path "${LOADER_DIR:-$NVIDIA_AUTOMATION_DIR/nvidia-linux-vbios-vix-loader}")"

# Executable paths inside the external projects.
EDITOR_NVBios="$(expand_path "${EDITOR_NVBios:-$EDITOR_DIR/nvbios}")"
LOADER_NVBios="$(expand_path "${LOADER_NVBios:-$LOADER_DIR/nvbios}")"

# ROM input/output locations.
# ORIGINAL_ROM may point anywhere under ROM_DIR. If it is not explicitly set,
# search ROM_DIR recursively for ORIGINAL_ROM_FILENAME. This allows organizing
# ROMs in folders such as originals/, normalize-and-power-unlock/, etc.
ROM_DIR="$(expand_path "${ROM_DIR:-~/VBIOS/rom/gpu-z/1}")"
ORIGINAL_ROM_FILENAME="${ORIGINAL_ROM_FILENAME:-TU106-loader-e0end-power-unlock.bin}"

if [[ -n "${ORIGINAL_ROM:-}" ]]; then
    ORIGINAL_ROM="$(expand_path "$ORIGINAL_ROM")"
else
    ORIGINAL_ROM="$ROM_DIR/$ORIGINAL_ROM_FILENAME"
    if [[ ! -f "$ORIGINAL_ROM" && -d "$ROM_DIR" ]]; then
        mapfile -t _ROM_MATCHES < <(find "$ROM_DIR" -type f -name "$ORIGINAL_ROM_FILENAME" -print 2>/dev/null | sort)
        if ((${#_ROM_MATCHES[@]} == 1)); then
            ORIGINAL_ROM="${_ROM_MATCHES[0]}"
        elif ((${#_ROM_MATCHES[@]} > 1)); then
            printf 'ERROR: Found multiple files named %s under %s. Set ORIGINAL_ROM in common.sh to choose one:\n' \
                "$ORIGINAL_ROM_FILENAME" "$ROM_DIR" >&2
            printf '  %s\n' "${_ROM_MATCHES[@]}" >&2
            return 1 2>/dev/null || exit 1
        fi
    fi
fi

# By default, write the modified ROM beside its source, preserving any ROM
# subfolder structure. Set MODIFIED_ROM to place the output elsewhere.
if [[ -n "${MODIFIED_ROM:-}" ]]; then
    MODIFIED_ROM="$(expand_path "$MODIFIED_ROM")"
else
    _ROM_EXTENSION="${ORIGINAL_ROM##*.}"
    _ROM_STEM="${ORIGINAL_ROM%.*}"
    MODIFIED_ROM="${_ROM_STEM}-modified.${_ROM_EXTENSION}"
fi

# VBIOS edit configuration.
MEMORY_OFFSET_MIN_MHZ="${MEMORY_OFFSET_MIN_MHZ:--4000}"

# Loader/system configuration.
DEVICE="${DEVICE:-0000:01:00.0}"
DRIVER_SOURCE="$(expand_path "${DRIVER_SOURCE:-/usr/src/nvidia-620.73.04}")"
BOOT_BACKEND="${BOOT_BACKEND:-systemd-boot}"
INITRAMFS="${INITRAMFS:-dracut}"
ESP="$(expand_path "${ESP:-/efi}")"
OUTPUT_DIR_NAME="${OUTPUT_DIR_NAME:-TU106-loader-e0end-power-unlock-modified}"
OUTPUT_DIR="$(expand_path "${OUTPUT_DIR:-$LOADER_DIR/$OUTPUT_DIR_NAME}")"
PROFILE="$(expand_path "${PROFILE:-$OUTPUT_DIR/profile.json}")"

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

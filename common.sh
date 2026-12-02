#!/usr/bin/env bash
# Shared interactive helpers for nvidia-vbios-runner.
# Defaults are suggestions only; users can enter their own paths at runtime.

set -Eeuo pipefail

RUNNER_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

expand_path() {
    local path="${1-}" username="" user_home=""
    case "$path" in
        '~') path="${HOME:?HOME is not set}" ;;
        '~/'*) path="${HOME:?HOME is not set}/${path:2}" ;;
        '~'*)
            username="${path#~}"
            username="${username%%/*}"
            if [[ -z "$username" ]]; then
                path="${HOME:?HOME is not set}${path:1}"
            else
                user_home="$(getent passwd "$username" | cut -d: -f6)"
                [[ -n "$user_home" ]] || {
                    printf 'ERROR: Cannot expand home directory in path: %s\n' "$path" >&2
                    return 1
                }
                path="${user_home}${path#~$username}"
            fi
            ;;
    esac
    printf '%s\n' "$path"
}

fail() {
    printf '\nERROR: %s\n' "$*" >&2
    exit 1
}

prompt_value() {
    local __result_var="$1" prompt="$2" default="${3-}" answer=""
    if [[ -n "$default" ]]; then
        read -r -p "$prompt [$default]: " answer
        answer="${answer:-$default}"
    else
        read -r -p "$prompt: " answer
    fi
    [[ -n "$answer" ]] || fail "A value is required for: $prompt"
    printf -v "$__result_var" '%s' "$answer"
}

prompt_directory() {
    local __result_var="$1" prompt="$2" default="$3" mode="${4:-existing}"
    local answer expanded
    prompt_value answer "$prompt" "$default"
    expanded="$(expand_path "$answer")"
    if [[ "$mode" == "existing" ]]; then
        [[ -d "$expanded" ]] || fail "Directory does not exist: $expanded"
    elif [[ "$mode" == "create" ]]; then
        if [[ ! -d "$expanded" ]]; then
            printf 'Directory does not exist: %s\n' "$expanded"
            read -r -p "Create this directory? [y/N]: " create_answer
            case "$create_answer" in
                y|Y|yes|YES) mkdir -p -- "$expanded" ;;
                *) fail "Output directory was not created." ;;
            esac
        fi
    else
        fail "Unknown directory prompt mode: $mode"
    fi
    printf -v "$__result_var" '%s' "$expanded"
}

prompt_file_path() {
    local __result_var="$1" prompt="$2" default="$3"
    local answer expanded
    prompt_value answer "$prompt" "$default"
    expanded="$(expand_path "$answer")"
    printf -v "$__result_var" '%s' "$expanded"
}

select_file_from_tree() {
    # Usage: select_file_from_tree RESULT_VAR SEARCH_ROOT DESCRIPTION
    # Lists candidate ROM files recursively and requires an explicit selection.
    local __result_var="$1" search_root="$2" description="$3"
    local -a candidates=()
    local choice custom_path expanded i
    mapfile -t candidates < <(
        find "$search_root" -type f \( \
            -iname '*.rom' -o -iname '*.bin' -o -iname '*.vbi' \
        \) -print 2>/dev/null | sort
    )

    printf '\n%s\n' "$description"
    printf 'Search directory: %s\n' "$search_root"

    if ((${#candidates[@]})); then
        for i in "${!candidates[@]}"; do
            printf '  %2d) %s\n' "$((i + 1))" "${candidates[$i]}"
        done
        printf '   0) Enter a different file path\n'
        read -r -p 'Select a file by number: ' choice
        [[ "$choice" =~ ^[0-9]+$ ]] || fail "Please enter a number."
        if (( choice >= 1 && choice <= ${#candidates[@]} )); then
            printf -v "$__result_var" '%s' "${candidates[$((choice - 1))]}"
            return 0
        elif (( choice != 0 )); then
            fail "Selection is out of range."
        fi
    else
        printf 'No ROM files were found in this directory.\n'
        read -r -p 'Press Enter to enter a file path, or Ctrl+C to cancel: ' _
    fi

    read -r -p 'Enter the full source file path: ' custom_path
    [[ -n "$custom_path" ]] || fail "No source file was selected."
    expanded="$(expand_path "$custom_path")"
    [[ -s "$expanded" ]] || fail "File does not exist or is empty: $expanded"
    printf -v "$__result_var" '%s' "$expanded"
}

confirm_action() {
    local prompt="$1" answer
    read -r -p "$prompt [y/N]: " answer
    case "$answer" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

# Suggested locations for the user's existing working copies.
DEFAULT_AUTOMATION_DIR="~/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia"
DEFAULT_EDITOR_DIR="$DEFAULT_AUTOMATION_DIR/nvidia-vbios-vix-editor"
DEFAULT_LOADER_DIR="$DEFAULT_AUTOMATION_DIR/nvidia-linux-vbios-vix-loader"
DEFAULT_ROM_ROOT="~/VBIOS/rom/gpu-z/1"

# Shared hardware/system defaults. They are all prompted before use.
DEFAULT_DEVICE="0000:01:00.0"
DEFAULT_DRIVER_SOURCE="/usr/src/nvidia-620.73.04"
DEFAULT_BOOT_BACKEND="systemd-boot"
DEFAULT_INITRAMFS="dracut"
DEFAULT_ESP="/efi"
DEFAULT_MEMORY_OFFSET_MIN_MHZ="-4000"

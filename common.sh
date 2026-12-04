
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
    local __result_var="$1" prompt="$2" default="${3-}"
    local __prompt_value_answer=""

    if [[ -n "$default" ]]; then
        read -r -p "$prompt [$default]: " __prompt_value_answer
        __prompt_value_answer="${__prompt_value_answer:-$default}"
    else
        read -r -p "$prompt: " __prompt_value_answer
    fi

    [[ -n "$__prompt_value_answer" ]] ||
        fail "A value is required for: $prompt"

    printf -v "$__result_var" '%s' "$__prompt_value_answer"
}

prompt_directory() {
    local __result_var="$1" prompt="$2" default="$3" mode="${4:-existing}"
    local answer expanded create_answer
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

detect_nvidia_gpus() {
    # Output: one CSV record per NVIDIA GPU: index,name,pci.bus_id,uuid
    if command -v nvidia-smi >/dev/null 2>&1; then
        local nvidia_smi_output=""

        if nvidia_smi_output="$(nvidia-smi --query-gpu=index,name,pci.bus_id,uuid --format=csv,noheader 2>/dev/null)" &&
            [[ -n "$nvidia_smi_output" ]]; then
            printf '%s\n' "$nvidia_smi_output"
            return 0
        fi
    fi

    if command -v lspci >/dev/null 2>&1; then
        lspci -Dnn 2>/dev/null |
            awk 'BEGIN { IGNORECASE=1 } /VGA compatible controller|3D controller|Display controller/ && /NVIDIA/ {
                print NR-1 ", " $0 ", unknown, unknown"
            }'
        return 0
    fi

    return 1
}

gpu_folder_score() {
    # Score how closely a system-folder name matches a detected GPU model.
    local gpu_name="${1,,}" folder_name="${2,,}"
    local token score=0

    gpu_name="${gpu_name//nvidia/ }"
    gpu_name="${gpu_name//geforce/ }"
    gpu_name="${gpu_name//graphics/ }"
    gpu_name="${gpu_name//gpu/ }"
    gpu_name="${gpu_name//with/ }"
    gpu_name="${gpu_name//design/ }"
    gpu_name="${gpu_name//-/_}"
    gpu_name="${gpu_name//./_}"
    gpu_name="${gpu_name// /_}"

    folder_name="${folder_name//-/_}"
    folder_name="${folder_name//./_}"
    folder_name="${folder_name// /_}"

    local -A seen=()
    local -a tokens=()

    IFS='_' read -r -a tokens <<< "$gpu_name"

    for token in "${tokens[@]}"; do
        [[ -n "$token" ]] || continue

        case "$token" in
            nvidia|geforce|graphics|gpu|with|design|mobile|device) continue ;;
        esac

        [[ ${#token} -ge 2 ]] || continue
        [[ -n "${seen[$token]+x}" ]] && continue

        seen[$token]=1

        if [[ "$folder_name" == *"$token"* ]]; then
            ((score += 1))
        fi
    done

    printf '%s\n' "$score"
}

select_gpu_system_directory() {
    # Usage: select_gpu_system_directory RESULT_VAR ROM_ROOT
    local __result_var="$1" rom_root="$2"
    local detected="" selected_gpu="" gpu_index="" gpu_name="" gpu_bus="" gpu_uuid=""
    local line choice i best_score=0 score candidate
    local -a gpu_records=() system_dirs=()

    if detected="$(detect_nvidia_gpus)" && [[ -n "$detected" ]]; then
        mapfile -t gpu_records <<< "$detected"
    fi

    if ((${#gpu_records[@]})); then
        printf '\n===== DETECTED NVIDIA GPU(S) =====\n'

        for i in "${!gpu_records[@]}"; do
            printf '  %2d) %s\n' "$((i + 1))" "${gpu_records[$i]}"
        done

        if ((${#gpu_records[@]} == 1)); then
            line="${gpu_records[0]}"
            IFS=',' read -r gpu_index gpu_name gpu_bus gpu_uuid <<< "$line"
            gpu_name="${gpu_name# }"
            gpu_name="${gpu_name%$'\r'}"
            selected_gpu="$gpu_name"
        else
            read -r -p 'Select the GPU to build a VBIOS for (number): ' choice
            [[ "$choice" =~ ^[0-9]+$ ]] || fail "Please enter a number."

            (( choice >= 1 && choice <= ${#gpu_records[@]} )) ||
                fail "GPU selection is out of range."

            line="${gpu_records[$((choice - 1))]}"
            IFS=',' read -r gpu_index gpu_name gpu_bus gpu_uuid <<< "$line"
            gpu_name="${gpu_name# }"
            gpu_name="${gpu_name%$'\r'}"
            selected_gpu="$gpu_name"
        fi
    else
        printf '\nWARNING: NVIDIA GPU detection was unavailable (nvidia-smi/lspci).\n'
        read -r -p 'GPU model name for matching its ROM folder (leave blank to choose manually): ' selected_gpu
    fi

    mapfile -t system_dirs < <(
        find "$rom_root" -mindepth 1 -maxdepth 1 -type d -print | sort
    )

    ((${#system_dirs[@]})) ||
        fail "No system-specific directories were found under: $rom_root"

    local best_dir="" best_score=0

    if [[ -n "$selected_gpu" ]]; then
        for candidate in "${system_dirs[@]}"; do
            score="$(gpu_folder_score "$selected_gpu" "$(basename -- "$candidate")")"

            if (( score > best_score )); then
                best_score="$score"
                best_dir="$candidate"
            fi
        done
    fi

    if [[ -n "$best_dir" && "$best_score" -gt 0 ]]; then
        printf '\nBest matching GPU ROM directory:\n  %s\n' "$best_dir"

        if confirm_action "Use this directory for the detected GPU ($selected_gpu)?"; then
            printf -v "$__result_var" '%s' "$best_dir"
            return 0
        fi
    fi

    printf '\nAvailable GPU/system ROM directories:\n'

    for i in "${!system_dirs[@]}"; do
        printf '  %2d) %s\n' "$((i + 1))" "$(basename -- "${system_dirs[$i]}")"
    done

    read -r -p 'Select the directory to work within (number): ' choice
    [[ "$choice" =~ ^[0-9]+$ ]] || fail "Please enter a directory number."

    (( choice >= 1 && choice <= ${#system_dirs[@]} )) ||
        fail "Directory selection is out of range."

    printf -v "$__result_var" '%s' "${system_dirs[$((choice - 1))]}"
}

confirm_action() {
    local prompt="$1" answer
    read -r -p "$prompt [y/N]: " answer
    case "$answer" in
        y|Y|yes|YES) return 0 ;;
        *) return 1 ;;
    esac
}

# ============================================================
# NVIDIA DRIVER SOURCE DETECTION
# ============================================================

detect_nvidia_driver_source() {
    local driver_version="" candidate
    local -a source_dirs=()

    # Prefer the currently loaded kernel module version.
    if [[ -r /proc/driver/nvidia/version ]]; then
        driver_version="$(
            sed -nE \
                's/.*Kernel Module[[:space:]]+([0-9]+(\.[0-9]+)+).*/\1/p' \
                /proc/driver/nvidia/version | head -n1
        )"
    fi

    # Fall back to the driver version reported by nvidia-smi.
    if [[ -z "$driver_version" ]] && command -v nvidia-smi >/dev/null 2>&1; then
        driver_version="$(
            nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null |
                head -n1 | tr -d '[:space:]'
        )"
    fi

    # Exact match against the running driver.
    if [[ -n "$driver_version" ]]; then
        candidate="/usr/src/nvidia-$driver_version"

        if [[ -d "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    fi

    # Find installed NVIDIA source trees.
    if [[ -d /usr/src ]]; then
        mapfile -t source_dirs < <(
            find /usr/src -mindepth 1 -maxdepth 1 \
                -type d -name 'nvidia-*' -print |
                sort -V
        )
    fi

    # Fall back to the newest available source tree.
    if ((${#source_dirs[@]})); then
        printf '%s\n' "${source_dirs[-1]}"
        return 0
    fi

    return 1
}

# ============================================================
# PROJECT AND SYSTEM DEFAULTS
# ============================================================

# Suggested locations for existing working copies.
DEFAULT_AUTOMATION_DIR="~/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia"

# Tool/project locations are configured here and are NOT prompted at runtime.
# Change these settings if the Vix projects are installed elsewhere.
EDITOR_DIR="$DEFAULT_AUTOMATION_DIR/nvidia-vbios-vix-editor"
LOADER_DIR="$DEFAULT_AUTOMATION_DIR/nvidia-linux-vbios-vix-loader"
EDITOR_NVBios="$EDITOR_DIR/nvbios"
LOADER_NVBios="$LOADER_DIR/nvbios"

# User-selectable ROM locations.
DEFAULT_ROM_ROOT="~/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia/roms"

# Automatically detect the installed NVIDIA driver source directory.
# Users can still enter a different path at the interactive prompt.
DEFAULT_DRIVER_SOURCE="$(detect_nvidia_driver_source || true)"

if [[ -n "$DEFAULT_DRIVER_SOURCE" ]]; then
    printf 'Detected NVIDIA driver source: %s\n' "$DEFAULT_DRIVER_SOURCE"
else
    printf 'WARNING: No NVIDIA driver source directory detected under /usr/src.\n' >&2
    DEFAULT_DRIVER_SOURCE="/usr/src"
fi

# Shared hardware/system defaults.
DEFAULT_DEVICE="0000:01:00.0"
DEFAULT_BOOT_BACKEND="systemd-boot"
DEFAULT_INITRAMFS="dracut"
DEFAULT_ESP="/efi"
DEFAULT_MEMORY_OFFSET_MIN_MHZ="-4000"

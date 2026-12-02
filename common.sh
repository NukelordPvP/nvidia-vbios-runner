#!/usr/bin/env bash
# Shared configuration for nvidia-vbios-runner.
# Override any default by exporting the corresponding variable before running
# build.sh or install.sh, or edit the defaults in this file.

# Resolve the repository directory from this file, not the caller's working directory.
RUNNER_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# Parent directory containing the separate Vix Editor and Vix Loader projects.
NVIDIA_AUTOMATION_DIR="${NVIDIA_AUTOMATION_DIR:-/home/nuketop/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia}"

# External tool project locations.
EDITOR_DIR="${EDITOR_DIR:-$NVIDIA_AUTOMATION_DIR/nvidia-vbios-vix-editor}"
LOADER_DIR="${LOADER_DIR:-$NVIDIA_AUTOMATION_DIR/nvidia-linux-vbios-vix-loader}"

# Executable paths inside the external projects.
EDITOR_NVBios="${EDITOR_NVBios:-$EDITOR_DIR/nvbios}"
LOADER_NVBios="${LOADER_NVBios:-$LOADER_DIR/nvbios}"

# ROM input/output locations.
ROM_DIR="${ROM_DIR:-/home/nuketop/VBIOS/rom/gpu-z/1}"
ORIGINAL_ROM="${ORIGINAL_ROM:-$ROM_DIR/TU106-loader-e0end-power-unlock.bin}"
MODIFIED_ROM="${MODIFIED_ROM:-$ROM_DIR/TU106-loader-e0end-power-unlock-modified.bin}"

# VBIOS edit configuration.
MEMORY_OFFSET_MIN_MHZ="${MEMORY_OFFSET_MIN_MHZ:--4000}"

# Loader/system configuration.
DEVICE="${DEVICE:-0000:01:00.0}"
DRIVER_SOURCE="${DRIVER_SOURCE:-/usr/src/nvidia-620.73.04}"
BOOT_BACKEND="${BOOT_BACKEND:-systemd-boot}"
INITRAMFS="${INITRAMFS:-dracut}"
ESP="${ESP:-/efi}"
OUTPUT_DIR_NAME="${OUTPUT_DIR_NAME:-TU106-loader-e0end-power-unlock-modified}"
OUTPUT_DIR="${OUTPUT_DIR:-$LOADER_DIR/$OUTPUT_DIR_NAME}"
PROFILE="${PROFILE:-$OUTPUT_DIR/profile.json}"

# Shared error helper.
fail() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

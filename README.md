# nvidia-vbios-runner

A small automation wrapper for building and installing a modified NVIDIA VBIOS loader profile on EndeavourOS. It coordinates two separate projects:

- **Vix Editor** — edits and inspects the source VBIOS image.
- **Vix Loader** — prepares and enrolls the modified image, reconciles the running kernel, and verifies systemd-boot entries.

This repository contains the runner scripts only. It does not vendor, copy, or modify either upstream project.

## Target configuration

| Setting | Default |
|---|---|
| GPU | NVIDIA RTX 2070 Max-Q / TU106 |
| PCI device | `0000:01:00.0` |
| NVIDIA driver source | `/usr/src/nvidia-620.73.04` |
| Kernel | Detected at runtime with `uname -r` |
| Bootloader | systemd-boot |
| Initramfs | dracut |
| EFI mount | `/efi` |
| VBIOS edit | `memory_offset_min_mhz=-4000` |

## External project paths

The scripts default to these local working copies:

```text
~/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia/nvidia-vbios-vix-editor/
~/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia/nvidia-linux-vbios-vix-loader/
```

The source and generated ROM defaults are:

```text
~/VBIOS/rom/gpu-z/1/TU106-loader-e0end-power-unlock.bin
~/VBIOS/rom/gpu-z/1/TU106-loader-e0end-power-unlock-modified.bin
```

All shared defaults are centralized in `common.sh`. Edit that file to change the paths or hardware/system defaults for this machine. You can also override individual values with environment variables. Path variables automatically expand `~`, `~/...`, and `~username/...` prefixes; this is handled explicitly because Bash does not expand tildes stored in variables. For example:

```bash
EDITOR_DIR="~/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia/nvidia-vbios-vix-editor" ./build.sh
LOADER_DIR="~/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia/nvidia-linux-vbios-vix-loader" ./install.sh
```

Supported overrides:

### `common.sh` shared configuration

- `NVIDIA_AUTOMATION_DIR`
- `EDITOR_DIR` and `LOADER_DIR`
- `EDITOR_NVBios` and `LOADER_NVBios` (the actual CLI executable paths)
- `ROM_DIR`, `ORIGINAL_ROM`, `ORIGINAL_ROM_FILENAME`, and `MODIFIED_ROM`
- `MEMORY_OFFSET_MIN_MHZ`
- `DEVICE`, `DRIVER_SOURCE`, `BOOT_BACKEND`, `INITRAMFS`, and `ESP`
- `OUTPUT_DIR_NAME`, `OUTPUT_DIR`, and `PROFILE`

`build.sh` and `install.sh` both source `common.sh`, so shared paths and settings are defined in one place rather than duplicated. The scripts can still be overridden per invocation through exported environment variables.


### Organizing ROMs in subfolders

`ROM_DIR` is a root directory, not a requirement that every ROM live directly inside it. If `ORIGINAL_ROM` is not explicitly configured, `common.sh` searches `ROM_DIR` recursively for `ORIGINAL_ROM_FILENAME` (default: `TU106-loader-e0end-power-unlock.bin`). For example, this layout is supported:

```text
~/VBIOS/rom/gpu-z/1/
├── originals/
│   └── TU106-loader-e0end-power-unlock.bin
├── normalize-and-power-unlock/
│   └── TU106-loader-e0end-power-unlock.bin
└── other-experiments/
    └── another-image.rom
```

If exactly one matching original filename is found, it is selected automatically. If multiple matches are found, the script stops and asks you to set `ORIGINAL_ROM` explicitly in `common.sh` (or export it before running `build.sh`) rather than silently selecting the wrong ROM. The generated `-modified` ROM is written beside the selected source by default, preserving the subfolder organization. You can set `MODIFIED_ROM` to choose a different output location.

Example explicit paths in `common.sh`:

```bash
ORIGINAL_ROM="~/VBIOS/rom/gpu-z/1/normalize-and-power-unlock/TU106-loader-e0end-power-unlock.bin"
MODIFIED_ROM="~/VBIOS/rom/gpu-z/1/normalize-and-power-unlock-modified/TU106-loader-e0end-power-unlock-modified.bin"
```

## Requirements

- EndeavourOS / Arch Linux environment
- Bash
- `sudo`
- `sha256sum`
- `bootctl` (systemd-boot)
- NVIDIA driver source at the configured `DRIVER_SOURCE`
- Executable `nvbios` CLI in both external project directories
- Original VBIOS ROM at the configured path

## Usage

Make the scripts executable:

```bash
chmod +x build.sh install.sh common.sh
```

### 1. Build the modified ROM

Run as your normal user, from this repository:

```bash
./build.sh
```

This invokes the Vix Editor with:

```bash
nvbios edit ORIGINAL_ROM MODIFIED_ROM --set memory_offset_min_mhz=-4000
```

It then inspects the output and prints SHA-256 hashes for both images. The original ROM is not edited in place.

### 2. Prepare and install the loader profile

After reviewing the build output:

```bash
./install.sh
```

The installer:

1. Detects the currently running kernel.
2. Runs `nvbios system prepare` using the configured GPU, driver source, systemd-boot, dracut, and EFI mount.
3. Enrolls the generated `profile.json`.
4. Reconciles the running kernel and selects the generated override entry as default.
5. Displays loader status, boot entries, and the default entry.
6. Compares the VBIOS boot-entry IDs captured before installation with the entries present afterward. If it detects a newly-created VBIOS entry and an older VBIOS entry that still exists, it prompts whether you want to delete the old entry.

If exactly one old entry is detected, answer `y` to remove it or press Enter / answer `n` to keep it. If multiple old entries are detected, enter the exact ID to remove one, enter `ALL` to remove all detected old VBIOS entries, or press Enter to keep them. Cleanup is offered only for IDs matching `vbios-*.conf`; normal EndeavourOS and fallback entries are never candidates. If no new unique VBIOS entry is detected, the script does not offer cleanup, preventing it from mistaking a reused entry for an old one.

## Post-reboot verification

Only reboot after confirming the generated override entry, normal EndeavourOS entry, and fallback entry are present and correct.

```bash
uname -r
nvidia-smi
sudo dmesg | grep -iE 'vbios_override|GSP|RmInitAdapter'
nvidia-settings -q GPUPerfModes
nvidia-settings -q GPUMemoryTransferRateOffsetAllPerformanceLevels
```

A prepared boot entry or successful driver initialization does **not** prove that the GPU accepted the requested memory offset or that the actual memory clock can run below 5000 MHz. Verify runtime behavior independently.

## Safety notes

- Keep an independently bootable normal EndeavourOS entry and fallback entry.
- Keep a known-good original ROM backup.
- Do not reboot if preparation, enrollment, reconciliation, or boot-entry verification reports an error.
- This project does not flash the physical GPU VBIOS. It automates the Vix Loader's software override workflow.
- The `-4000 MHz` offset request is experimental. Actual support and effective clock behavior depend on the VBIOS, GPU, and NVIDIA driver.

## GitHub setup

Create an empty GitHub repository named **`nvidia-vbios-runner`**. Do not initialize it with a README or license if you intend to push this directory as-is. Then run from this directory:

```bash
git init -b main
git add README.md .gitignore common.sh build.sh install.sh
git commit -m "Initial nvidia-vbios-runner scripts"
git remote add origin git@github.com:YOUR_GITHUB_USERNAME/nvidia-vbios-runner.git
git push -u origin main
```

Replace `YOUR_GITHUB_USERNAME` with your GitHub account name. Use the HTTPS remote instead if you do not use SSH authentication.

## Repository contents

```text
nvidia-vbios-runner/
├── .gitignore
├── README.md
├── build.sh
├── common.sh
└── install.sh
```

# nvidia-vbios-runner

An interactive Bash wrapper for two separate NVIDIA VBIOS projects:

- **Vix Editor** — edits and inspects a selected source ROM.
- **Vix Loader** — prepares and enrolls a selected ROM, reconciles a kernel, and manages systemd-boot entries.

This repository contains only the runner scripts. It does not vendor or modify either external project.

## Interactive configuration

The scripts prompt for paths and important settings at runtime. Defaults are suggestions; press Enter to accept one, or enter a different value. Paths beginning with `~`, `~/`, and `~username/` are expanded.

The suggested external project locations are:

```text
~/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia/nvidia-vbios-vix-editor/
~/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia/nvidia-linux-vbios-vix-loader/
```

The suggested ROM search root is:

```text
~/VBIOS/rom/gpu-z/1/
```

These are not fixed requirements. You can enter different project and ROM directories on each run.

## Build

```bash
chmod +x build.sh install.sh
./build.sh
```

`build.sh` interactively asks for:

1. Vix Editor project directory.
2. Vix Editor `nvbios` executable.
3. ROM search root.
4. Source ROM selection from a numbered list of files found recursively (`.rom`, `.bin`, `.vbi`); alternatively, enter a custom path.
5. Output directory for the modified ROM, including whether to create it if missing.
6. Output filename.
7. Requested `memory_offset_min_mhz` value (default `-4000`).

It displays the full configuration and requires confirmation before editing. It does not automatically choose a ROM, create an output directory, or overwrite an existing output without asking.

## Install

After reviewing the modified ROM:

```bash
./install.sh
```

`install.sh` interactively asks for:

1. Vix Loader project directory.
2. Vix Loader `nvbios` executable.
3. ROM search root.
4. Modified ROM selection from a recursively generated numbered list, or a custom path.
5. NVIDIA driver source directory.
6. EFI system partition mount directory.
7. Output directory for generated loader files, including whether to create it.
8. Profile JSON path.
9. GPU PCI device address.
10. Boot backend.
11. Initramfs generator.
12. Userspace package manager.
13. Kernel version (suggested from `uname -r`).

It displays the complete configuration and requires confirmation before making system changes.

After successful preparation, enrollment, and reconciliation, the installer displays loader status and boot entries. It then offers to remove previously existing `vbios-*.conf` entries only if a new unique VBIOS entry was detected. It never offers normal OS or fallback entries for deletion.

## Requirements

- Bash
- `sudo`
- `bootctl` for systemd-boot
- `sha256sum`
- NVIDIA Vix Editor and Vix Loader projects
- NVIDIA driver source tree
- ROM image(s)

The defaults are oriented toward EndeavourOS/Arch, systemd-boot, and dracut, but the relevant settings are prompted and can be changed.

## Safety notes

- Review every selected path and the displayed configuration before confirming.
- Keep a known-good original ROM and a normal OS/fallback boot entry.
- Do not reboot unless loader preparation, enrollment, reconciliation, and boot-entry verification all succeed.
- This project does not flash the physical GPU VBIOS. It automates the Vix Loader software-override workflow.
- A successful install does not prove that the GPU accepted the requested memory offset or can operate below 5000 MHz. Verify runtime behavior independently.

## Repository layout

```text
nvidia-vbios-runner/
├── .gitignore
├── README.md
├── common.sh
├── build.sh
└── install.sh
```

## GitHub setup

Create an empty GitHub repository named `nvidia-vbios-runner`, then run:

```bash
git init -b main
git add README.md .gitignore common.sh build.sh install.sh
git commit -m "Initial nvidia-vbios-runner scripts"
git remote add origin git@github.com:YOUR_GITHUB_USERNAME/nvidia-vbios-runner.git
git push -u origin main
```

Replace `YOUR_GITHUB_USERNAME` with your GitHub username.

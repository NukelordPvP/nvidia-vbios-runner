# nvidia-vbios-runner

Interactive Bash wrapper for NVIDIA VBIOS Vix Editor and Vix Loader.

The runner keeps the actual editor and loader tool locations centrally configured in `common.sh`. It does **not** prompt for tool/project directories or executable paths. The scripts validate those configured paths and stop with a clear error if a tool is missing.

## Tool locations

The defaults are:

```bash
EDITOR_DIR="~/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia/nvidia-vbios-vix-editor"
LOADER_DIR="~/Scripts/Sheets/Linux-Devices-Distro-Cfg/-Automation/nvidia/nvidia-linux-vbios-vix-loader"
EDITOR_NVBios="$EDITOR_DIR/nvbios"
LOADER_NVBios="$LOADER_DIR/nvbios"
```

Change these in `common.sh` if the Vix projects are installed elsewhere.

## Build

```bash
chmod +x build.sh install.sh
./build.sh
```

`build.sh` recursively lists ROM files and prompts for the source ROM. The default output parent is the nearest `vbios/modded/` directory. Each output ROM is placed in a child directory named after the chosen ROM filename (without its extension). For example:

```text
roms/
└── Lenovo-Legion-Y740-RTX-2070-Max-Q/
    └── vbios/
        ├── stock/
        │   └── 01/TU106.rom
        └── modified/
            └── TU106-custom-name.bin
```

The source ROM must be inside a system-specific folder directly under the ROM search root. The runner derives that system folder from the selected ROM and constrains the output directory to remain inside it. For example, selecting a ROM under `Lenovo-Legion-Y740-RTX-2070-Max-Q/` keeps every generated ROM under that same folder; it cannot write into another system's folder or outside the system folder.

The build workflow:

1. Inspects the selected source ROM.
2. If the source path contains a `stock` directory or the filename contains `stock`, asks whether to normalize it.
3. Skips the normalization prompt when the source filename already contains `normalized` (case-insensitive).
4. Checks only `runtime_power_limit_unlock`. If its current value is `0`, asks whether to set it to `1`; answering No skips the change. If it is already `1`, it is left alone without prompting. If the field or value cannot be read, it is left unchanged.
5. Prompts for `memory_offset_min_mhz` (default `-4000`), preserving the existing memory-offset workflow.
6. Prompts for the output filename and confirms before overwriting an existing file.

The output filename is chosen by the user. The runner does not automatically append `-normalized`, `-power-unlock`, or `-modified`; transformation choices are reflected in the build prompts and inspection results, not forced into the filename.

**CLI compatibility note:** this workflow passes `--normalize` to `nvbios edit` when normalization is selected and uses `--set runtime_power_limit_unlock=1` only when the source field is `0` and you opt in. Confirm that your installed Vix Editor exposes the `--normalize` edit option and supports this field. The runner does not flash the GPU.

## Install

```bash
./install.sh
```

`install.sh` uses the configured Vix Loader and prompts for the ROM, driver source, EFI mount, output directory, profile, GPU PCI address, boot backend, initramfs, userspace package manager, kernel, and confirmation. After preparation, enrollment, and reconciliation, it verifies boot entries and offers to remove old `vbios-*.conf` entries only when a new unique VBIOS entry was detected.

## Shared configuration

Edit `common.sh` to change the editor and loader project locations. Other suggested values are defaults for interactive prompts. Paths beginning with `~`, `~/`, and `~username/` are expanded.

## Requirements

- Bash, `sudo`, `bootctl`, and `sha256sum`
- NVIDIA Vix Editor and Vix Loader projects at the configured paths
- NVIDIA driver source tree
- VBIOS ROM images

## Safety

- Keep an untouched stock ROM.
- Review all selected paths and settings before confirming.
- Do not reboot until preparation, enrollment, reconciliation, and boot-entry verification succeed.
- Successful installation does not prove the GPU accepted the requested memory offset or can operate below 5000 MHz. Verify runtime behavior separately.

## Repository layout

```text
nvidia-vbios-runner/
├── .gitignore
├── README.md
├── common.sh
├── build.sh
└── install.sh
```


## GPU-aware ROM workspace selection

`build.sh` checks the installed NVIDIA GPU(s) using `nvidia-smi` (and falls back
to `lspci` when available). It compares the detected GPU model with the
immediate subdirectories under the ROM library root, then asks you to confirm
the best matching GPU/system folder. If detection or matching is unavailable,
you can choose the folder manually. With multiple NVIDIA GPUs, you first select
which GPU you are building for.

After selecting the workspace, ROM discovery is restricted to that folder.
Generated ROMs must also remain inside the same selected folder, preventing a
build for one GPU from being written into another system's ROM directory.


## One output folder per generated ROM

Each build creates a dedicated directory under the selected output root. The
directory name is the output ROM filename without its extension, and the ROM
is written inside it. This keeps each ROM paired with its own `.json` sidecar
or inspection metadata file and prevents sidecars from different builds from
being mixed together. For example:

```text
vbios/modded/
└── TU106-custom-name/
    ├── TU106-custom-name.bin
    └── TU106-custom-name.bin.json
```

The runner does not fabricate a JSON sidecar; it simply gives the ROM and its
matching JSON a dedicated, predictable location.


## Output ROM filename feature tags

During a build, the runner can optionally describe the changes in the suggested
output filename:

- If `runtime_power_limit_unlock` is changed from `0` to `1`, it asks whether
  to append `-pwr-limit-unlock`.
- After the requested `memory_offset_min_mhz` value is entered, it asks whether
  to append `-mem-offset-<value>MHz` (for example, `-mem-offset-500MHz` or
  `-mem-offset-neg500MHz`).
- Each tag is optional. The final filename remains editable, and declining a
  tag does not change whether the corresponding ROM edit is applied.
- The power-limit tag is offered only when the unlock is actually being applied
  by this build. If the field is already `1`, no power-limit edit is needed and
  no tag prompt is shown.

These are filename labels only; they do not change the VBIOS fields or editor
arguments.


## Build-to-install workflow and modified ROM selection

After a successful ROM build and verification, `build.sh` asks whether to run
`install.sh` immediately. If accepted, it passes the exact newly created ROM
path to the installer, so the installer does not ask the user to locate it
again. If declined, the ROM path is printed for later use.

When `install.sh` is launched manually without a ROM argument, it first scans
for ROM files beneath `*/vbios/modded/` and presents those as the preferred
choices. Option `0` falls back to searching the complete ROM library. If no
`vbios/modded` ROMs are found, it searches the full library automatically.

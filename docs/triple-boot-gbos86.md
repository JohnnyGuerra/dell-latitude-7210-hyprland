# Triple-Boot: Arch Linux + Windows 11 + Googlebook OS (gbOS86)

Guide and reference configuration for running **Googlebook OS (`lapis`)** via [gbos-x86](https://github.com/linuxkid473/gbos-x86) alongside **Arch Linux (Hyprland)** and **Windows 11** on the **Dell Latitude 7210 2-in-1** (`i7-10610U`).

---

## 1. Hardware Compatibility Summary

Verified on `ASUS/lapis/lapis:17/CL3B.260622.276.R5/16693588` running kernel `6.18.21-gbos-whl` with KernelSU `3.3.1`:

| Component | Hardware on Latitude 7210 | gbOS86 Status | Notes |
| :--- | :--- | :--- | :--- |
| **CPU / GPU** | Intel Core i7-10610U + UHD (`i915`, `8086:9b41`) | **Works** | Native Intel Vulkan; `#UD` ISA emulation + `early_patch.sh` handles missing AVX-VNNI / SHA-NI / GFNI |
| **Audio & Mic** | Intel PCH (`8086:02c8`, `snd_hda_intel`) | **Works** | Uses legacy HDA (`HDA Intel PCH`), not SOF — speakers and internal mic work out of the box |
| **Wi-Fi & BT** | Intel AX201 (`8086:02f0` / `8087:0026`) | **Works** | Covered by `iwlwifi` and firmware bundle |
| **Cameras** | Realtek USB UVC (`0bda:565f`, `5671`, `565e`) | **Works** | Standard UVC webcams; no IPU6 bridge needed |
| **Keyboard / Touchpad** | Alps Electric folio (`044e:1218`) | **Works** | Keyboard, touchpad scrolling, and gestures work; optional OS tap-and-drag via `settings --user 10 put system touchpad_tap_dragging 1` |
| **Touchscreen & Pen** | Capacitive touch + Wacom active digitizer | **Works** | Multi-touch and stylus work natively (built-in stylus tutorial triggers automatically) |
| **Linux Terminal VM** | Android AVF (`Debian 13 trixie`, `x86_64`) | **Works** | Boots natively inside Googlebook OS (`droid@debian`) |
| **Auto-Rotation** | Intel ISH sensors (`iio:device*`) | **Not active** | gbOS86's Sensors 2.1 sub-HAL trial is DMI-gated to the Latitude 7320 |
| **Suspend / Resume** | `s2idle` (`[s2idle] deep`) | **Works** | Enters `s2idle` and resumes cleanly on keyboard (`IRQ 1, i8042`) and ACPI with Wi-Fi, Bluetooth, Tailscale, and SSH intact. Set a PIN/password in Android Settings if you want lock-on-resume (`soft_gk`) |
| **Google AI** | No Google GSC chip | **Unsupported** | AICore / Magic Pointer require Google hardware key attestation |
| **Termux (`x86_64`)** | HSUM (`User 0` system + `User 10` desktop) | **Works (patched `v0.118.3`)** | Play Store (`targetSdk=37`) and unmodified upstream Termux fail on HSUM `User 10` (`termux/termux-app#5361`); official `v0.118.3` (`targetSdk=28`) runs natively with a 1-line primary-user check bypass, KernelSU bind mount, and mouse drag-select patch |

---

## 2. Triple-Boot NVMe Layout (`/dev/nvme0n1`, 476.9 GiB)

Windows 11's BitLocker `C:` partition (`nvme0n1p3`) was shrunk by **64 GiB**, leaving `nvme0n1p7` (Arch `/` + 16 GB `/swapfile`) completely untouched so `resume_offset=25319424` hibernation stays intact:

| Partition | Size | Filesystem | Label / Purpose |
| :--- | :--- | :--- | :--- |
| `nvme0n1p1` | `500M` | `vfat` | `ESP` (`/boot` — `systemd-boot`, Windows Boot Manager, `/EFI/gbos86/BOOTX64.EFI`) |
| `nvme0n1p2` | `128M` | — | Microsoft Reserved (`MSR`) |
| `nvme0n1p3` | `302.7G` | `BitLocker` | Windows 11 (`C:`) |
| `nvme0n1p8` | `8G` | `vfat` | `GBOSSYS` — gbOS86 `super.img`, `gbos.cfg`, drivers, logs, loopback `metadata.img` |
| `nvme0n1p9` | `56G` | `ext4` | `GBOS_DATA` — gbOS86 Android `/data` |
| `nvme0n1p7` | `97.7G` | `ext4` | Arch Linux `/` (includes `16G /swapfile` at `resume_offset=25319424`) |
| `nvme0n1p4`–`p6` | `11.9G` | `ntfs` | `WINRETOOLS`, Dell `Image`, `DELLSUPPORT` |

---

## 3. Image Build & Installation Runbook

1. **Build the generic Live + Dual-Boot USB image** (requires Docker, `python3`, `curl`, ~35 GB free disk; build off-tablet if `/` lacks space):
   ```sh
   git clone https://github.com/linuxkid473/gbos-x86.git && cd gbos-x86
   GBOS_IPU6_CAMERA_BRIDGE=0 ./build.sh --standard --no-auto -y
   ```
   > Pass `--standard --no-auto` so the build does not tailor `gbos.cfg` to the build host.
2. **Flash the generated `.img` (`dist/gbOS86-*.img`)** directly to an 8 GB+ USB drive (do not drop it into Ventoy; gbOS86 expects a real GPT disk with `EFI` + `GBOS` partitions):
   ```sh
   sudo dd if=dist/gbOS86-YYYYMMDD.img of=/dev/sdX bs=4M status=progress conv=fsync
   ```
3. **Free unallocated space inside Windows 11 (BitLocker-safe):**
   * Back up your BitLocker recovery key first (`manage-bde -protectors -get C:` in Admin CMD/PowerShell).
   * Optionally suspend BitLocker for one reboot (`manage-bde -protectors -disable C: -rc 1`).
   * Open **Disk Management** (`diskmgmt.msc`) → right-click **`C:`** → **Shrink Volume** by 40–64 GB (hard minimum: `17000` MB) and leave the freed space **Unallocated**.
   * Avoid resizing `nvme0n1p7` (Arch `/`) unless you plan to recreate `/swapfile` and update `resume_offset` in the UKI.
4. **Live test, then install:**
   * Ensure **Secure Boot is OFF** and storage is set to **AHCI/NVMe** in Dell BIOS.
   * Boot from the USB drive via **F12** and pick **1) Live from USB** to verify hardware before modifying the NVMe.
   * Reboot to the USB drive and pick **2) Install or update on internal SSD** → **1) Dual-Boot** (creates `GBOSSYS` + `GBOS_DATA` in the unallocated space and installs `/EFI/gbos86/BOOTX64.EFI` into `nvme0n1p1`).
5. **Clean shutdown rule:** `GBOSSYS` is unjournaled FAT32—always shut down or reboot from Android's power menu rather than holding the power button.

---

## 4. `systemd-boot` Triple-Boot Setup & NVRAM Repair

`gbos-x86`'s installer auto-configures GRUB, not `systemd-boot`. From Arch Linux:

1. Install [`config/boot/loader/entries/gbos86.conf`](../config/boot/loader/entries/gbos86.conf) to `/boot/loader/entries/gbos86.conf`:
   ```ini
   title    Googlebook OS (gbOS86)
   sort-key gbos86
   efi      /EFI/gbos86/BOOTX64.EFI
   ```
   > Do **not** add an `options` line—`BOOTX64.EFI` is built with `CONFIG_EFI_STUB=y` and `CONFIG_CMDLINE_BOOL=y`, embedding its complete Android/gbOS86 kernel command line (`rdinit=/init ... androidboot.hardware=android-desktop ... ibt=off`).
2. Verify all three OS entries appear in `systemd-boot`:
   ```sh
   sudo bootctl list
   ```
3. If Dell UEFI skips `systemd-boot` or an existing `Linux Boot Manager` entry points to a stale PARTUUID in `efibootmgr -v`, recreate it pointing to `/dev/nvme0n1` partition 1:
   ```sh
   sudo efibootmgr -c -d /dev/nvme0n1 -p 1 -L "Linux Boot Manager" -l "\EFI\systemd\systemd-bootx64.efi"
   ```

---

## 5. Customizing `gbos.cfg` (`DEVICE_MODEL`)

Inside gbOS86, `/postinstall` is mounted read-only (`ro`), while the root-writable FAT32 mount is `/dev/gbos-rw/stick`. Our [`config/gbos86/gbos.cfg`](../config/gbos86/gbos.cfg) sets:

```sh
DEVICE_MODEL="Latitude 7210"
```

This overrides `ro.product.model`, `ro.product.marketname`, and `Settings.Global.device_name` from `ASUS Googlebook 14` to `Latitude 7210` without changing `ro.build.fingerprint` or Play Store behavior. Always run `sync` after editing `/dev/gbos-rw/stick/gbos/gbos.cfg` (or edit `/mnt/gbos/gbos.cfg` from Arch by mounting `/dev/nvme0n1p8`).

---

## 6. Remote Access: Debian VM, Local ADB & Always-On Android Root SSH

### A. Debian 13 Linux Terminal VM (`droid@debian`)
* Enable OpenSSH inside the built-in Terminal app (`sudo systemctl enable --now ssh`; listens on **port `2222`**) and install Tailscale inside the VM (`curl -fsSL https://tailscale.com/install.sh | sh && sudo tailscale up`).
* *Quirk:* Android pauses the AVF Debian VM when you switch away from the Terminal app, and assigns a new `10.x.y.z` gateway IP on each reboot. [`config/gbos86/debian-vm-ssh-config`](../config/gbos86/debian-vm-ssh-config) resolves the live gateway dynamically via `ProxyCommand` so `ssh android` works reliably from inside the VM.
* **Local ADB:** Android's Wireless Debugging drops return packets over Tailscale `tun0`, so install Google's official `platform-tools` inside `droid@debian` and pair side-by-side in desktop windows over the AVF gateway (`adb pair <gateway-ip>:<pair-port> <code>`).

### B. Always-On Android Root SSH (`VD Dropbear v1.15.2`)
* Use **[VD Dropbear](https://github.com/VD171/VD-dropbear)** (`v1.15.2`) installed via KernelSU (`ksud module install`).
  * *Why VD Dropbear over `Patched-MagiskSSH v0.28`:* KernelSU `3.3.1` exports `ARCH=x64` instead of `x86_64` (causing `Patched-MagiskSSH`'s `customize.sh` to skip installing binaries) and decouples `/system` module overlays. VD Dropbear ships standalone `x86_64` binaries with its own KsuWebUI.
* Live module config ([`config/gbos86/vddropbear.config`](../config/gbos86/vddropbear.config) → `/data/adb/vddropbear/config`):
  * `PORT=22` (avoids port `2222`, which is bound on loopback by `com.android.virtualization.terminal`)
  * `START_IN_BFU=1` (reads host key and `authorized_keys` from `/data/adb/vddropbear/secret` without waiting for HSUM User `0` CE storage)
  * `LISTEN_ALL=1`, `LISTEN_LOOPBACK=0`, `PUBKEY_AUTH=1`, `PASSWORD_AUTH=0`, `PASS_ENV=1`

### C. Tailscale HSUM Return-Route Fix
Because Android runs Tailscale inside **HSUM User `10`**, Android's default `ip rule` table (`uidrange 1000000-...`) does not route replies from UID `0` (`vddropbear`) or UID `2000` (`adbd`) back over `tun0`:

1. Install [`config/gbos86/99-tailscale-host-route.sh`](../config/gbos86/99-tailscale-host-route.sh) to `/data/adb/service.d/99-tailscale-host-route.sh` (`chmod 755`). It watches for `tun0` and adds:
   ```sh
   ip rule add to 100.64.0.0/10 uidrange 0-2000 lookup tun0 pref 12500
   ```
2. In Android **Settings → Network & internet → VPN → Tailscale**, enable **Always-on VPN** so `tun0` reconnects automatically on boot.

---

## 7. Latitude 7210 Tuning (`zram0`, Power, Folio OSK, FAT32 Sync)

All local Android-side optimizations run via KernelSU boot scripts in `/data/adb/service.d/` (mirrored in `config/gbos86/`):

* **6 GiB LZ4 `zram0` swap ([`40-zram.sh`](../config/gbos86/40-zram.sh)):** Enables a 6 GiB `lz4` zram swap device (`swappiness=60`, `page-cluster=0`, priority `100`) so Android and the Debian AVF VM have headroom under memory pressure.
* **RAPL / EPP / PCIe ASPM power tuning ([`50-7210-power.sh`](../config/gbos86/50-7210-power.sh)):** Sets `pcie_aspm=powersave` and dynamically switches Intel RAPL & CPU EPP every 15s based on `/sys/class/power_supply/AC/online`:
  * **Battery:** `balance_power`, `12W PL1 / 18W PL2`
  * **AC:** `balance_performance`, `15W PL1 / 25W PL2`
* **Auto on-screen keyboard on folio detach ([`60-folio-ime.sh`](../config/gbos86/60-folio-ime.sh)):** Polls `/sys/bus/usb/devices/*/idVendor` for the Alps folio (`044e`) and toggles `show_ime_with_hard_keyboard` (`0` attached, `1` detached) so the touch keyboard appears automatically in tablet mode.
* **Touchpad tap-and-drag:** gbOS86 ships with `Tap Drag Enable: false` on the Alps touchpad. Enable double-tap-and-drag without holding the physical clickpad button:
  ```sh
  settings --user 10 put system touchpad_tap_dragging 1
  ```
* **Reduced FAT32 sync/heartbeat writes ([`gbos.cfg`](../config/gbos86/gbos.cfg)):** Sets `FAT_SYNC_S=120` and `FAT_HEARTBEAT=0` on `GBOSSYS`.

---

## 8. Native `x86_64` Termux on HSUM User 10 & Cursor Drag Selection

### Root Cause on HSUM (`User 10`)
Play Store Termux (`targetSdk=37`) and unmodified upstream builds fail on Googlebook OS for two independent reasons:
1. `PackageUtils.isCurrentUserThePrimaryUser()` checks `userId == 0` and aborts bootstrap on `User 10` (`termux/termux-app#5361`).
2. Termux binaries and `.deb` packages hardcode `/data/data/com.termux/files/usr`, whereas `User 10` data lives at `/data/user/10/com.termux`. Additionally, `targetSdk >= 30` triggers Android's `APP_DATA_DIRECTORY_ISOLATION` (`tmpfs` over `/data/data` inside the app namespace).

### Why Official `v0.118.3` (`targetSdk=28`) Works Cleanly
Official GitHub Termux `v0.118.3` (`x86_64`, `targetSdk=28`) meets `ro.build.version.min_supported_target_sdk=28` while staying below `APP_DATA_DIRECTORY_ISOLATION` (`enableSinceTargetSdk=30`). Because `/data` is unencrypted (`ro.crypto.state=unsupported`) and mounted `shared:47`, a KernelSU root bind mount propagates into the Termux process namespace.

1. **Patch `termux-app_v0.118.3+github-debug_x86_64.apk`:**
   * **HSUM User 10 bypass:** Decompile DEX with `apktool` (`d -r`) and patch `PackageUtils.isCurrentUserThePrimaryUser(Landroid/content/Context;)Z` to return `0x1`.
   * **Desktop cursor drag selection (optional QoL patch):** In `TerminalView.java`, `TextSelectionCursorController.java`, and `TermuxTerminalViewClient.java` (compiled via `javac` + `D8` / `r8`, injected into smali, and signed v2/v3 with `uber-apk-signer`), add primary mouse/touchpad click-and-drag selection (without mobile teardrop handles), edge-scrolling, floating `Copy | Paste | More` toolbar positioning, immediate single-click dismissal, double-click word select, triple-click line select, `Shift+drag` override inside mouse-tracking TUIs (`tmux`, `vim`, `htop`), and `Ctrl+Shift+C` / `Ctrl+Shift+V`.
   * Install for `User 10` (`pm install --user 10 ...`, or `pm install -r --user 10 ...` to upgrade in-place). Avoid Play Store updates over this debug-signed build.
2. **Reboot-persistent bind mount ([`70-termux-hsum-bind.sh`](../config/gbos86/70-termux-hsum-bind.sh)):**
   Install to `/data/adb/service.d/70-termux-hsum-bind.sh` (`chmod 755`) so KernelSU bind-mounts `/data/user/10/com.termux` onto `/data/data/com.termux` on every boot.
3. **Helper tools on HSUM (`TERMUX__USER_ID`):**
   `v0.118.3` does not export `TERMUX__USER_ID`, so helpers like `termux-reload-settings` and `termux-open-url` default to `--user 0` and fail on User 10. Create `$PREFIX/etc/profile.d/termux-hsum-userid.sh` (owned by the Termux UID, e.g. `u10_a244`) to derive it from `$(id -u)`:
   ```sh
   if [ -z "${TERMUX__USER_ID:-}" ]; then
       TERMUX__USER_ID=$(( $(id -u) / 100000 ))
       export TERMUX__USER_ID
   fi
   ```
4. **Desktop settings & OpenSSH client:**
   * Copy [`config/gbos86/termux.properties`](../config/gbos86/termux.properties) to `~/.termux/termux.properties` and run `termux-reload-settings`.
   * Install `openssh` (`pkg install openssh`), generate a key with `ssh-keygen -t ed25519`, authorize `~/.ssh/id_ed25519.pub` on remote hosts (and `/data/adb/vddropbear/secret/authorized_keys` if desired), and add your `Host` aliases to `~/.ssh/config`.

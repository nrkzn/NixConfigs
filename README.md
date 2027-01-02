# NixConfigs

A flake-based NixOS + home-manager configuration for four hosts, laid out the
way Vimjoyer's NixOS YouTube series recommends.

## Layout

```
.
├── flake.nix                       # inputs + outputs, auto-imports modules
├── hosts/
│   ├── desktop/                    # Hyprland workstation
│   │   ├── configuration.nix       # picks which nixos-modules to enable
│   │   ├── home.nix                # picks which home-manager-modules to enable
│   │   └── hardware-configuration.nix
│   ├── mediaserver/                # headless Nixarr media server
│       ├── configuration.nix
│       ├── home.nix
│       └── hardware-configuration.nix
│   ├── nas/                        # headless NAS (btrfs mirror + mergerfs + Samba)
│   │   ...
│   └── homeserver/                 # ThinkCentre: media stack, Home Assistant,
│       ├── configuration.nix       #   Vaultwarden, Authelia (see "Homeserver")
│       ├── lab.nix                 # addresses + hostnames shared by its files
│       ├── media.nix / edge.nix / authelia.nix / vaultwarden.nix / home-assistant.nix
│       ├── home.nix
│       └── hardware-configuration.nix
│       ├── configuration.nix
│       ├── disk-config.nix         # eMMC partitions (disko)
│       ├── home.nix
│       └── hardware-configuration.nix
├── nixos-modules/                  # reusable system modules
│   ├── core.nix                    # nix settings, locale, base packages
│   ├── boot.nix                    # systemd-boot EFI
│   ├── networking.nix              # NetworkManager + firewall
│   ├── users.nix                   # primary user (myNixOS.users.name)
│   ├── audio.nix                   # PipeWire
│   ├── bluetooth.nix               # bluez + blueman
│   ├── fonts.nix                   # Nerd Fonts + Noto
│   ├── hyprland.nix                # Hyprland + greetd + portals
│   ├── gpu-nvidia.nix              # opt-in NVIDIA drivers
│   ├── gpu-amd.nix                 # opt-in AMD Mesa stack
│   ├── gpu-intel.nix               # opt-in Intel iGPU (QuickSync, OpenCL)
│   ├── gaming.nix                  # Steam + gamemode + gamescope
│   ├── virtualisation.nix          # docker + libvirt toggles
│   ├── ssh.nix                     # OpenSSH (key-only)
│   ├── server-base.nix             # headless server baseline
│   ├── nixarr.nix                  # Jellyfin + *arr stack + Transmission
│   └── nas.nix                     # Samba shares, mergerfs HDD pool + SSD cache
└── home-manager-modules/           # reusable home modules
    ├── core.nix                    # XDG + CLI tools
    ├── git.nix                     # git + gh
    ├── zsh.nix                     # zsh + starship + fzf + zoxide + direnv
    ├── neovim.nix                  # neovim with treesitter/telescope/lsp
    ├── tmux.nix                    # tmux with sensible defaults
    ├── kitty.nix                   # terminal
    ├── hyprland.nix                # Hyprland user config (keybinds, etc.)
    ├── waybar.nix                  # status bar
    ├── firefox.nix                 # browser
    └── desktop-apps.nix            # GUI app bundle
```

## How it works

`flake.nix` recursively imports every `.nix` file under `nixos-modules/` and
`home-manager-modules/`. Each module declares `myNixOS.<name>.enable` (or
`myHomeManager.<name>.enable`) and wraps its config in `lib.mkIf`. Hosts pick
features by flipping those switches in `hosts/<host>/configuration.nix` and
`hosts/<host>/home.nix`.

## First-time setup on a new machine

1. Install NixOS using the standard installer.
2. Clone this repo to `/etc/nixos` and give it to your user:
   ```
   sudo git clone https://github.com/nrkzn/NixConfigs.git /etc/nixos
   sudo chown -R <user>:users /etc/nixos
   ```
3. Generate the machine's hardware file (it is gitignored, like `flake.lock` —
   both are **per machine and never committed**):
   ```
   nixos-generate-config --show-hardware-config > /etc/nixos/hosts/<host>/hardware-configuration.nix
   ```
4. Build and switch. Always use `path:` — it reads the repo from disk, so the
   ignored per-machine files are included (a plain `--flake /etc/nixos`
   would only see git-tracked files and miss them). The flake has an entry
   per hostname (`blackeye`, `holodeck`, `cargo`, `bridge`), so no `#name` is needed:
   ```
   sudo nixos-rebuild switch --flake path:/etc/nixos
   ```
5. As root, set the user's password: `passwd <user>` (no passwords are
   stored in this repo).

## Updating

The zsh aliases wrap these (`update`, `rebuild`):

```
git -C /etc/nixos pull --ff-only                      # config changes
nix flake update --flake path:/etc/nixos              # bump inputs (local flake.lock)
sudo nixos-rebuild switch --flake path:/etc/nixos     # rebuild
```

## Users

Each host's login user is `myNixOS.users.name` in its `configuration.nix`;
home-manager, the NAS, Nixarr and virtualisation follow it.

| Host | User |
|---|---|
| desktop (blackeye) | `nako` |
| bridge, cargo | `admin` |
| holodeck | `nathan` (until it's retired) |

To rename the user on a running machine, change the name, push, then on
that machine (not over a session you still need):

```
cd /etc/nixos && git pull
sudo bash scripts/rename-user.sh <old> <new>
```

It builds the new system first, then a root unit ends every session of the
old user, renames it (same uid, password, groups and files; the home
directory moves) and activates the new system. Log back in as the new user
after a minute; the log is `/var/log/rename-user.log`. Anything outside the
Nix config that names the old home directory needs fixing by hand.

## Standalone home-manager (optional)

If you want to run home-manager without rebuilding the system:

```
home-manager switch --flake .#nako@desktop
```

## Inputs

- `nixpkgs` — `nixos-unstable`
- `home-manager` — follows nixpkgs
- `hyprland` — official flake (used by desktop)
- `nixarr` — `rasmus-kirk/nixarr` (used by mediaserver)
- `sops-nix` — encrypted secrets (used by mediaserver; recipients in `.sops.yaml`)
- `disko` — declarative partitioning (used by the NAS's eMMC)

## TRaSH-Guides followup

The mediaserver's [configuration.nix](hosts/mediaserver/configuration.nix) uses
Nixarr's `settings-sync` to declaratively wire:

- Prowlarr → all *arr apps (indexer push) via `enable-nixarr-apps = true`
- Sonarr → Transmission (defaults; set category in Sonarr UI if you want sorting)
- Radarr → Transmission (defaults; set category in Radarr UI if you want sorting)

Library layout (created by the flake's tmpfiles rules under `/data/media`):

```
/data/media/
├── library/        ← *arr root folders point here
│   ├── shows/      ← Sonarr root
│   ├── movies/     ← Radarr root
│   ├── music/      ← Lidarr root
│   └── books/      ← Shelfmark root
└── torrents/       ← Transmission downloads land here, hardlinked into library/ on import
```
- Bazarr → Sonarr + Radarr (library list pull, monitored-only)

That covers the **connectivity** assumptions in TRaSH-Guides.

### Recyclarr (quality profiles, custom formats, naming)

[hosts/mediaserver/recyclarr.nix](hosts/mediaserver/recyclarr.nix) enables
Nixarr's Recyclarr module, which syncs TRaSH-Guides into Sonarr and Radarr
daily: quality definitions (file sizes), TRaSH's **German** profiles with
their custom formats, and TRaSH's Jellyfin naming schemes. API keys are
injected by Nixarr — nothing to set.

Profiles (in both Sonarr and Radarr):

- **[German] HD Bluray + WEB** — everything that isn't anime
- **[German] Anime HD Bluray + WEB** — anime (set Seerr's *Anime Quality
  Profile* to this one)

Both prefer **German DL** releases (German dub + original audio: English for
English shows, Japanese for anime), accept German-only or original-only as a
stopgap, and keep upgrading towards German DL.

Trigger a sync by hand / read its output:

```
sudo systemctl start recyclarr
journalctl -u recyclarr -e
```

### Still manual (one-time, in each web UI)

1. **Indexers** — add them in Prowlarr once; they auto-push to Sonarr/Radarr/
   Lidarr because of `enable-nixarr-apps`.
2. **Root folders** — Settings → Media Management → Root Folders:
   Sonarr `/data/media/library/shows`, Radarr `/data/media/library/movies`,
   Lidarr `/data/media/library/music`.
3. **Use the synced profiles** — after Recyclarr's first run, pick
   *[German] HD Bluray + WEB* (or the *Anime* one) when adding series/movies.
   Existing items: Mass Editor → Quality Profile. Anime series in Sonarr
   also need Series Type → *Anime*.
4. **Jellyfin audio** — per user, Settings → Playback → *Preferred audio
   language*: German to default to the dub, or leave empty to get the
   release's default track; switch tracks in the player either way.
5. **Media Management toggles** (TRaSH basics): *Use Hardlinks instead of
   Copy* on, *Rename* on (Recyclarr sets the format), *Unmonitor Deleted*
   on, *Propers and Repacks* → **Do not Prefer** (the custom formats score
   them instead).
6. **Lidarr** — Recyclarr doesn't support it; follow
   [TRaSH's Lidarr guide](https://trash-guides.info/Lidarr/) by hand if wanted.
7. **Seerr** — Settings → General → *Enable Proxy Support* (it sits behind
   the Cloudflare tunnel), and point its Sonarr/Radarr servers at the synced
   profiles.

### Monitoring (Prometheus + Grafana)

[hosts/mediaserver/monitoring.nix](hosts/mediaserver/monitoring.nix):
exporters (node, systemd, NVIDIA GPU, Sonarr/Radarr/Lidarr/Prowlarr via
exportarr, WireGuard) → Prometheus on `127.0.0.1:9090` (30 days of history) →
Grafana on **http://10.1.1.5:3000**, LAN only — not exposed through the
Cloudflare tunnel.

- Login `admin`; the initial password is the `grafana-admin-password` sops
  secret (`sops decrypt secrets/mediaserver.yaml`). It only applies on
  Grafana's first start — change it in the UI afterwards.
- Pre-provisioned dashboards: *Node Exporter Full* (CPU, RAM, disks,
  temperatures, network), *Sonarr v3*, *Radarr v3*. More can be imported by
  ID in the UI (Dashboards → New → Import); pick the `prometheus` datasource.
- No alerting is configured.

### Jellyfin transcoding on the GTX 970M (Maxwell)

The 970M has hard limits TRaSH-Guides' Jellyfin recommendations don't account
for. After first boot, in Jellyfin → Dashboard → Playback → Transcoding:

- **Hardware acceleration**: NVIDIA NVENC
- **Enable hardware decoding for**: H.264, VP9, VC-1, MPEG-2 (8-bit only)
- **Enable hardware encoding**: ✅
- **Hardware encoding codecs**: H.264 **only** (uncheck HEVC, AV1)
- **Disable**: HEVC 10-bit decode, anything AV1

Most x265/HEVC content in your library will hardware-decode but CPU-encode.
For a small library this is fine; for many simultaneous remote streams,
consider direct-play presets per device instead of transcoding.

## NAS (cargo)

A LincPlus LincStation N2 at **10.1.1.6**. NixOS runs from the built-in
128 GB eMMC. [hosts/nas/configuration.nix](hosts/nas/configuration.nix)
enables [nixos-modules/nas.nix](nixos-modules/nas.nix).

| Drive | Mounted at | Shares |
| --- | --- | --- |
| 2x NVMe, btrfs RAID 1 (label `mirror`) | `/data/mirror` | `shared`, personal folders |
| Later: 6x HDD on an M.2-to-6x-SATA adapter | `/data/pool` | see *Adding the HDD array* |

- **The mirror** keeps every block on both NVMe drives, with checksums. A
  monthly scrub repairs a bad copy from the good one.
- **Snapshots:** btrbk snapshots `files` every Sunday at 04:00 and keeps the
  last 4, in the mirror's `backups` subvolume (see *NVMe snapshots*).
- **People:** `nako` and `lako` are share-only accounts (no login to cargo).
  Each sees `shared` and a private folder named after them
  (`/data/mirror/files/home/<name>`); nobody else can open it over the
  network. Root on cargo can (`sudo`). Add a person in `people` in
  [hosts/nas/configuration.nix](hosts/nas/configuration.nix), rebuild, then
  set their password. `admin` logs in to cargo but has no share access.
- **Samba** serves the shares over SMB3, only to 10.1.1.0/24. Windows finds
  the NAS under *Network* through wsdd.
- **smartd** runs a short self-test every day and a long one every Saturday.
  It skips spun-down HDDs rather than waking them.

Samba refuses to start while any share's drive is missing, so nothing gets
written to the eMMC by mistake. The drives are mounted `nofail`, so the
machine still boots and you can SSH in to fix it.

### Installing NixOS on the N2's eMMC

This N2 came with Unraid installed on the eMMC itself (GRUB on the ESP,
Unraid on a ZFS partition); installing NixOS replaces it. The eMMC's
partitions are declared in [hosts/nas/disk-config.nix](hosts/nas/disk-config.nix)
(disko), so both install paths below partition it the same way: a 1 GiB
`/boot` and the rest as `/`, with no swap partition (the config uses zram,
which spares the eMMC).

**disko erases the disk named in `disk-config.nix`.** It must be the eMMC's
`/dev/disk/by-id/mmc-...` name, so it can never hit an NVMe or SATA drive.
The build refuses to run until it is set.

#### Remote install from Unraid (nixos-anywhere)

Unraid's kernel can't `kexec`, so nixos-anywhere can't switch it into an
installer by itself. Instead, Unraid's own GRUB boots a NixOS netboot
installer ([hosts/installer](hosts/installer/configuration.nix)) that runs
entirely from RAM, gets an address by DHCP and accepts root SSH with the
desktop key. nixos-anywhere then partitions the eMMC and installs. Run the
build and install steps from holodeck (or any Linux machine with Nix).

1. Unraid: enable SSH (*Settings → Management Access*), add your key, and set
   `emmc` in `disk-config.nix` to the `mmc-...` link that points at
   `mmcblk0` itself (`ls -l /dev/disk/by-id/ | grep mmcblk0`).
2. Build the installer and copy its kernel and initrd next to Unraid's
   (Unraid's `/boot` is the ZFS dataset `flash/boot`, which GRUB reads):
   ```
   nix build path:/etc/nixos#nixosConfigurations.installer.config.system.build.{kernel,netbootRamdisk,netbootIpxeScript}
   ssh root@<unraid-ip> mkdir -p /boot/nixos-installer
   scp result/bzImage result-1/initrd root@<unraid-ip>:/boot/nixos-installer/
   cat result-2/netboot.ipxe   # the kernel command line (init=...) to copy
   ```
3. On Unraid, add a GRUB entry above the Unraid ones in `/boot/grub/grub.cfg`,
   using the `init=...` line from `netboot.ipxe`, and make it the default:
   ```
   menuentry 'NixOS installer' {
     linux /boot@/nixos-installer/bzImage init=/nix/store/...-nixos-system-nixos-installer-.../init initrd=initrd panic=30 ...
     initrd /boot@/nixos-installer/initrd
   }
   ```
   Reboot. The N2 comes back at its Unraid address (DHCP, same MAC) as
   `nixos-installer`; drop the old host key with `ssh-keygen -R <ip>`.
4. Install. `--phases disko,install` skips the kexec step; `--no-reboot` keeps
   the installer running so you can finish up:
   ```
   nix run github:nix-community/nixos-anywhere -- \
     --flake path:/etc/nixos#nas \
     --phases disko,install \
     --generate-hardware-config nixos-generate-config /etc/nixos/hosts/nas/hardware-configuration.nix \
     --no-reboot \
     root@<ip>
   ```
5. Still in the installer: put the repo and the generated hardware file on the
   new system, check the firmware boot order, then reboot:
   ```
   ssh root@<ip> 'git clone https://github.com/nrkzn/NixConfigs.git /mnt/etc/nixos'
   scp /etc/nixos/hosts/nas/hardware-configuration.nix root@<ip>:/mnt/etc/nixos/hosts/nas/
   ssh root@<ip> "nixos-enter --root /mnt -c 'chown -R admin:users /etc/nixos'"
   ssh root@<ip> efibootmgr   # Linux Boot Manager must be first in BootOrder
   ssh root@<ip> reboot
   ```
   If you can't type on the box (no screen), make sudo passwordless for the
   install (`security.sudo.wheelNeedsPassword = false`); afterwards, run
   `sudo passwd admin` over SSH **before** removing that line again.
6. The N2 comes up as `cargo` at 10.1.1.6: `ssh admin@10.1.1.6`. From then
   on, rebuild as on the other hosts
   (`sudo nixos-rebuild switch --flake path:/etc/nixos`).

If the N2 doesn't come back, you need a screen on its HDMI port to see why.

#### Install from a USB stick

Needs an HDMI screen, a USB keyboard and a wired LAN connection.

1. Write the NixOS **minimal** ISO (x86_64) to a USB stick. Pull the Unraid
   stick out of the N2 so it can't boot first.
2. Boot the N2 from the NixOS stick: enter the firmware setup (usually `Del`)
   or the boot menu (usually `F7`). In setup, disable Secure Boot (systemd-boot
   isn't signed) and make sure eMMC isn't disabled.
3. Fetch this repo and find the eMMC's by-id name, as in step 2 above
   (`ls -l /dev/disk/by-id/ | grep mmcblk0`). Set `emmc` in
   `hosts/nas/disk-config.nix` to it:
   ```
   sudo -i
   nix-shell -p git
   git clone https://github.com/nrkzn/NixConfigs.git /tmp/NixConfigs
   nano /tmp/NixConfigs/hosts/nas/disk-config.nix
   ```
4. Partition, format and mount the eMMC. **This erases it.**
   ```
   nix --experimental-features "nix-command flakes" run github:nix-community/disko/latest -- \
     --mode destroy,format,mount /tmp/NixConfigs/hosts/nas/disk-config.nix
   ```
5. Move the repo onto the new system and generate the hardware file. Leave
   out filesystems; disko defines them:
   ```
   mkdir -p /mnt/etc && mv /tmp/NixConfigs /mnt/etc/nixos
   nixos-generate-config --root /mnt --no-filesystems --show-hardware-config \
     > /mnt/etc/nixos/hosts/nas/hardware-configuration.nix
   ```
6. Install, then set the user's password:
   ```
   nixos-install --flake path:/mnt/etc/nixos#nas
   nixos-enter --root /mnt -c 'passwd admin'
   nixos-enter --root /mnt -c 'chown -R admin:users /etc/nixos'
   ```
7. Remove the USB stick and reboot. If the N2 doesn't find the eMMC, choose
   *Linux Boot Manager* (or the eMMC) as the first boot entry in the firmware.
   It comes up at 10.1.1.6: `ssh admin@10.1.1.6`. Commit and push the
   `disk-config.nix` change from there.

### Setting up the drives

1. Install NixOS on the eMMC, as above.
2. Find the drives by model and serial: `ls -l /dev/disk/by-id/`. Then format
   them. **This erases them.**
   ```
   sudo mkfs.btrfs -L mirror -d raid1 -m raid1 \
     /dev/disk/by-id/nvme-FIRST /dev/disk/by-id/nvme-SECOND
   ```
   Reboot, or run `sudo systemctl start data-mirror.mount mirror-subvolumes nas-share-dirs samba-smbd`.
3. Give each person a Samba password: `sudo smbpasswd -a nako`. The same
   command changes it later. Samba can't make people change it themselves,
   so either pick a strong one and give it to them, or let them type their
   own into that prompt.
4. Connect from a client: open `\\10.1.1.6` in File Explorer, sign in and tick
   *Remember my credentials*; or `smb://10.1.1.6` on macOS and Linux.

### NVMe snapshots

`files` and `backups` are btrfs subvolumes on the mirror, created at boot by
`mirror-subvolumes.service`. Every Sunday at 04:00, btrbk takes a read-only
snapshot of `files` into `/data/mirror/backups` and keeps the last 4.
`backups` is root-only and isn't shared, and btrbk never snapshots it.

Snapshots undo deletions and overwrites. They are not a backup: they live on
the same filesystem, so losing the mirror loses them too.

```
sudo btrbk list snapshots
sudo btrbk run                          # take a snapshot now
sudo cp -a /data/mirror/backups/files.20261227T0400/some/file /data/mirror/files/some/
```

If `files` or `backups` already exists as a plain folder (for example from
an earlier build), `mirror-subvolumes` stops with an error rather than touch
it. Convert it by hand (shown for `files`):
```
sudo systemctl stop samba-smbd
sudo mv /data/mirror/files /data/mirror/files.old
sudo btrfs subvolume create /data/mirror/files
sudo cp -a --reflink=always /data/mirror/files.old/. /data/mirror/files/
sudo rm -rf /data/mirror/files.old
sudo systemctl restart mirror-subvolumes nas-share-dirs samba-smbd
```

### A failed NVMe drive

The mirror won't mount on its own with a drive missing, so Samba stays down.
Mount it degraded, then swap in the new drive. Get the dead drive's devid
from `btrfs filesystem show /data/mirror`.
```
sudo mount -o degraded,noatime /dev/disk/by-label/mirror /data/mirror
sudo btrfs replace start <devid> /dev/disk/by-id/nvme-NEW /data/mirror
sudo btrfs replace status /data/mirror
sudo btrfs balance start -dconvert=raid1,soft -mconvert=raid1,soft /data/mirror
```
The balance turns any blocks written while degraded back into two copies.
Then reboot, or run `sudo systemctl restart samba-smbd`.

### Adding the HDD array

The plan is six HDDs on an M.2-to-6x-SATA adapter in a free NVMe slot,
pooled with mergerfs at `/data/pool`, optionally with a SATA SSD in front
as a write cache. The module already supports this; it is switched off until
the drives exist.

- **mergerfs** shows all the HDDs as one folder. Each file lives whole on one
  disk, so disks can be of different sizes.
- **No parity or mirroring.** A dead HDD loses every file stored on it. The
  other disks' files are unaffected and stay readable. Keep anything you
  can't lose on the NVMe mirror, or back it up elsewhere.
- **The cache (optional):** new files land on the SSD first. Every night at 02:00, files
  not changed for 7 days move to the HDDs, keeping their path. Once the SSD
  is under 50 GB free, new files go straight to the HDDs.
- **HDDs spin down** after 30 minutes idle.

To switch it on:

1. Format each HDD:
   ```
   sudo mkfs.ext4 -m 0 -L data1 /dev/disk/by-id/ata-...     # ... up to data6
   ```
2. In [hosts/nas/configuration.nix](hosts/nas/configuration.nix), uncomment
   `myNixOS.nas.array` and the HDD `fileSystems` entries. List only the disks
   that are installed: the pool won't mount with one missing. You can start
   with fewer and add more later.
3. For the cache, put an SSD in a SATA bay, format it
   (`sudo mkfs.ext4 -m 0 -L cache /dev/disk/by-id/ata-...`) and uncomment
   the `/mnt/cache` mount and `cacheDisk`. Without one, leave both commented.
   Add a share for the pool, e.g. `media` at `/data/pool/media`.
4. Rebuild.

Later changes:

- **Another disk:** format it as `dataN`, add a `fileSystems` entry and
  `dN = "/mnt/diskN";`, then rebuild. New files start landing on it.
- **A failed disk:** its files are gone. Remove its entries from the config
  and rebuild so the pool mounts again with the remaining disks. Add a
  replacement as a new disk.

## Homeserver (bridge)

A Lenovo ThinkCentre (Core i5-7500T, 16 GB, 480 GB SATA SSD) at **10.1.1.3**. It takes over holodeck's media stack
and adds Home Assistant, Vaultwarden and Authelia (single sign-on).
[hosts/homeserver/configuration.nix](hosts/homeserver/configuration.nix)
has the overview.

| What | Runs as | LAN | Public (Cloudflare tunnel) | Login |
| --- | --- | --- | --- | --- |
| Authelia | container `auth` | — | `auth.kozian.cloud` | portal + OIDC provider |
| Vaultwarden | container `vault` | — | `vault.kozian.cloud` | master password or "single sign-on"; `/admin` behind Authelia (admins, 2FA) |
| Home Assistant | container `hass` (host network) | `:8123` | `ha.kozian.cloud` | HA login or "Authelia" |
| Jellyfin | host | `:8096` | `watch.kozian.cloud` | Jellyfin login; web: SSO plugin |
| Seerr | host | `:5055` | `holo.kozian.cloud` | behind Authelia |
| Mail (Roundcube webmail) | host | `:8025` (SMTP `:25`) | **never** | Authelia user + password |
| *arrs, Transmission, Grafana | host | their ports | **never** | LAN only |

- **Why some apps aren't fully behind Authelia:** a forward-auth login page
  breaks the Bitwarden, Home Assistant and Jellyfin apps. Those apps do
  their own login and offer Authelia through OIDC instead.
- **Media** lives on cargo (`/data/mirror/media`, NFSv4), mounted at
  `/data/media`. App state (SQLite, Jellyfin metadata) stays on the local
  SSD in `/var/lib/nixarr`. If cargo is down, bridge still boots and only
  the media services stay stopped.
- **The media stack runs on the host, not in a container:** Nixarr's VPN
  builds its own network namespace and Jellyfin needs the iGPU; both are
  fragile inside nspawn.
- Container state is under `/var/lib/nixos-containers/<name>/`. Shell into
  one with `sudo nixos-container root-login auth` (or `vault`, `hass`).

### Installing

1. **Cargo first:** rebuild it so it exports `/data/mirror/media` over NFS
   (to 10.1.1.3 only).
2. **Netboot the installer (headless).** The ThinkCentre network-boots the
   repo's RAM-only installer ([hosts/installer](hosts/installer/configuration.nix))
   from holodeck with pixiecore. It only answers PXE clients (proxyDHCP),
   so the FRITZ!Box keeps handing out addresses. Secure Boot must be off and
   network boot on; both were already set on this unit. On holodeck:
   ```
   mkdir -p /tmp/pxe && cd /tmp/pxe
   for a in kernel netbootRamdisk netbootIpxeScript; do
     nix build --no-write-lock-file -o $a path:/etc/nixos#nixosConfigurations.installer.config.system.build.$a
   done
   nix build -o pixiecore nixpkgs#pixiecore
   sudo nft insert rule inet nixos-fw input-allow iifname enp3s0 udp dport '{ 67, 69, 4011 }' accept
   sudo nft insert rule inet nixos-fw input-allow iifname enp3s0 tcp dport 8081 accept
   sudo ./pixiecore/bin/pixiecore boot kernel/bzImage netbootRamdisk/initrd --port 8081 --status-port 8082 \
     --cmdline "$(sed -n 's/^kernel bzImage //p' netbootIpxeScript/netboot.ipxe | sed -e 's/${cmdline}//' -e 's/initrd=initrd //')"
   ```
   Power the ThinkCentre on; with an empty disk it falls through to the
   network. It comes up as `nixos-installer` (DHCP) with root SSH for the
   desktop key. Stop pixiecore afterwards; a rebuild of holodeck (or
   `sudo systemctl reload nftables`) drops the two firewall rules.
3. **The host key is pre-generated**, so the secrets decrypt on first boot:
   `ssh-keygen -t ed25519 -N '' -f <dir>/etc/ssh/ssh_host_ed25519_key`, its
   `ssh-to-age` key is `&bridge` in `.sops.yaml`, and nixos-anywhere copies
   `<dir>` onto the machine with `--extra-files`. Keep `<dir>` out of the repo.
4. **Install** (this erases the disk in
   [disk-config.nix](hosts/homeserver/disk-config.nix)):
   ```
   nix run github:nix-community/nixos-anywhere -- \
     --flake path:/etc/nixos#homeserver --phases disko,install \
     --generate-hardware-config nixos-generate-config /etc/nixos/hosts/homeserver/hardware-configuration.nix \
     --extra-files <dir> --chown /etc/ssh 0:0 --no-reboot root@<installer-ip>
   ```
   Then, still in the installer: clone the repo to `/mnt/etc/nixos`, copy the
   hardware file (and the `flake.lock` used) there, `chown -R admin:users`
   it via `nixos-enter`, set the password
   (`ssh -t root@<ip> nixos-enter --root /mnt -c 'passwd admin'`) and reboot.
5. bridge comes up at 10.1.1.3: `ssh admin@10.1.1.3`.
6. **Your Authelia account.** Hash a password
   (`nix run nixpkgs#authelia -- crypto hash generate argon2`) and put it,
   with your email, into `authelia-users` (`sops secrets/homeserver.yaml`).
   Groups: `admins` (everything) and `users` (family: Jellyfin, Seerr,
   Vaultwarden SSO). Push, pull, rebuild.
7. **Home Assistant onboarding, on the LAN, before the tunnel exists:**
   open http://10.1.1.3:8123 and create the owner account. Whoever reaches
   an un-onboarded HA first becomes its owner.

### Cloudflare tunnel

```
nix-shell -p cloudflared
cloudflared tunnel login
cloudflared tunnel create bridge          # prints the UUID, writes <UUID>.json
sops set secrets/homeserver.yaml '["cloudflared-homeserver"]' "$(jq -Rs . < ~/.cloudflared/<UUID>.json)"
cloudflared tunnel route dns bridge auth.kozian.cloud
cloudflared tunnel route dns bridge vault.kozian.cloud
cloudflared tunnel route dns bridge ha.kozian.cloud
```
Set `tunnelId` in [hosts/homeserver/edge.nix](hosts/homeserver/edge.nix)
to the UUID and rebuild. `watch` and `holo` still point at holodeck's
tunnel until the migration below.

### Moving the media stack over from holodeck

1. On holodeck: `sudo systemctl stop jellyfin sonarr radarr lidarr prowlarr bazarr seerr shelfmark transmission`.
2. Copy the library to cargo through bridge's mount (hardlinks kept):
   `sudo rsync -aHAX --numeric-ids --info=progress2 nathan@10.1.1.5:/data/media/ /data/media/`.
   It's on the NVMe mirror for now, so check the library fits.
3. With bridge's media services stopped, copy the state and the VPN config:
   `/var/lib/nixarr/` (rsync as above) and `/etc/nixarr/wg.conf`
   (root:root, 0400). Rebuild bridge and check `systemctl --failed`; if an
   app can't read its state, its uid differs from holodeck's
   (`sudo chown -R <app>: /var/lib/nixarr/<app>`).
4. Move the public names: `cloudflared tunnel route dns -f bridge watch.kozian.cloud`
   (and `holo`), and add Seerr's Proxy Support setting as on holodeck.
5. Once everything works, retire holodeck. Move `recyclarr.nix`,
   `monitoring.nix` and `music-genres.*` from `hosts/mediaserver/` into
   `hosts/homeserver/` and drop the mediaserver host and its secrets.

### Mail

[hosts/homeserver/mail.nix](hosts/homeserver/mail.nix): a mailbox for every
Authelia user (`<user>@kozian.cloud`), with the same login and password as
Authelia. Webmail (Roundcube) at **http://10.1.1.3:8025**, LAN only; log in
as `nako`, not the full address.

- **Local only:** Postfix accepts mail from bridge, its containers and the
  LAN, and only for existing mailboxes. It refuses every other address,
  never sends anything out, and nothing reaches it from the internet.
- **Users:** the mailboxes and their passwords are made from the
  `authelia-users` secret (`mail-users.service`), so a new Authelia user gets
  a mailbox on the next rebuild, and a password change applies to both.
  `root@` and `postmaster@` go to `admin`.
- **Already sending:** Authelia (2FA codes, to the user who asked), Vaultwarden
  (invites: use the person's `@kozian.cloud` address), Grafana (alerts) and
  Home Assistant (`notify.mail`, to admin).

For anything set up in a web UI (Seerr, the *arrs' Connect → Email):

| Setting | Value |
|---|---|
| SMTP server | `127.0.0.1` (apps on bridge), `10.1.1.3` (other LAN machines) |
| Port | `25` |
| Encryption / TLS | none |
| Username, password | empty |
| From | e.g. `seerr@kozian.cloud` |
| To | a user's address, e.g. `admin@kozian.cloud` |

### Logging in with Authelia

- **Two-factor:** the first 2FA-protected visit (Vaultwarden admin, HA)
  asks you to register TOTP or a security key. The confirmation code is
  mailed to your local mailbox (see *Mail* above): http://10.1.1.3:8025.
- **Vaultwarden:** open `https://vault.kozian.cloud/admin` (Authelia
  login) and invite people by their `@kozian.cloud` address. The invite
  lands in their webmail; they create their account from its link (with
  "Use single sign-on" or email + master password). Signups are off.
- **Jellyfin:** install the *SSO Authentication* plugin (9p4) from its
  repository, then add an OIDC provider named `authelia`: endpoint
  `https://auth.kozian.cloud`, client ID `jellyfin`, secret from
  `sops decrypt --extract '["oidc-jellyfin-secret"]' secrets/homeserver.yaml`,
  scheme override `https`, roles `users`/`admins`, admin role `admins`,
  and tick *Disable Pushed Authorization* (the plugin authenticates
  differently there than at the token endpoint, which Authelia refuses).
  Web logins then go through `https://watch.kozian.cloud/sso/OID/start/authelia`.
  TV and phone apps keep using Jellyfin passwords (or Quick Connect).
- **Home Assistant:** the login page gets a "Authelia" option; Authelia
  `admins` become HA admins, `users` normal users.

## Adding a new module

1. Drop a new `.nix` file under `nixos-modules/` or `home-manager-modules/`.
2. Give it an `myNixOS.<name>.enable` / `myHomeManager.<name>.enable` option.
3. Wrap config in `lib.mkIf config.myNixOS.<name>.enable { … }`.
4. Enable it from the relevant host file.

No need to touch `flake.nix` — the importer picks it up automatically.

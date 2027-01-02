{
  config,
  pkgs,
  lib,
  ...
}: let
  # The homeserver (bridge) that mounts /data/mirror/media over NFS, and the
  # uid/gid every file in the export gets (all_squash): bridge's `media`
  # user (989) and `media` group (169, pinned by Nixarr). Only numbers here:
  # cargo has neither, and bridge's media services can write regardless of
  # their own uid because the server squashes them to this one.
  homeserverIp = "10.1.1.3";
  mediaUid = 989;
  mediaGid = 169;
in {
  # LincPlus LincStation N2: Intel N100, 16 GB RAM, 128 GB eMMC (system
  # disk), 4x M.2 NVMe (PCIe 3.0 x1), 2x 2.5" SATA SSD bays, 1x 10GbE
  # (Aquantia AQC113C, in-kernel `atlantic` driver).
  #
  # Drives: NVMe slots 1-2 = btrfs RAID 1 mirror, a third NVMe slot =
  # M.2-to-6x-SATA adapter for the HDD array (later). The SATA bays are empty
  # (an SSD there can become the array's cache).
  #
  imports = [
    # Generated on the machine (with --no-filesystems) and gitignored.
    ./hardware-configuration.nix
    # eMMC partitions and the / and /boot mounts (disko).
    ./disk-config.nix
  ];

  # --------------------------------------------------------------------------
  # eMMC system disk (/dev/mmcblk0). Make sure the eMMC driver is in the
  # initrd even if nixos-generate-config misses it, or the root fs won't be
  # found at boot.
  # --------------------------------------------------------------------------
  boot.initrd.availableKernelModules = ["sdhci_pci" "mmc_block" "nvme" "ahci"];

  # eMMC wears out with writes, and is slow at them: no swap partition on it
  # (compressed swap in RAM instead), weekly TRIM. `/` is mounted noatime
  # (disk-config.nix).
  zramSwap.enable = true;
  services.fstrim.enable = true;

  myNixOS = {
    core.enable = true;
    boot.enable = true;
    users = {
      enable = true;
      name = "admin";
    };
    ssh.enable = true;
    serverBase.enable = true;

    networking = {
      enable = true;
      hostName = "cargo";
    };

    nas = {
      enable = true;

      # Share-only accounts (no login to cargo). Each gets a private folder
      # under homesPath, and all of them can use `shared`. New person: add the
      # name, rebuild, then `sudo smbpasswd -a <name>`.
      people = ["nako" "lako"];
      homesPath = "/data/mirror/files/home";

      shares = {
        shared = {
          path = "/data/mirror/files/shared";
          comment = "Shared by everyone (NVMe mirror)";
        };
      };

      # HDD array — off until the drives are in (see "Adding the HDD array"
      # in README.md). Six HDDs on the M.2-to-6x-SATA adapter, pooled with
      # no parity. List only the disks that are installed: the pool won't
      # mount with one missing. cacheDisk needs an SSD in a SATA bay,
      # formatted and mounted as /mnt/cache (see fileSystems below).
      #
      # array = {
      #   dataDisks = {
      #     d1 = "/mnt/disk1";
      #     d2 = "/mnt/disk2";
      #     d3 = "/mnt/disk3";
      #     d4 = "/mnt/disk4";
      #     d5 = "/mnt/disk5";
      #     d6 = "/mnt/disk6";
      #   };
      #   cacheDisk = "/mnt/cache";
      # };
    };
  };

  # --------------------------------------------------------------------------
  # Drives, mounted by filesystem label so they survive being moved to
  # another slot. They live here rather than in hardware-configuration.nix
  # (which gets regenerated). Formatting commands are in README.md.
  #
  # `nofail`: a dead drive must not stop boot (and SSH). Samba (and the
  # array, once enabled) refuse to start until every drive is mounted, so
  # nothing gets written to the eMMC through an empty mount point.
  # --------------------------------------------------------------------------
  fileSystems = let
    disk = label: {
      device = "/dev/disk/by-label/${label}";
      fsType = "ext4";
      options = ["nofail" "noatime" "x-systemd.device-timeout=30s"];
    };
  in {
    # The two NVMe drives as one btrfs RAID 1: every block on both drives,
    # checksummed, so a scrub repairs a bad copy from the good one. With a
    # drive dead it won't mount on its own; see README.md for the recovery.
    "/data/mirror" = {
      device = "/dev/disk/by-label/mirror";
      fsType = "btrfs";
      options = ["nofail" "noatime" "compress=zstd:1" "x-systemd.device-timeout=30s"];
    };

    # A SATA SSD as the HDD array's cache, if one goes back in. Don't leave
    # this mount in without the drive: Samba waits for every share's drive.
    # "/mnt/cache" = disk "cache";

    # HDDs, once installed (uncomment with myNixOS.nas.array above):
    # "/mnt/disk1" = disk "data1";
    # "/mnt/disk2" = disk "data2";
    # "/mnt/disk3" = disk "data3";
    # "/mnt/disk4" = disk "data4";
    # "/mnt/disk5" = disk "data5";
    # "/mnt/disk6" = disk "data6";
  };

  # A two-drive btrfs can miss its mount at boot: udev checks both NVMes in
  # parallel, marks the first "not ready" before the second has registered,
  # and its re-check of waiting drives runs too early to catch it. If
  # by-label/mirror points at that drive, the mount times out. Once udev has
  # settled, re-check any btrfs drive still marked not ready.
  systemd.services.mirror-ready = {
    description = "Re-check the NVMe mirror's drives before mounting it";
    wantedBy = ["data-mirror.mount"];
    before = ["data-mirror.mount"];
    after = ["systemd-udev-trigger.service"];
    unitConfig.DefaultDependencies = false;
    path = [config.systemd.package];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      udevadm settle --timeout=20 || true
      udevadm trigger --action=change --subsystem-match=block --property-match=ID_BTRFS_READY=0
      udevadm settle --timeout=10 || true
    '';
  };

  # Monthly btrfs scrub of the mirror: reads every block on both NVMe drives
  # and rewrites any copy that fails its checksum from the other one.
  services.btrfs.autoScrub = {
    enable = true;
    fileSystems = ["/data/mirror"];
    interval = "monthly";
  };

  # --------------------------------------------------------------------------
  # Weekly read-only snapshots of the `files` subvolume, the last 4 kept, in
  # the `backups` subvolume (/data/mirror/backups, root-only, not shared).
  # `backups` itself is never snapshotted. Snapshots undo deletions,
  # overwrites and ransomware on the share, not losing both NVMe drives:
  # they live on the same filesystem.
  #
  #   sudo btrbk list snapshots       # what exists
  #   sudo btrbk -n run               # dry run: what would be created/deleted
  #
  # Restore by copying out of a snapshot, e.g.
  #   sudo cp -a /data/mirror/backups/files.20261227T0400/some/file /data/mirror/files/some/
  # --------------------------------------------------------------------------
  services.btrbk.instances.mirror = {
    onCalendar = "Sun *-*-* 04:00:00";
    settings = {
      timestamp_format = "long";
      # btrbk's default keeps every snapshot forever; this keeps the newest
      # plus one per week for 4 weeks.
      snapshot_preserve_min = "latest";
      snapshot_preserve = "4w";
      volume."/data/mirror" = {
        snapshot_dir = "backups";
        subvolume.files = {};
      };
    };
  };

  systemd.services.btrbk-mirror = {
    unitConfig.RequiresMountsFor = ["/data/mirror"];
    # Run as root rather than the module's `btrbk` user, which can't enter
    # the root-only `backups` subvolume.
    serviceConfig = {
      User = lib.mkForce "root";
      Group = lib.mkForce "root";
    };
  };

  # btrbk can only snapshot subvolumes, so `files` must be a subvolume
  # rather than a plain directory; `backups` is one too, so its snapshots
  # never end up in anything else. `media` (the homeserver's library, NFS)
  # is its own subvolume so btrbk never snapshots it: a snapshot would keep
  # every deleted torrent on disk for 4 weeks. Created before nas-share-dirs
  # would mkdir `files`. Refuses to touch any that exists as a plain directory.
  systemd.services.mirror-subvolumes = {
    description = "Create the files, backups and media btrfs subvolumes on the NVMe mirror";
    before = ["nas-share-dirs.service" "btrbk-mirror.service" "nfs-server.service"];
    requiredBy = ["nas-share-dirs.service" "btrbk-mirror.service" "nfs-server.service"];
    unitConfig.RequiresMountsFor = ["/data/mirror"];
    path = [pkgs.btrfs-progs];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      for sv in files backups media; do
        p=/data/mirror/$sv
        if btrfs subvolume show "$p" >/dev/null 2>&1; then
          continue
        elif [ -e "$p" ]; then
          echo "$p exists but is not a btrfs subvolume; see README.md (NVMe snapshots)" >&2
          exit 1
        fi
        btrfs subvolume create "$p"
      done
      chmod 0700 /data/mirror/backups
      # Owned by the homeserver's `media` uid/gid; the export squashes every
      # client user to it (see below).
      chown ${toString mediaUid}:${toString mediaGid} /data/mirror/media
      chmod 0775 /data/mirror/media
    '';
  };

  # --------------------------------------------------------------------------
  # NFS export of the media library to the homeserver (bridge, 10.1.1.3),
  # which runs Jellyfin and the *arr stack and mounts it at /data/media.
  # NFSv4 only (one TCP port, 2049). `all_squash` maps every client user to
  # the `media` uid/gid, so whatever Sonarr, Transmission or Jellyfin write
  # ends up media:media, and hardlinks between torrents/ and library/ work
  # (same export, same filesystem). SQLite state stays local on bridge.
  #
  # Will move to /data/pool/media once the HDD array exists.
  # --------------------------------------------------------------------------
  services.nfs = {
    server = {
      enable = true;
      exports = ''
        /data/mirror/media ${homeserverIp}(rw,sync,no_subtree_check,all_squash,anonuid=${toString mediaUid},anongid=${toString mediaGid})
      '';
    };
    settings.nfsd = {
      vers3 = false;
      vers4 = true;
      "vers4.0" = false;
      "vers4.1" = true;
      "vers4.2" = true;
    };
  };

  # Never export the empty mount point (on the eMMC) if the mirror is missing.
  systemd.services.nfs-server.unitConfig.RequiresMountsFor = ["/data/mirror"];

  # --------------------------------------------------------------------------
  # Fixed LAN address, next to holodeck (10.1.1.5) and also outside the
  # FRITZ!Box's DHCP range. No interface-name, so the profile binds to the
  # N2's single 10GbE port whatever the kernel names it.
  # --------------------------------------------------------------------------
  networking.networkmanager = {
    ensureProfiles.profiles.lan = {
      connection = {
        id = "lan";
        type = "ethernet";
        autoconnect = true;
        autoconnect-priority = 100;
      };
      ipv4 = {
        method = "manual";
        address1 = "10.1.1.6/24,10.1.1.1"; # address/prefix,gateway
        dns = "10.1.1.1;";
      };
      ipv6.method = "auto";
    };
    # Don't auto-create a DHCP "Wired connection 1" next to the profile above.
    settings.main.no-auto-default = "*";
  };

  time.timeZone = "America/New_York";

  # Only SSH is open globally (myNixOS.ssh); the NAS module opens Samba to
  # the LAN subnet only.
  networking.firewall.allowedTCPPorts = [];
  networking.firewall.allowedUDPPorts = [];
  networking.firewall.extraInputRules = ''
    ip saddr ${homeserverIp} tcp dport 2049 accept comment "NFSv4 media export (homeserver only)"
  '';

  environment.systemPackages = with pkgs; [
    rsync
  ];

  system.stateVersion = "25.11";
}

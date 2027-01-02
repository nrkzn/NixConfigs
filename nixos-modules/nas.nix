{
  config,
  pkgs,
  lib,
  ...
}: let
  cfg = config.myNixOS.nas;
  arr = cfg.array;

  arrayEnabled = arr.dataDisks != {};
  cacheEnabled = arrayEnabled && arr.cacheDisk != null;

  dataPaths = lib.attrValues arr.dataDisks;
  sharePaths = lib.mapAttrsToList (_: s: s.path) cfg.shares;

  homesEnabled = cfg.homesPath != null && cfg.people != [];
  # Everything Samba serves; it won't start until all of it is mounted.
  servedPaths = sharePaths ++ lib.optional homesEnabled cfg.homesPath;

  # With a cache, the mover needs a view of the HDDs alone to move files into.
  hddPool = "/mnt/hdd-pool";

  mergerfsOptions = create: branches:
    [
      "nofail"
      "allow_other"
      "fsname=mergerfs"
      "category.create=${create}"
      "minfreespace=${arr.minFreeSpace}"
      "moveonenospc=true"
      "cache.files=off"
      "dropcacheonclose=true"
      "func.getattr=newest"
    ]
    # Require every branch: with one missing, the pool stays unmounted rather
    # than silently writing to the eMMC through the empty mount point.
    ++ map (p: "x-systemd.requires-mounts-for=${p}") branches;

  shareType = lib.types.submodule {
    options = {
      path = lib.mkOption {
        type = lib.types.str;
        description = "Directory to share. Its filesystem must be mounted for Samba to start.";
      };
      comment = lib.mkOption {
        type = lib.types.str;
        default = "";
      };
      readOnly = lib.mkOption {
        type = lib.types.bool;
        default = false;
      };
      browseable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Listed when browsing the server. Hidden shares still open by name (\\\\<ip>\\<share>).";
      };
    };
  };
in {
  options = {
    myNixOS.nas = {
      enable = lib.mkEnableOption "NAS: Samba shares, plus an optional mergerfs HDD pool with an SSD cache";

      lanSubnet = lib.mkOption {
        type = lib.types.str;
        default = "10.1.1.0/24";
        description = "The only subnet allowed to reach the shares (firewall and Samba).";
      };

      users = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [config.myNixOS.users.name];
        defaultText = lib.literalExpression "[config.myNixOS.users.name]";
        description = ''
          Users added to the `nas` group, which owns the shares. Each still
          needs a Samba password: `sudo smbpasswd -a <user>`.
        '';
      };

      people = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        example = ["anna" "ben"];
        description = ''
          Share-only accounts: they can use the shares but can't log in to the
          machine (no shell, no SSH). Each is in the `nas` group, so it can
          use every share, and gets a private folder under `homesPath`. Set
          each one's password with `sudo smbpasswd -a <name>`.
        '';
      };

      homesPath = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "/data/mirror/files/home";
        description = ''
          Where the private folders of `people` live, one per person. Samba's
          `homes` share serves them: each person sees only their own folder,
          named after them. Null = no private folders.
        '';
      };

      shares = lib.mkOption {
        type = lib.types.attrsOf shareType;
        default = {};
        description = "Samba shares, by share name.";
      };

      array = {
        dataDisks = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = {};
          example = {
            d1 = "/mnt/disk1";
            d2 = "/mnt/disk2";
          };
          description = ''
            Name -> mount point of each HDD; each is a mergerfs branch.
            Empty = no array. List only installed disks: the pool won't mount
            with one missing. There is no parity: a dead disk loses the files
            on it (the other disks' files are unaffected).
          '';
        };

        cacheDisk = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "/mnt/cache";
          description = ''
            Mount point of an SSD put in front of the HDDs. New files land on
            it first; a nightly mover shifts files untouched for
            `cacheMoveAfterDays` onto the HDDs.
          '';
        };

        cacheMoveAfterDays = lib.mkOption {
          type = lib.types.ints.positive;
          default = 7;
          description = "Move files from the cache to the HDDs once unmodified this many days.";
        };

        poolPath = lib.mkOption {
          type = lib.types.str;
          default = "/data/pool";
          description = "Where the mergerfs pool (cache + HDDs) is mounted.";
        };

        minFreeSpace = lib.mkOption {
          type = lib.types.str;
          default = "50G";
          description = ''
            mergerfs stops placing new files on a branch with less free space
            than this. With a cache, it's also what makes writes overflow to
            the HDDs once the cache is full.
          '';
        };

      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      assertions = [
        {
          assertion = arr.cacheDisk == null || arrayEnabled;
          message = "myNixOS.nas.array.cacheDisk needs HDD data disks to cache for.";
        }
      ];

      environment.systemPackages = with pkgs; [
        nvme-cli # `nvme smart-log /dev/nvme0` for wear and temperature
        hdparm
      ];

      # Spin idle HDDs down after 30 minutes (hdparm -S 241). Matches only
      # rotational disks; SSDs aren't touched.
      services.udev.extraRules = ''
        ACTION=="add|change", KERNEL=="sd[a-z]*", ATTR{queue/rotational}=="1", RUN+="${pkgs.hdparm}/bin/hdparm -S 241 /dev/%k"
      '';

      # SMART: daily short self-test, weekly long one. `-n standby,q` skips
      # checks on a spun-down HDD instead of waking it. Failures go to the
      # journal and logged-in terminals (no mail is set up).
      services.smartd = {
        enable = true;
        defaults.autodetected = "-a -o on -S on -n standby,q -s (S/../.././02|L/../../6/03) -W 4,45,55";
      };

      # ----------------------------------------------------------------------
      # Shares are owned by the `nas` group; setgid directories keep new files
      # in it, so every user in the group can edit what the others write.
      # Created by a unit ordered after the mounts, not by tmpfiles (which can
      # run before a `nofail` mount and create the folders underneath it).
      # ----------------------------------------------------------------------
      users.groups.nas = {};
      users.users =
        lib.genAttrs cfg.users (_: {extraGroups = ["nas"];})
        # System users: no home, shell is nologin, no password, so no login of
        # any kind. Samba keeps its own passwords (smbpasswd).
        // lib.genAttrs cfg.people (_: {
          isSystemUser = true;
          group = "nas";
          description = "NAS share user";
        });

      systemd.services.nas-share-dirs = {
        description = "Create NAS share directories";
        wantedBy = ["multi-user.target"];
        before = ["samba-smbd.service"];
        unitConfig.RequiresMountsFor = servedPaths;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script =
          lib.concatMapStrings (p: ''
            mkdir -p ${lib.escapeShellArg p}
            chgrp nas ${lib.escapeShellArg p}
            chmod 2775 ${lib.escapeShellArg p}
          '')
          sharePaths
          # Private folders: only the owner (and root) can open them.
          + lib.optionalString homesEnabled (''
              mkdir -p ${lib.escapeShellArg cfg.homesPath}
              chown root:nas ${lib.escapeShellArg cfg.homesPath}
              chmod 0751 ${lib.escapeShellArg cfg.homesPath}
            ''
            + lib.concatMapStrings (n: let
              dir = lib.escapeShellArg "${cfg.homesPath}/${n}";
            in ''
              mkdir -p ${dir}
              chown ${n}:nas ${dir}
              chmod 0700 ${dir}
            '')
            cfg.people);
      };

      # ----------------------------------------------------------------------
      # Samba — SMB3 only, LAN only, named users only (no guest access).
      # NetBIOS (nmbd) is off; Windows finds the NAS via wsdd instead, and
      # everything else can connect to \\<ip>\<share> / smb://<ip>/<share>.
      # ----------------------------------------------------------------------
      services.samba = {
        enable = true;
        openFirewall = false;
        nmbd.enable = false;
        winbindd.enable = false;
        settings =
          {
            global = {
              "server string" = config.networking.hostName;
              "server role" = "standalone server";
              "server min protocol" = "SMB3";
              "map to guest" = "never";
              "hosts allow" = "${cfg.lanSubnet} 127.0.0.1 ::1";
              "hosts deny" = "0.0.0.0/0";
              "disable netbios" = "yes";
              "smb ports" = "445";

              # No printers
              "load printers" = "no";
              "printing" = "bsd";
              "printcap name" = "/dev/null";
              "disable spoolss" = "yes";

              # macOS clients: Finder metadata, resource forks
              "vfs objects" = "catia fruit streams_xattr";
              "fruit:metadata" = "stream";
              "fruit:posix_rename" = "yes";
              "fruit:veto_appledouble" = "no";
              "fruit:wipe_intentionally_left_blank_rfork" = "yes";
              "fruit:delete_empty_adfiles" = "yes";
            };
          }
          // lib.mapAttrs (_: s: {
            inherit (s) path comment;
            "read only" =
              if s.readOnly
              then "yes"
              else "no";
            "browseable" =
              if s.browseable
              then "yes"
              else "no";
            "valid users" = "@nas";
            "force group" = "nas";
            "create mask" = "0664";
            "directory mask" = "2775";
          })
          cfg.shares
          # Each person connecting sees one extra share, named after them and
          # holding only their own folder (%S is the share name = user name).
          // lib.optionalAttrs homesEnabled {
            homes = {
              path = "${cfg.homesPath}/%S";
              comment = "Personal folder";
              "valid users" = "%S";
              "browseable" = "no";
              "read only" = "no";
              "create mask" = "0600";
              "directory mask" = "0700";
            };
          };
      };

      # Don't serve an empty mount point (backed by the eMMC) if a share's
      # filesystem failed to mount. This holds back every share, so a failed
      # disk is noticed rather than half-hidden.
      systemd.services.samba-smbd = {
        unitConfig.RequiresMountsFor = servedPaths;
        after = ["nas-share-dirs.service"];
        wants = ["nas-share-dirs.service"];
      };

      services.samba-wsdd = {
        enable = true;
        openFirewall = false;
      };

      # Requires myNixOS.networking (nftables) — like the mediaserver, ports
      # are opened per source subnet, never globally.
      networking.firewall.extraInputRules = ''
        ip saddr ${cfg.lanSubnet} tcp dport 445 accept comment "samba (LAN only)"
        ip saddr ${cfg.lanSubnet} tcp dport 5357 accept comment "wsdd (LAN only)"
        ip saddr ${cfg.lanSubnet} udp dport 3702 accept comment "wsdd discovery (LAN only)"
      '';
    }

    # ------------------------------------------------------------------------
    # HDD array: mergerfs pools the disks into one directory. No parity or
    # mirroring: each file lives whole on one disk, so a dead disk loses only
    # its own files, and the others stay readable on their own.
    # ------------------------------------------------------------------------
    (lib.mkIf arrayEnabled {
      environment.systemPackages = with pkgs; [
        mergerfs # also the `mount -t fuse.mergerfs` helper
        mergerfs-tools # mergerfs.balance / mergerfs.dedup / mergerfs.fsck
      ];

      fileSystems =
        if cacheEnabled
        then {
          # "ff" (first found) puts new files on the cache, the first branch,
          # until it is under minFreeSpace; then they go to the HDDs.
          ${arr.poolPath} = {
            device = lib.concatStringsSep ":" ([arr.cacheDisk] ++ dataPaths);
            fsType = "fuse.mergerfs";
            options = mergerfsOptions "ff" ([arr.cacheDisk] ++ dataPaths);
          };
          ${hddPool} = {
            device = lib.concatStringsSep ":" dataPaths;
            fsType = "fuse.mergerfs";
            options = mergerfsOptions "pfrd" dataPaths;
          };
        }
        else {
          # "pfrd": random disk, weighted by free space.
          ${arr.poolPath} = {
            device = lib.concatStringsSep ":" dataPaths;
            fsType = "fuse.mergerfs";
            options = mergerfsOptions "pfrd" dataPaths;
          };
        };
    })

    # ------------------------------------------------------------------------
    # Cache mover: nightly. Writes go through the HDD-only pool, so mergerfs
    # picks the disk; paths are kept, so files stay put in the main pool's view.
    # ------------------------------------------------------------------------
    (lib.mkIf cacheEnabled {
      systemd.services.nas-cache-mover = {
        description = "Move old files from the SSD cache to the HDD array";
        startAt = "02:00";
        unitConfig.RequiresMountsFor = [arr.cacheDisk hddPool] ++ dataPaths;
        path = with pkgs; [findutils rsync];
        serviceConfig = {
          Type = "oneshot";
          Nice = 19;
          IOSchedulingClass = "idle";
        };
        script = ''
          cd ${lib.escapeShellArg arr.cacheDisk}
          find . -xdev -type f -mtime +${toString arr.cacheMoveAfterDays} \
            -not -path './lost+found/*' -print0 \
          | rsync --from0 --files-from=- -aHAX --preallocate --remove-source-files \
              ./ ${hddPool}/
        '';
      };
    })
  ]);
}

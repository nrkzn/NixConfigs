{
  config,
  pkgs,
  lib,
  ...
}: let
  mediaDir = "/data/media";

  # Everything that reads or writes the library. They wait for the NFS mount
  # and never start against the empty local mount point.
  libraryServices = ["jellyfin" "sonarr" "radarr" "lidarr" "bazarr" "transmission" "shelfmark" "music-genres"];
in {
  # --------------------------------------------------------------------------
  # Media library on cargo (NVMe mirror, /data/mirror/media), over NFSv4.
  # Torrents and library are in the same export, so the *arrs hardlink
  # finished downloads instead of copying them. Cargo squashes every user to
  # media:media, so ownership needs no fixing here (fixOwnership = false).
  #
  # `nofail`: with cargo down, the machine still boots (SSH, Home Assistant,
  # Vaultwarden, Authelia) and only the media services stay stopped. Start
  # them once cargo is back: `sudo systemctl start data-media.mount` and then
  # `sudo systemctl restart jellyfin sonarr radarr ...`, or just reboot.
  # --------------------------------------------------------------------------
  fileSystems.${mediaDir} = {
    device = "10.1.1.6:/data/mirror/media";
    fsType = "nfs";
    options = [
      "nfsvers=4.2"
      "hard" # block and retry rather than hand apps I/O errors mid-write
      "noatime"
      "_netdev"
      "nofail"
      "x-systemd.mount-timeout=30s"
    ];
  };

  systemd.services = lib.mkMerge [
    (lib.genAttrs libraryServices (_: {
      unitConfig.RequiresMountsFor = [mediaDir];
    }))
    {
      # Same ordering as on holodeck: Bazarr's settings-sync needs the
      # Sonarr/Radarr API-key files, which exist only after their first start.
      bazarr = {
        after = ["sonarr.service" "radarr.service"];
        wants = ["sonarr.service" "radarr.service"];
        serviceConfig = {
          Restart = lib.mkForce "on-failure";
          RestartSec = 30;
        };
      };
      sonarr.after = ["transmission.service"];
      radarr.after = ["transmission.service"];
      lidarr.after = ["transmission.service"];

      # QuickSync: give Jellyfin the iGPU's render node. Nixarr hardens the
      # unit with PrivateDevices, which hides /dev/dri. In Jellyfin →
      # Dashboard → Playback → Transcoding pick "Intel QuickSync (QSV)" (or
      # VA-API) and tick the codecs `vainfo` lists.
      jellyfin.serviceConfig = {
        SupplementaryGroups = ["render" "video"];
        DeviceAllow = ["/dev/dri rw"];
        PrivateDevices = lib.mkForce false;
        DevicePolicy = lib.mkForce "auto";
      };
    }
  ];

  myNixOS.nixarr = {
    enable = true;
    inherit mediaDir;
    # SQLite DBs, Jellyfin metadata + transcode cache: local SSD, never NFS.
    stateDir = "/var/lib/nixarr";
    fixOwnership = false;
    openFirewall = false;

    # WireGuard config at /etc/nixarr/wg.conf (root:root, 0400), copied over
    # from holodeck. Transmission rides the tunnel; Prowlarr does not.
    vpn = {
      enable = true;
      wgConfFile = "/etc/nixarr/wg.conf";
      vpnTestService.enable = true;
      accessibleFrom = ["10.1.1.0/24"];
      portForward.enable = true;
    };

    # Public access goes through edge.nix (Cloudflare tunnel), not Nixarr's
    # own nginx + ACME, so expose.https stays off.
    jellyfin = {
      enable = true;
      port = 8096;
    };

    transmission = {
      enable = true;
      port = 9091;
      peerPort = 50000;
      vpn.enable = true;
      downloadDir = "${mediaDir}/torrents";
      uiPassword = null;
    };

    sonarr = {
      enable = true;
      port = 8989;
    };
    radarr = {
      enable = true;
      port = 7878;
    };
    prowlarr = {
      enable = true;
      port = 9696;
      vpn.enable = false;
    };
    bazarr = {
      enable = true;
      port = 6767;
    };
    shelfmark = {
      enable = true;
      port = 8084;
    };
    lidarr = {
      enable = true;
      port = 8686;
    };
    seerr = {
      enable = true;
      port = 5055;
    };
  };

  # --------------------------------------------------------------------------
  # *arr wiring, as on holodeck (see hosts/mediaserver/configuration.nix for
  # the reasoning behind each setting).
  # --------------------------------------------------------------------------
  nixarr.prowlarr.settings-sync = {
    enable-nixarr-apps = true;
    lidarr.config.sync_level = "addOnly";
  };
  nixarr.sonarr.settings-sync.transmission = {
    enable = true;
    config.fields.tvCategory = "sonarr";
  };
  nixarr.radarr.settings-sync.transmission = {
    enable = true;
    config.fields.movieCategory = "radarr";
  };
  nixarr.bazarr.settings-sync = {
    sonarr = {
      enable = true;
      config = {
        ip = "127.0.0.1";
        port = config.myNixOS.nixarr.sonarr.port;
        ssl = false;
        base_url = "";
        sync_only_monitored_series = true;
        sync_only_monitored_episodes = true;
      };
    };
    radarr = {
      enable = true;
      config = {
        ip = "127.0.0.1";
        port = config.myNixOS.nixarr.radarr.port;
        ssl = false;
        base_url = "";
        sync_only_monitored_movies = true;
      };
    };
  };

  users.groups.media = lib.mkDefault {gid = 989;};
  users.users.media = lib.mkDefault {
    isSystemUser = true;
    group = "media";
    uid = 989;
    description = "Shared owner of the media library";
  };
  nixarr.mediaUsers = [config.myNixOS.users.name];
  users.users.${config.myNixOS.users.name}.extraGroups = ["lidarr-api" "sonarr-api" "radarr-api" "prowlarr-api"];

  # LAN only (firewall) and never routed through the tunnel, so the login
  # screen is skipped for LAN clients only. See edge.nix: the tunnel's
  # traffic arrives from 127.0.0.1, which is why no *arr is behind it.
  services.sonarr.settings.auth.required = "DisabledForLocalAddresses";
  services.radarr.settings.auth.required = "DisabledForLocalAddresses";
  services.lidarr.settings.auth.required = "DisabledForLocalAddresses";
  services.prowlarr.settings.auth.required = "DisabledForLocalAddresses";

  environment.systemPackages = [pkgs.ffmpeg-full];
}

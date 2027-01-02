{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.myNixOS.nixarr;

  # Helper: build a per-service option set (enable / port / vpn-routing)
  mkServiceOpts = {
    name,
    defaultPort,
    defaultEnable ? true,
    defaultVpn ? false,
  }: {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = defaultEnable;
      description = "Enable ${name}.";
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = defaultPort;
      description = "Listening port for ${name}.";
    };
    vpn.enable = lib.mkOption {
      type = lib.types.bool;
      default = defaultVpn;
      description = "Route ${name} through the VPN container.";
    };
  };
in {
  options.myNixOS.nixarr = {
    enable = lib.mkEnableOption "Nixarr media stack (Jellyfin + *arr suite + Transmission)";

    mediaDir = lib.mkOption {
      type = lib.types.str;
      default = "/data/media";
      description = "Root directory for the media library.";
    };

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/nixarr";
      description = "Root directory for Nixarr service state.";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open per-service ports on the LAN firewall.";
    };

    fixOwnership = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Recursively chown the media tree to media:media on every boot and
        rebuild (tmpfiles `Z`). Turn off when mediaDir is an NFS mount: the
        walk crawls the whole library over the network, and the server's
        squashing already makes every file media-owned.
      '';
    };

    # ----- VPN -----
    vpn = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Route torrent traffic (and optionally *arr services) through a
          WireGuard VPN. When enabled, you must provide `vpn.wgConfFile`.
        '';
      };
      wgConfFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        example = "/run/secrets/wg0.conf";
        description = ''
          Path to a WireGuard config file (provided by the VPN). Must be
          readable only by root — keep it out of the Nix store (use sops/
          agenix or place it in /etc directly).
        '';
      };
      accessibleFrom = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        example = ["10.1.1.0/24"];
        description = ''
          Additional LAN subnets that should be allowed to reach VPN-routed
          services via Nixarr's internal nginx reverse proxy. Nixarr already
          allows 192.168.0.0/24, 192.168.1.0/24, and 127.0.0.1 by default —
          use this for non-standard LAN ranges (e.g. 10.x.x.x).
        '';
      };
      vpnTestService.enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Spin up a one-shot service that prints the VPN exit IP for verification.";
      };

      portForward = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Enable ProtonVPN NAT-PMP dynamic port forwarding for Transmission.
            Runs natpmpc inside the VPN netns to lease a peer port, renews it
            before expiry, and pushes the assigned port into Transmission's
            RPC live (no restart). Requires a ProtonVPN Plus account on a
            P2P server with port forwarding enabled.
          '';
        };
        gateway = lib.mkOption {
          type = lib.types.str;
          default = "10.2.0.1";
          description = "NAT-PMP gateway inside the VPN tunnel (ProtonVPN uses 10.2.0.1).";
        };
        netns = lib.mkOption {
          type = lib.types.str;
          default = "wg";
          description = "Name of the network namespace Nixarr creates for the VPN.";
        };
      };
    };

    # ----- Jellyfin -----
    jellyfin = (mkServiceOpts {
      name = "Jellyfin";
      defaultPort = 8096;
    }) // {
      expose.https = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Expose Jellyfin publicly over HTTPS via nginx + ACME.";
        };
        domainName = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "jelly.example.com";
          description = "Public domain name to serve Jellyfin from.";
        };
        acmeMail = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "admin@example.com";
          description = "Contact email for Let's Encrypt registration.";
        };
      };
    };

    # ----- Transmission -----
    transmission = (mkServiceOpts {
      name = "Transmission";
      defaultPort = 9091;
      defaultVpn = true;
    }) // {
      peerPort = lib.mkOption {
        type = lib.types.port;
        default = 50000;
        description = "BitTorrent peer port (forwarded by the VPN).";
      };
      uiPassword = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          Web UI password. If null, the UI is bound to localhost only.
          NOTE: ends up in the Nix store — only set on trusted hosts or
          wire it through sops/agenix.
        '';
      };
      downloadDir = lib.mkOption {
        type = lib.types.str;
        default = "${cfg.mediaDir}/torrents";
        defaultText = lib.literalExpression ''"''${cfg.mediaDir}/torrents"'';
        description = "Where Transmission writes completed downloads.";
      };
    };

    # ----- *arr services -----
    sonarr = mkServiceOpts {
      name = "Sonarr";
      defaultPort = 8989;
    };
    radarr = mkServiceOpts {
      name = "Radarr";
      defaultPort = 7878;
    };
    prowlarr = mkServiceOpts {
      name = "Prowlarr";
      defaultPort = 9696;
      # Default off the VPN — Prowlarr only queries indexer APIs and doesn't
      # touch the torrent swarm. See host config for the full rationale.
      defaultVpn = false;
    };
    bazarr = mkServiceOpts {
      name = "Bazarr";
      defaultPort = 6767;
    };
    # Shelfmark — book/audiobook search + download hub (the Readarr replacement
    # the user asked for; Nixarr does ship a module for it).
    shelfmark = (mkServiceOpts {
      name = "Shelfmark";
      defaultPort = 8084;
      defaultEnable = false;
    }) // {
      host = lib.mkOption {
        type = lib.types.str;
        default = "0.0.0.0";
        description = "Address Shelfmark binds its HTTP server to.";
      };
      stateDir = lib.mkOption {
        type = lib.types.str;
        default = "${cfg.stateDir}/shelfmark";
        defaultText = lib.literalExpression ''"''${cfg.stateDir}/shelfmark"'';
        description = "Where Shelfmark stores its state (DB, config).";
      };
    };

    lidarr = mkServiceOpts {
      name = "Lidarr";
      defaultPort = 8686;
      defaultEnable = false;
    };
    seerr = (mkServiceOpts {
      name = "Jellyseerr (nixarr.seerr)";
      defaultPort = 5055;
      defaultEnable = false;
    }) // {
      expose.https = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Expose Jellyseerr publicly over HTTPS via nginx + ACME.";
        };
        domainName = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Public domain name to serve Jellyseerr from.";
        };
        acmeMail = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Contact email for Let's Encrypt registration.";
        };
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !cfg.vpn.enable || cfg.vpn.wgConfFile != null;
        message = "myNixOS.nixarr.vpn.enable = true requires myNixOS.nixarr.vpn.wgConfFile to be set.";
      }
      {
        assertion = !cfg.jellyfin.expose.https.enable
          || (cfg.jellyfin.expose.https.domainName != null
              && cfg.jellyfin.expose.https.acmeMail != null);
        message = "Exposing Jellyfin over HTTPS requires both domainName and acmeMail.";
      }
      {
        assertion = !cfg.seerr.expose.https.enable
          || (cfg.seerr.expose.https.domainName != null
              && cfg.seerr.expose.https.acmeMail != null);
        message = "Exposing Jellyseerr over HTTPS requires both domainName and acmeMail.";
      }
    ];

    nixarr = {
      enable = true;
      mediaDir = cfg.mediaDir;
      stateDir = cfg.stateDir;

      vpn = lib.mkIf cfg.vpn.enable {
        enable = true;
        wgConf = cfg.vpn.wgConfFile;
        vpnTestService.enable = cfg.vpn.vpnTestService.enable;
        # exposeOnLAN (default true) adds all RFC1918 ranges to the netns's
        # accessibleFrom, i.e. routes 10.0.0.0/8 out via the host bridge.
        # That swallows the VPN provider's in-tunnel gateway (ProtonVPN:
        # 10.2.0.1 — DNS + NAT-PMP), breaking port forwarding. Only route
        # the real LAN subnets listed in accessibleFrom instead.
        exposeOnLAN = false;
        accessibleFrom = cfg.vpn.accessibleFrom;
      };

      jellyfin = {
        enable = cfg.jellyfin.enable;
        openFirewall = cfg.openFirewall;
        vpn.enable = cfg.jellyfin.vpn.enable;
        expose.https = lib.mkIf cfg.jellyfin.expose.https.enable {
          enable = true;
          domainName = cfg.jellyfin.expose.https.domainName;
          acmeMail = cfg.jellyfin.expose.https.acmeMail;
        };
      };

      transmission = {
        enable = cfg.transmission.enable;
        openFirewall = cfg.openFirewall;
        vpn.enable = cfg.transmission.vpn.enable;
        peerPort = cfg.transmission.peerPort;
        uiPort = cfg.transmission.port;
        flood.enable = false;
        extraSettings =
          {
            download-dir = cfg.transmission.downloadDir;
            incomplete-dir = "${cfg.transmission.downloadDir}/.incomplete";
            incomplete-dir-enabled = true;
            # Write cache (default 4 MB). Torrent pieces arrive in random
            # order; with a tiny cache a fast download (~40 MB/s once port
            # forwarding works) turns into a stream of small random writes
            # that saturates the 5400 rpm /data HDD and stalls the daemon
            # (RPC/web UI time out while it waits on disk). 128 MB batches
            # them into larger writes.
            cache-size-mb = 128;
            ratio-limit = 2.0;
            ratio-limit-enabled = true;
            speed-limit-up = 2000;
            speed-limit-up-enabled = true;
            # Bind on all interfaces but rely on the host firewall to scope
            # access to the LAN. RPC whitelist is enforced by Transmission
            # itself as a second layer.
            #
            # The whitelist includes:
            #   - 127.0.0.1 / *.*.*.* host loopback
            #   - 10.1.1.* the LAN
            #   - 10.* covers RFC1918 private space the netns bridge uses,
            #     which is what *arr settings-sync queries from
            rpc-bind-address = "0.0.0.0";
            rpc-host-whitelist-enabled = false;
            rpc-whitelist-enabled = true;
            rpc-whitelist = "127.0.0.1,10.*.*.*,192.168.*.*";
          }
          // lib.optionalAttrs (cfg.transmission.uiPassword != null) {
            rpc-authentication-required = true;
            rpc-username = "nathan";
            rpc-password = cfg.transmission.uiPassword;
          };
      };

      sonarr = {
        enable = cfg.sonarr.enable;
        openFirewall = cfg.openFirewall;
        vpn.enable = cfg.sonarr.vpn.enable;
      };

      radarr = {
        enable = cfg.radarr.enable;
        openFirewall = cfg.openFirewall;
        vpn.enable = cfg.radarr.vpn.enable;
      };

      prowlarr = {
        enable = cfg.prowlarr.enable;
        openFirewall = cfg.openFirewall;
        vpn.enable = cfg.prowlarr.vpn.enable;
      };

      bazarr = {
        enable = cfg.bazarr.enable;
        openFirewall = cfg.openFirewall;
        vpn.enable = cfg.bazarr.vpn.enable;
      };

      lidarr = {
        enable = cfg.lidarr.enable;
        openFirewall = cfg.openFirewall;
        vpn.enable = cfg.lidarr.vpn.enable;
      };

      shelfmark = {
        enable = cfg.shelfmark.enable;
        openFirewall = cfg.openFirewall;
        host = cfg.shelfmark.host;
        port = cfg.shelfmark.port;
        stateDir = cfg.shelfmark.stateDir;
        vpn.enable = cfg.shelfmark.vpn.enable;
      };

      seerr = {
        enable = cfg.seerr.enable;
        openFirewall = cfg.openFirewall;
        vpn.enable = cfg.seerr.vpn.enable;
        expose.https = lib.mkIf cfg.seerr.expose.https.enable {
          enable = true;
          domainName = cfg.seerr.expose.https.domainName;
          acmeMail = cfg.seerr.expose.https.acmeMail;
        };
      };
    };

    # Pre-create the media directory tree before any service starts.
    #
    # Nixarr's own convention puts imported/organized library content under
    # `${mediaDir}/library/<service>/` — that's what each *arr app sees as
    # its root folder. Downloads land in `${mediaDir}/torrents/` (separate
    # from library, on the same filesystem, so the *arr apps can hardlink
    # finished files into the library without duplicating disk usage).
    #
    # `Z` (capital) on the top dirs CREATES if missing AND recursively
    # fixes ownership — corrects /data/media being root-owned from
    # Nixarr's pre-media-user init phase.
    systemd.tmpfiles.rules = let
      z =
        if cfg.fixOwnership
        then "Z"
        else "d";
    in [
      "${z} ${cfg.mediaDir}                            0775 media media -"
      "${z} ${cfg.mediaDir}/library                    0775 media media -"
      "d ${cfg.mediaDir}/library/movies             0775 media media -"
      "d ${cfg.mediaDir}/library/shows              0775 media media -"
      "d ${cfg.mediaDir}/library/music              0775 media media -"
      "d ${cfg.mediaDir}/library/books              0775 media media -"
      "${z} ${cfg.mediaDir}/torrents                   0775 media media -"
      "d ${cfg.transmission.downloadDir}            0775 media media -"
      "d ${cfg.transmission.downloadDir}/.incomplete 0775 media media -"
    ];

    # ----- VPN watchdog -----
    # A WireGuard tunnel can silently stop handshaking (seen: 15 h with no
    # traffic until `systemctl restart wg`). The NAT-PMP renewals below send
    # traffic every 45 s, so a healthy tunnel re-handshakes about every
    # 2 min; no handshake for 7 min means it's stuck. Restarting wg.service
    # rebuilds the netns and takes the confined services (Transmission,
    # protonvpn-natpmp) with it.
    systemd.services.vpn-watchdog = lib.mkIf cfg.vpn.enable {
      description = "Restart the VPN namespace when WireGuard stops handshaking";
      path = with pkgs; [iproute2 wireguard-tools coreutils gawk systemd];
      serviceConfig.Type = "oneshot";
      script = ''
        set -u
        NETNS="${cfg.vpn.portForward.netns}"
        MAX_AGE=420
        # A failed wg-up leaves wg.service "failed" and Transmission stopped
        # with it; retry instead of skipping, or the tunnel stays down for good.
        if systemctl is-failed --quiet wg.service; then
          echo "wg.service failed — restarting it and the services bound to it"
          systemctl reset-failed wg.service
          systemctl restart wg.service && systemctl start transmission.service protonvpn-natpmp.service
          exit 0
        fi
        systemctl is-active --quiet wg.service || exit 0
        now=$(date +%s)
        # Give a freshly (re)started tunnel time for its first handshake.
        started=$(date -d "$(systemctl show wg.service -p ActiveEnterTimestamp --value)" +%s)
        [ $((now - started)) -lt "$MAX_AGE" ] && exit 0
        last=$(ip netns exec "$NETNS" wg show "''${NETNS}0" latest-handshakes | awk '{print $2}' | sort -n | tail -1)
        age=$((now - ''${last:-0}))
        if [ "$age" -gt "$MAX_AGE" ]; then
          echo "No WireGuard handshake for ''${age}s — restarting wg.service"
          systemctl restart wg.service
        fi
      '';
    };
    systemd.timers.vpn-watchdog = lib.mkIf cfg.vpn.enable {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "10min";
        OnUnitActiveSec = "2min";
      };
    };

    # ----- ProtonVPN NAT-PMP dynamic port forwarding -----
    # ProtonVPN hands out a forwarded port via NAT-PMP, leased for 60s and
    # subject to change on reconnect. This service runs natpmpc INSIDE the
    # VPN netns (the request must traverse the tunnel to Proton's gateway),
    # renews the lease every 45s, and pushes the assigned port into
    # Transmission live over RPC — no restart, active torrents keep running.
    systemd.services.protonvpn-natpmp = lib.mkIf (cfg.vpn.enable && cfg.vpn.portForward.enable) {
      description = "ProtonVPN NAT-PMP port forwarding for Transmission";
      # Bind to the VPN netns lifecycle: start after it's up, stop with it.
      after = ["wg.service" "transmission.service"];
      wants = ["wg.service"];
      bindsTo = ["wg.service"];
      wantedBy = ["multi-user.target"];

      # iptables: same package VPN-Confinement uses for the netns firewall.
      path = with pkgs; [libnatpmp transmission_4 gnugrep gawk coreutils iproute2 iptables];

      serviceConfig = {
        Restart = "on-failure";
        RestartSec = 10;
      };

      script = ''
        set -u
        GW="${cfg.vpn.portForward.gateway}"
        NETNS="${cfg.vpn.portForward.netns}"
        RPC_PORT="${toString cfg.transmission.port}"

        # The netns firewall drops all inbound traffic on the tunnel except
        # Nixarr's static openVPNPorts (= transmission.peerPort), so the
        # dynamic NAT-PMP port has to be opened here. Own chain, flushed on
        # every change, so a previous port never stays open.
        nsipt() { ip netns exec "$NETNS" iptables "$@"; }
        open_port() {
          nsipt -N natpmp-in 2>/dev/null || true
          nsipt -C INPUT -j natpmp-in 2>/dev/null || nsipt -I INPUT -j natpmp-in
          nsipt -F natpmp-in
          for proto in tcp udp; do
            nsipt -A natpmp-in -i "''${NETNS}0" -p "$proto" --dport "$1" -j ACCEPT
          done
        }

        last_port=""

        while true; do
          # Match ProtonVPN's documented order: UDP first, then TCP, and only
          # proceed if UDP succeeds. Both must be renewed each cycle or Proton
          # tears the mapping down after the 60s lease.
          if udp_out=$(ip netns exec "$NETNS" natpmpc -a 1 0 udp 60 -g "$GW" 2>&1); then
            mapping=$(ip netns exec "$NETNS" natpmpc -a 1 0 tcp 60 -g "$GW" 2>&1)
          else
            # Keep natpmpc's own last line (e.g. "readnatpmpresponseorretry
            # returned -100" = no answer from the gateway) for diagnosis.
            echo "WARNING: UDP NAT-PMP mapping failed: $(echo "$udp_out" | tail -1); retrying"
            sleep 10
            continue
          fi

          # Output line: "Mapped public port 41234 protocol TCP to local port 0 ..."
          port=$(echo "$mapping" | grep -oP 'Mapped public port \K[0-9]+' | head -1)

          if [ -z "$port" ]; then
            echo "WARNING: could not parse forwarded port from natpmpc; retrying"
            sleep 10
            continue
          fi

          if [ "$port" != "$last_port" ]; then
            open_port "$port" || echo "WARNING: failed to open port $port in the netns firewall"
          fi

          # Push the port to Transmission EVERY cycle, not just on change.
          # This self-heals if Transmission restarted and reverted to its
          # config-default peer port while the NAT-PMP port stayed the same.
          # transmission-remote -x sets the port; we only log on change to
          # keep the journal quiet.
          if transmission-remote "localhost:$RPC_PORT" -p "$port" >/dev/null 2>&1; then
            if [ "$port" != "$last_port" ]; then
              echo "ProtonVPN forwarded port: $port (was: ''${last_port:-none}) — pushed to Transmission"
              last_port="$port"
            fi
          else
            echo "WARNING: failed to set Transmission peer-port to $port; will retry"
          fi

          # Lease is 60s; renew with margin.
          sleep 45
        done
      '';
    };
  };
}

{
  config,
  pkgs,
  lib,
  ...
}: let
  lab = import ./lab.nix;
in {
  # --------------------------------------------------------------------------
  # Lenovo ThinkCentre (Core i5-7500T, 16 GB, 480 GB SATA SSD) — "bridge", the homeserver. Replaces
  # holodeck as the media server and adds Home Assistant, Vaultwarden and
  # Authelia (single sign-on for everything public).
  #
  #   host        media stack (Nixarr: Jellyfin, *arrs, Transmission in the
  #               VPN netns), nginx, cloudflared, Prometheus/Grafana
  #   container   auth   Authelia                (own network, 10.231.1.2)
  #   container   vault  Vaultwarden             (own network, 10.231.2.2)
  #   container   hass   Home Assistant          (host network, for discovery)
  #
  # The media stack stays on the host: Nixarr's VPN confinement builds its
  # own network namespace and Jellyfin needs /dev/dri, and both are fragile
  # inside an nspawn container. The library lives on cargo (NFS); app state
  # (SQLite) stays on the local SSD.
  #
  # Public (Cloudflare tunnel → nginx → Authelia): see edge.nix.
  # LAN only: the *arr apps, Transmission, Grafana.
  # --------------------------------------------------------------------------
  imports = [
    # Generated on the machine (with --no-filesystems) and gitignored.
    ./hardware-configuration.nix
    # SSD partitions and the / and /boot mounts (disko).
    ./disk-config.nix
    ./media.nix
    ./edge.nix
    ./authelia.nix
    ./vaultwarden.nix
    ./home-assistant.nix
    ./mail.nix
    # Shared with holodeck until it's retired.
    ../mediaserver/recyclarr.nix
    ../mediaserver/monitoring.nix
    ../mediaserver/music-genres.nix
  ];

  myNixOS = {
    core.enable = true;
    boot.enable = true;
    users = {
      enable = true;
      name = "admin";
    };
    fonts.enable = true;
    ssh.enable = true;
    serverBase.enable = true;

    networking = {
      enable = true;
      hostName = "bridge";
    };

    # QuickSync for Jellyfin. Core i5-7500T (Kaby Lake, HD 630): pre-Gen12,
    # so the legacy OpenCL runtime (HDR tone mapping).
    gpu.intel = {
      enable = true;
      legacyOpenCL = true;
    };

    audio.enable = false;
    bluetooth.enable = false;
    hyprland.enable = false;
    gaming.enable = false;
  };

  # --------------------------------------------------------------------------
  # Secrets (sops-nix), decrypted at activation with this host's SSH host key.
  # secrets/homeserver.yaml is encrypted to the admin key only until the host
  # key is added to .sops.yaml (README.md, "Homeserver").
  # --------------------------------------------------------------------------
  sops = {
    defaultSopsFile = ../../secrets/homeserver.yaml;
    age.sshKeyPaths = ["/etc/ssh/ssh_host_ed25519_key"];
    gnupg.sshKeyPaths = [];
  };

  # --------------------------------------------------------------------------
  # Fixed LAN address (holodeck is .5, cargo .6), outside the
  # FRITZ!Box's DHCP range.
  # --------------------------------------------------------------------------
  networking.networkmanager = {
    ensureProfiles.profiles.lan = {
      connection = {
        id = "lan";
        type = "ethernet";
        interface-name = lab.lanInterface;
        autoconnect = true;
        autoconnect-priority = 100;
      };
      ipv4 = {
        method = "manual";
        address1 = "${lab.lanIp}/24,${lab.gateway}";
        dns = "${lab.gateway};";
      };
      ipv6.method = "auto";
    };
    settings.main.no-auto-default = "interface-name:${lab.lanInterface}";
    # The containers' veth pairs (ve-*) are set up by nixos-containers.
    unmanaged = ["interface-name:ve-*"];
  };

  # The private-network containers reach the internet (OIDC discovery,
  # Vaultwarden icons and push) through the host.
  networking.nat = {
    enable = true;
    # nftables wildcard syntax: "ve-+" (iptables style) would match only an
    # interface literally named "ve-+", and nothing would be masqueraded.
    internalInterfaces = ["ve-*"];
    externalInterface = lab.lanInterface;
  };

  time.timeZone = "America/New_York";

  # --------------------------------------------------------------------------
  # Firewall: only SSH is open globally. App ports are opened to the LAN
  # subnet only. Nothing public listens at all: the Cloudflare tunnel dials
  # out, and nginx is on loopback.
  # --------------------------------------------------------------------------
  networking.firewall.allowedTCPPorts = [];
  networking.firewall.allowedUDPPorts = [];
  networking.firewall.extraInputRules = ''
    ip saddr ${lab.lanSubnet} tcp dport { 8096, 8920, 8989, 7878, 9696, 6767, 9091, 5055, 8686, 8084 } accept comment "nixarr web UIs (LAN only)"
    ip saddr ${lab.lanSubnet} tcp dport 3000 accept comment "grafana (LAN only)"
    ip saddr ${lab.lanSubnet} udp dport { 1900, 7359 } accept comment "jellyfin DLNA + autodiscover (LAN only)"
    ip saddr ${lab.lanSubnet} tcp dport ${toString lab.haPort} accept comment "home assistant (LAN only)"
    ip saddr ${lab.lanSubnet} udp dport 5353 accept comment "mDNS for home assistant discovery (LAN only)"
  '';

  environment.systemPackages = with pkgs; [
    rsync
    nfs-utils
  ];

  system.stateVersion = "25.11";
}

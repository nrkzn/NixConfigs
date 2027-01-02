{...}: let
  lab = import ./lab.nix;
  inherit (lab) hosts;
in {
  # --------------------------------------------------------------------------
  # Home Assistant in a NixOS container that shares the host's network:
  # discovery (mDNS, SSDP, Chromecast, ESPHome) needs to see the LAN, which a
  # private container network would hide. It still gets its own filesystem,
  # users and process tree. LAN: http://10.1.1.3:8123; public:
  # https://ha.kozian.cloud.
  #
  # Nothing secret in here: Authelia's client for HA is public (PKCE).
  # --------------------------------------------------------------------------
  containers.hass = {
    autoStart = true;
    privateNetwork = false;

    # A Zigbee/Z-Wave USB stick: pass it in by its stable name, and add
    # "zha" (or "zwave_js") to extraComponents below.
    #   allowedDevices = [{ node = "/dev/ttyUSB0"; modifier = "rw"; }];
    #   bindMounts."/dev/ttyUSB0" = { hostPath = "/dev/serial/by-id/usb-...";  isReadOnly = false; };

    config = {
      pkgs,
      lib,
      ...
    }: {
      system.stateVersion = "25.11";

      # The container shares the host's network stack; its own firewall
      # would write rules into the host's. The host firewall (LAN only) is
      # the one that applies.
      networking.firewall.enable = false;

      services.home-assistant = {
        enable = true;

        # Integrations whose Python dependencies Nix must provide. The ones
        # set up in the UI go here too; HA's log names any that are missing.
        extraComponents = [
          # Only integrations that are set up (core.config_entries, from the
          # RedQueen backup). One added in the UI fails with "No module
          # named ..." until it's listed here.
          "analytics"
          "androidtv_remote"
          "backup"
          "bluetooth"
          "cast"
          "fritz"
          "google_translate"
          "hue"
          "marketplace"
          "met"
          "miele"
          "mobile_app"
          "radio_browser"
          "shelly"
          "shopping_list"
          "smtp"
          "sun"
          "thread"
          "tuya"
          # not integrations: the default set and a faster zlib for HA's
          # web server
          "default_config"
          "isal"
        ];

        # "Log in with Authelia" on HA's login page (christiaangoossens/
        # hass-oidc-auth). The normal username + password login stays
        # available, so an Authelia outage can't lock you out.
        customComponents = [pkgs.home-assistant-custom-components.auth_oidc];

        config = {
          default_config = {};

          homeassistant = {
            external_url = "https://${hosts.ha}";
            internal_url = "http://${lab.lanIp}:${toString lab.haPort}";
          };

          http = {
            server_port = lab.haPort;
            # Requests from the tunnel come through nginx on 127.0.0.1.
            use_x_forwarded_for = true;
            trusted_proxies = ["127.0.0.1" "::1"];
          };

          auth_oidc = {
            client_id = "home-assistant";
            discovery_url = "https://${hosts.auth}/.well-known/openid-configuration";
            display_name = "Authelia";
            # Authelia group → HA role. Users in neither group can't log in
            # through Authelia.
            roles = {
              admin = "admins";
              user = "users";
            };
          };

          # `notify.mail` for automations: to admin's local mailbox (mail.nix),
          # on the host's loopback (this container shares its network).
          notify = [
            {
              platform = "smtp";
              name = "mail";
              server = "127.0.0.1";
              port = lab.mail.smtpPort;
              encryption = "none";
              sender = "ha@${lab.domain}";
              sender_name = "Home Assistant";
              recipient = ["admin@${lab.domain}"];
            }
          ];

          # Keep automations, scripts and scenes made in the UI (they're
          # written to these files; the rest of configuration.yaml is Nix).
          "automation ui" = "!include automations.yaml";
          "script ui" = "!include scripts.yaml";
          "scene ui" = "!include scenes.yaml";
        };
      };

      # The !include files must exist before HA starts.
      # A restored backup can bring its own copy of a custom component as a
      # real folder; the module links the Nix one in with `ln -fns`, which
      # can't replace a folder. Move such a folder aside first (kept).
      systemd.services.home-assistant.preStart = lib.mkBefore ''
        cc=/var/lib/hass/custom_components
        for name in auth_oidc; do
          if [ -d "$cc/$name" ] && [ ! -L "$cc/$name" ]; then
            mkdir -p "$cc.restored"
            rm -rf "$cc.restored/$name"
            mv "$cc/$name" "$cc.restored/$name"
          fi
        done
      '';

      systemd.tmpfiles.rules = [
        "f /var/lib/hass/automations.yaml 0644 hass hass -"
        "f /var/lib/hass/scripts.yaml 0644 hass hass -"
        "f /var/lib/hass/scenes.yaml 0644 hass hass -"
      ];
    };
  };
}

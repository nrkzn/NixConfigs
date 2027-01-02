{config, ...}: let
  lab = import ./lab.nix;
  inherit (lab) hosts;
  c = lab.containers.vault;
in {
  # Secrets for Vaultwarden's environment: rendered on the host (root-only),
  # bind-mounted into the container and read by systemd (EnvironmentFile),
  # so no uid has to match.
  sops.templates."vaultwarden.env" = {
    content = ''
      SSO_CLIENT_SECRET=${config.sops.placeholder.oidc-vaultwarden-secret}
    '';
    restartUnits = ["container@vault.service"];
  };

  containers.vault = {
    autoStart = true;
    privateNetwork = true;
    inherit (c) hostAddress localAddress;

    bindMounts."/run/host-secrets/vaultwarden.env".hostPath = config.sops.templates."vaultwarden.env".path;

    config = {...}: {
      system.stateVersion = "25.11";
      networking.firewall.allowedTCPPorts = [c.port];

      services.vaultwarden = {
        enable = true;
        # Nightly copy of the database, attachments and keys to
        # /var/backup/vaultwarden in the container; on the host that's
        # /var/lib/nixos-containers/vault/var/backup/vaultwarden.
        # Copy that somewhere off this machine, e.g. to cargo.
        backupDir = "/var/backup/vaultwarden";
        environmentFile = "/run/host-secrets/vaultwarden.env";
        config = {
          DOMAIN = "https://${hosts.vault}";
          ROCKET_ADDRESS = "0.0.0.0";
          ROCKET_PORT = c.port;

          # nginx passes the visitor's real address (from Cloudflare).
          IP_HEADER = "X-Real-IP";

          # Invite-only: accounts are created from the admin page.
          SIGNUPS_ALLOWED = false;
          INVITATIONS_ALLOWED = true;

          # The admin page is reachable only through nginx, where Authelia
          # requires the admins group and two-factor (edge.nix/authelia.nix).
          # The container's own network is reachable from the host only.
          DISABLE_ADMIN_TOKEN = true;

          # Single sign-on through Authelia ("Use single sign-on" on the
          # login page). SSO_ONLY = false keeps the plain email + master
          # password login working too.
          SSO_ENABLED = true;
          SSO_ONLY = false;
          SSO_AUTHORITY = "https://${hosts.auth}";
          SSO_CLIENT_ID = "vaultwarden";
          SSO_SCOPES = "email profile offline_access";
          SSO_PKCE = true;

          # No mail server yet: inviting an address on the admin page sends
          # nothing, but lets that address create its account on the login
          # page. Set SMTP_* here (and SMTP_PASSWORD in the env file) for
          # real invite mails and email 2FA.
        };
      };
    };
  };
}

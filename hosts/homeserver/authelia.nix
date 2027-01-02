{
  config,
  lib,
  ...
}: let
  lab = import ./lab.nix;
  inherit (lab) hosts;
  c = lab.containers.auth;

  # Host sops secrets handed to the container, read-only, under this dir.
  # Authelia's unit loads them with systemd LoadCredential (as root), so the
  # container's authelia uid doesn't need to match anything on the host.
  secretDir = "/run/host-secrets";
  secrets = [
    "authelia-jwt-secret"
    "authelia-session-secret"
    "authelia-storage-key"
    "authelia-oidc-hmac"
    "authelia-oidc-issuer-key" # RSA private key that signs OIDC tokens
    "authelia-users" # users_database.yml: users, argon2 hashes, groups
  ];
  # Where the unit's LoadCredential copies end up inside the container.
  credDir = "/run/credentials/authelia-main.service";

  # OIDC clients. Authelia gets a pbkdf2 digest of each confidential client's
  # secret (oidc-<client>-digest); the app gets the secret itself
  # (oidc-<client>-secret). Both are sops placeholders, filled in when the
  # file is rendered on the host, so neither reaches the Nix store. A new
  # secret needs a new digest:
  #   nix run nixpkgs#authelia -- crypto hash generate pbkdf2 --variant sha512 --password '<secret>'
  # JSON is valid YAML.
  oidcClients = {
    identity_providers.oidc.clients = [
      {
        # Vaultwarden: "Use single sign-on" on the login page. The master
        # password is still needed to decrypt the vault.
        client_id = "vaultwarden";
        client_name = "Vaultwarden";
        client_secret = config.sops.placeholder.oidc-vaultwarden-digest;
        public = false;
        authorization_policy = "two_factor";
        require_pkce = true;
        pkce_challenge_method = "S256";
        redirect_uris = ["https://${hosts.vault}/identity/connect/oidc-signin"];
        scopes = ["openid" "offline_access" "profile" "email"];
        response_types = ["code"];
        grant_types = ["authorization_code" "refresh_token"];
        access_token_signed_response_alg = "none";
        userinfo_signed_response_alg = "none";
        token_endpoint_auth_method = "client_secret_basic";
      }
      {
        # Jellyfin SSO plugin (9p4/jellyfin-plugin-sso), provider "authelia".
        client_id = "jellyfin";
        client_name = "Jellyfin";
        client_secret = config.sops.placeholder.oidc-jellyfin-digest;
        public = false;
        authorization_policy = "one_factor";
        require_pkce = true;
        pkce_challenge_method = "S256";
        redirect_uris = ["https://${hosts.watch}/sso/OID/redirect/authelia"];
        scopes = ["openid" "profile" "groups"];
        response_types = ["code"];
        grant_types = ["authorization_code"];
        access_token_signed_response_alg = "none";
        userinfo_signed_response_alg = "none";
        # The plugin sends the secret in the form body at the token endpoint
        # but as HTTP Basic for pushed authorization (PAR), and a client gets
        # one method. So in the plugin: tick "Disable Pushed Authorization".
        token_endpoint_auth_method = "client_secret_post";
        claims_policy = "with_profile";
      }
      {
        # Home Assistant (auth_oidc). A public client (PKCE, no secret), so
        # HA's config holds nothing secret.
        client_id = "home-assistant";
        client_name = "Home Assistant";
        public = true;
        authorization_policy = "two_factor";
        require_pkce = true;
        pkce_challenge_method = "S256";
        redirect_uris = ["https://${hosts.ha}/auth/oidc/callback"];
        scopes = ["openid" "profile" "groups"];
        response_types = ["code"];
        grant_types = ["authorization_code"];
        access_token_signed_response_alg = "none";
        userinfo_signed_response_alg = "none";
        token_endpoint_auth_method = "none";
        claims_policy = "with_profile";
      }
    ];
  };
in {
  sops.secrets =
    lib.genAttrs secrets (_: {restartUnits = ["container@auth.service"];})
    // {
      # Also used in vaultwarden.nix (its env file) and pasted into the
      # Jellyfin plugin by hand (`sops decrypt --extract '["oidc-jellyfin-secret"]' ...`).
      oidc-vaultwarden-secret = {};
      oidc-jellyfin-secret = {};
      oidc-vaultwarden-digest = {};
      oidc-jellyfin-digest = {};
    };

  sops.templates."authelia-oidc-clients.yml" = {
    content = builtins.toJSON oidcClients;
    restartUnits = ["container@auth.service"];
  };

  containers.auth = {
    autoStart = true;
    privateNetwork = true;
    inherit (c) hostAddress localAddress;

    bindMounts =
      lib.listToAttrs (map (name: {
          name = "${secretDir}/${name}";
          value.hostPath = config.sops.secrets.${name}.path;
        })
        secrets)
      // {
        "${secretDir}/oidc-clients.yml".hostPath = config.sops.templates."authelia-oidc-clients.yml".path;
      };

    config = {lib, ...}: {
      system.stateVersion = "25.11";
      networking.firewall.allowedTCPPorts = [c.port];

      services.authelia.instances.main = {
        enable = true;

        secrets = {
          jwtSecretFile = "${secretDir}/authelia-jwt-secret";
          sessionSecretFile = "${secretDir}/authelia-session-secret";
          storageEncryptionKeyFile = "${secretDir}/authelia-storage-key";
          oidcHmacSecretFile = "${secretDir}/authelia-oidc-hmac";
          oidcIssuerPrivateKeyFile = "${secretDir}/authelia-oidc-issuer-key";
        };

        # The OIDC clients (with secrets), merged into the settings below.
        settingsFiles = ["${credDir}/oidc-clients.yml"];

        settings = {
          theme = "auto";
          log.level = "info";
          server = {
            address = "tcp://0.0.0.0:${toString c.port}/";
            endpoints.authz.auth-request.implementation = "AuthRequest";
          };

          # Users live in the `authelia-users` secret. Add or change one with
          # `sops secrets/homeserver.yaml`; hash passwords with
          #   nix run nixpkgs#authelia -- crypto hash generate argon2
          # Groups: admins (everything), users (Jellyfin, Seerr, Vaultwarden SSO).
          # Read-only, so no password resets from the portal.
          authentication_backend = {
            password_reset.disable = true;
            file = {
              path = "${credDir}/users.yml";
              watch = false;
            };
          };

          totp.issuer = lab.domain;

          # Only what nginx sends through forward-auth is checked here:
          # Seerr, and Vaultwarden's admin page. Everything else is denied.
          access_control = {
            default_policy = "deny";
            rules = [
              {
                domain = [hosts.vault];
                resources = ["^/admin([/?].*)?$"];
                subject = ["group:admins"];
                policy = "two_factor";
              }
              {
                domain = [hosts.holo];
                subject = ["group:admins" "group:users"];
                policy = "one_factor";
              }
            ];
          };

          session.cookies = [
            {
              domain = lab.domain;
              authelia_url = "https://${hosts.auth}";
              default_redirection_url = "https://${hosts.holo}";
            }
          ];

          # Lock an account for an hour after 5 failed logins in 10 minutes.
          regulation = {
            max_retries = 5;
            find_time = "10m";
            ban_time = "1h";
          };

          storage.local.path = "/var/lib/authelia-main/db.sqlite3";

          # One-time codes (registering TOTP or a security key) go to the
          # user's local mailbox (mail.nix), webmail http://10.1.1.3:8025.
          # No TLS (Postfix offers none); it's the container's own link to
          # the host, never the LAN.
          # No startup check, so Authelia doesn't fail if it boots first.
          notifier.disable_startup_check = true;
          notifier.smtp = {
            address = "smtp://${c.hostAddress}:${toString lab.mail.smtpPort}";
            sender = "Authelia <authelia@${lab.domain}>";
            identifier = "auth.${lab.domain}";
            disable_require_tls = true;
          };

          # Put name, email and groups into the ID token too (Authelia only
          # puts them in userinfo by default); HA and the Jellyfin plugin read
          # them from the token.
          identity_providers.oidc.claims_policies.with_profile.id_token = [
            "email"
            "email_verified"
            "name"
            "preferred_username"
            "groups"
          ];
        };
      };

      # LoadCredential copies the (root-only) host files into the unit's
      # credential dir, readable by the authelia user.
      systemd.services.authelia-main.serviceConfig.LoadCredential = [
        "users.yml:${secretDir}/authelia-users"
        "oidc-clients.yml:${secretDir}/oidc-clients.yml"
      ];
    };
  };
}

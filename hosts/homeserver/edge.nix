{
  config,
  lib,
  ...
}: let
  lab = import ./lab.nix;
  inherit (lab) hosts;

  autheliaUrl = "http://${lab.containers.auth.localAddress}:${toString lab.containers.auth.port}";

  # ---------------------------------------------------------------------------
  # Cloudflare tunnel. Create it once (README.md, "Homeserver"), store its
  # credentials JSON as the `cloudflared-homeserver` secret and put its UUID
  # here. While null, the tunnel is off and nothing is reachable from outside.
  # ---------------------------------------------------------------------------
  tunnelId = "08ac101b-cc4c-465d-b9db-f03e08dae8f7"; # tunnel "bridge"

  # Headers for every proxied location. TLS ends at Cloudflare, so the scheme
  # is always https as far as the apps are concerned. Setting any
  # proxy_set_header in a location drops the inherited ones, so this is the
  # complete list.
  proxyHeaders = ''
    proxy_set_header Host $host;
    proxy_set_header X-Original-URL https://$host$request_uri;
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header X-Forwarded-Host $host;
    proxy_set_header X-Forwarded-URI $request_uri;
    proxy_set_header X-Forwarded-Ssl on;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $connection_upgrade;
    proxy_buffering off;
    client_max_body_size 512m;
  '';

  # Authelia's forward-auth, per its nginx guide (auth_request module).
  # The internal location asks Authelia whether the request may pass...
  autheliaLocation = {
    extraConfig = ''
      internal;
      proxy_pass ${autheliaUrl}/api/authz/auth-request;
      proxy_set_header X-Original-Method $request_method;
      proxy_set_header X-Original-URL https://$host$request_uri;
      proxy_set_header X-Forwarded-For $remote_addr;
      proxy_set_header Content-Length "";
      proxy_set_header Connection "";
      proxy_pass_request_body off;
    '';
  };

  # ...and this goes in each protected location: 401 → redirect to the
  # portal; on success the user's identity is passed on as headers.
  autheliaAuthRequest = ''
    auth_request /internal/authelia/authz;
    auth_request_set $user $upstream_http_remote_user;
    auth_request_set $groups $upstream_http_remote_groups;
    auth_request_set $name $upstream_http_remote_name;
    auth_request_set $email $upstream_http_remote_email;
    proxy_set_header Remote-User $user;
    proxy_set_header Remote-Groups $groups;
    proxy_set_header Remote-Name $name;
    proxy_set_header Remote-Email $email;
    auth_request_set $redirection_url $upstream_http_location;
    error_page 401 =302 $redirection_url;
  '';

  # A vhost on loopback for cloudflared. `protect` = locations that need an
  # Authelia login; everything else goes straight to the app (which then
  # does its own login, usually through Authelia's OIDC).
  vhost = {
    upstream,
    protect ? [],
  }: {
    listen = [
      {
        addr = "127.0.0.1";
        port = lab.proxyPort;
      }
    ];
    # cloudflared connects from 127.0.0.1 and sends the visitor's address in
    # CF-Connecting-IP. Trust it only from there, so $remote_addr is the real
    # client (Authelia's login throttling, Vaultwarden's logs, HA's bans).
    extraConfig = ''
      set_real_ip_from 127.0.0.1;
      real_ip_header CF-Connecting-IP;
    '';
    locations =
      {
        "/".extraConfig = ''
          proxy_pass ${upstream};
          ${proxyHeaders}
        '';
      }
      // lib.optionalAttrs (protect != []) {
        "= /internal/authelia/authz" = autheliaLocation;
      }
      // lib.genAttrs protect (_: {
        extraConfig = ''
          ${autheliaAuthRequest}
          proxy_pass ${upstream};
          ${proxyHeaders}
        '';
      });
  };
in {
  config = lib.mkMerge [
    {
      services.nginx = {
        enable = true;
        # Nixarr may also use nginx (for the VPN-confined Transmission UI); these
        # vhosts set their own listen address and don't touch its settings.
        virtualHosts = {
          # Authelia: login portal + OIDC provider.
          ${hosts.auth} = vhost {upstream = autheliaUrl;};

          # Vaultwarden: the Bitwarden apps need direct access, so only the admin
          # page is behind Authelia (admins group, two-factor). Logins use the
          # master password, or "Use single sign-on" (Authelia OIDC).
          ${hosts.vault} = vhost {
            upstream = "http://${lab.containers.vault.localAddress}:${toString lab.containers.vault.port}";
            protect = ["/admin"];
          };

          # Home Assistant: the companion app can't pass a forward-auth login
          # page, so HA does its own login, with "Authelia" (OIDC) as an option.
          ${hosts.ha} = vhost {upstream = "http://127.0.0.1:${toString lab.haPort}";};

          # Jellyfin: TV and phone apps can't pass forward-auth either. Web
          # logins can use Authelia through the SSO plugin (README.md).
          ${hosts.watch} = vhost {upstream = "http://127.0.0.1:${toString config.myNixOS.nixarr.jellyfin.port}";};

          # Seerr: web only, so it sits fully behind Authelia.
          ${hosts.holo} = vhost {
            upstream = "http://127.0.0.1:${toString config.myNixOS.nixarr.seerr.port}";
            protect = ["/"];
          };
        };
      };
    }

    # ---------------------------------------------------------------------------
    # Every public hostname goes to nginx, which picks the app by Host header.
    # NEVER add an *arr app or Transmission: traffic through the tunnel comes
    # from 127.0.0.1, and their DisabledForLocalAddresses auth would let anyone
    # in. (optionalAttrs, not mkIf: `tunnels.${null}` must never be evaluated.)
    # ---------------------------------------------------------------------------
    (lib.optionalAttrs (tunnelId != null) {
      sops.secrets.cloudflared-homeserver = {};

      services.cloudflared = {
        enable = true;
        tunnels.${tunnelId} = {
          credentialsFile = config.sops.secrets.cloudflared-homeserver.path;
          default = "http_status:404";
          ingress = lib.genAttrs (lib.attrValues hosts) (_: "http://127.0.0.1:${toString lab.proxyPort}");
        };
      };
    })
  ];
}

# Addresses and names shared by the homeserver's files. A plain attrset, not
# a module: each file does `lab = import ./lab.nix;`.
rec {
  domain = "kozian.cloud";

  lanIp = "10.1.1.3";
  lanSubnet = "10.1.1.0/24";
  gateway = "10.1.1.1";
  # The onboard Intel I219-LM.
  lanInterface = "enp0s31f6";

  # nginx listens here, on loopback only; cloudflared's single target. LAN
  # clients reach the apps on their own ports, never through this.
  proxyPort = 8880;

  # Public hostnames (one level under the domain, so Cloudflare's free
  # *.kozian.cloud certificate covers them).
  hosts = {
    auth = "auth.${domain}"; # Authelia portal + OIDC provider
    vault = "vault.${domain}"; # Vaultwarden
    ha = "ha.${domain}"; # Home Assistant
    watch = "watch.${domain}"; # Jellyfin (same name as on holodeck)
    holo = "holo.${domain}"; # Seerr (same name as on holodeck)
  };

  # NixOS containers with their own network: a veth pair each, host side
  # .1, container .2. Only the host can reach them (nginx proxies in).
  containers = {
    auth = {
      hostAddress = "10.231.1.1";
      localAddress = "10.231.1.2";
      port = 9091;
    };
    vault = {
      hostAddress = "10.231.2.1";
      localAddress = "10.231.2.2";
      port = 8222;
    };
  };

  # Home Assistant shares the host's network (discovery needs the LAN).
  haPort = 8123;

  # Local mail (mail.nix): SMTP in, a mailbox per user, webmail; nothing
  # goes out.
  mail = {
    smtpPort = 25;
    webPort = 8025;
  };
}

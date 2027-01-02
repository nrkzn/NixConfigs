# Local mail: one mailbox per Authelia user (admin, nako, ...), same login
# and password as Authelia. Mail comes only from bridge, its containers and
# the LAN, only to <user>@kozian.cloud; nothing is ever sent out and nothing
# comes in from the internet (no tunnel route, no public port).
#
#   Postfix   SMTP on :25, delivers to Dovecot over LMTP; every other
#             destination is refused.
#   Dovecot   the mailboxes (/var/vmail/<user>); IMAP on 127.0.0.1 only.
#   Roundcube webmail, http://10.1.1.3:8025 (LAN only).
#
# The mailbox list and the password hashes come from the authelia-users
# secret (mail-users.service below), so adding a user to Authelia adds a
# mailbox. Dovecot reads Authelia's argon2id hashes as they are.
#
# SMTP for apps: host 127.0.0.1 (on bridge), the container's host address
# (10.231.x.1), or 10.1.1.3 (from the LAN); port 25; no TLS, no login.
{
  config,
  pkgs,
  ...
}: let
  lab = import ./lab.nix;
  inherit (lab) mail domain;

  users = "/run/mail-users";
  vmail = "/var/vmail";
  lmtpSocket = "/run/dovecot2/lmtp";
in {
  # ---- Mailbox list and logins, from Authelia's users file ------------------
  # passwd:    name@domain:{ARGON2ID}<hash>::::::   (Dovecot logins,
  #            mailboxes; the empty userdb columns are filled by `fields`,
  #            but Dovecot wants them present)
  # mailboxes: name@domain name        (which addresses Postfix accepts)
  systemd.tmpfiles.rules = [
    "d ${users} 0755 root root -"
    "d ${vmail} 0750 vmail vmail -"
  ];

  systemd.services.mail-users = {
    description = "Mailboxes and mail logins from the Authelia users";
    wantedBy = ["multi-user.target"];
    before = ["dovecot.service" "postfix.service"];
    requiredBy = ["dovecot.service" "postfix.service"];
    path = [pkgs.yq-go pkgs.coreutils pkgs.systemd];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0027";
    };
    script = ''
      src=${config.sops.secrets.authelia-users.path}
      active='.users | to_entries | .[] | select(.value.disabled != true)'

      yq -r "$active | .key + \"@${domain}:{ARGON2ID}\" + .value.password + \"::::::\"" "$src" > ${users}/passwd.new
      yq -r "$active | .key + \"@${domain} \" + .key" "$src" > ${users}/mailboxes.new

      chown root:dovecot2 ${users}/passwd.new
      chmod 0640 ${users}/passwd.new
      chmod 0644 ${users}/mailboxes.new
      mv ${users}/passwd.new ${users}/passwd
      mv ${users}/mailboxes.new ${users}/mailboxes

      # Dovecot rereads the passwd file by itself; Postfix needs a reload.
      # --no-block: at boot Postfix is still waiting for this unit.
      systemctl --no-block try-reload-or-restart postfix.service
    '';
  };

  # Rebuild the lists when the Authelia users change.
  sops.secrets.authelia-users.restartUnits = ["mail-users.service"];

  # ---- Postfix: SMTP in, local delivery only --------------------------------
  services.postfix = {
    enable = true;
    # root@ and postmaster@ (system mail, bounces) go to admin.
    virtual = ''
      root@${domain} admin@${domain}
      postmaster@${domain} admin@${domain}
    '';
    settings.main = {
      myhostname = "bridge.${domain}";
      mydomain = domain;
      myorigin = domain;
      inet_interfaces = "all";
      inet_protocols = "ipv4";

      # Who may connect at all: bridge, its containers, the LAN.
      mynetworks = ["127.0.0.0/8" "10.231.0.0/16" lab.lanSubnet];
      smtpd_client_restrictions = ["permit_mynetworks" "reject"];

      # Who may receive: only existing mailboxes at the domain. Everything
      # else is refused while the app is still connected, so it sees the
      # error; nothing is queued for the internet.
      mydestination = "";
      virtual_mailbox_domains = [domain];
      virtual_mailbox_maps = ["texthash:${users}/mailboxes"];
      virtual_transport = "lmtp:unix:${lmtpSocket}";
      smtpd_relay_restrictions = ["reject_unauth_destination"];
      relayhost = [];
      default_transport = "error:this server never sends mail out";
      relay_transport = "error:this server never sends mail out";

      smtpd_tls_security_level = "none";
      smtp_tls_security_level = "none";
      disable_vrfy_command = true;
      message_size_limit = 52428800; # 50 MiB
    };
  };

  # ---- Dovecot: the mailboxes -----------------------------------------------
  services.dovecot2 = {
    enable = true;
    # The module still defaults to 2.3 for older stateVersions; the settings
    # below are 2.4 syntax.
    package = pkgs.dovecot;
    enablePAM = false;
    settings = {
      dovecot_config_version = "2.4.5";
      dovecot_storage_version = "2.4.5";

      protocols = {
        imap = true;
        lmtp = true;
      };
      # IMAP only for Roundcube on this machine; LMTP over a socket.
      listen = "127.0.0.1";
      ssl = "no";
      auth_allow_cleartext = true;
      # Users are full addresses (LMTP delivers to nako@kozian.cloud);
      # Roundcube adds the domain when someone logs in as "nako".

      mail_uid = "vmail";
      mail_gid = "vmail";
      mail_driver = "maildir";
      mail_home = "${vmail}/%{user | username}";
      mail_path = "~/Maildir";

      "namespace inbox" = {
        inbox = true;
        separator = "/";
        "mailbox Drafts" = {
          special_use = "\\Drafts";
          auto = "subscribe";
        };
        "mailbox Sent" = {
          special_use = "\\Sent";
          auto = "subscribe";
        };
        "mailbox Trash" = {
          special_use = "\\Trash";
          auto = "subscribe";
        };
        "mailbox Junk" = {
          special_use = "\\Junk";
          auto = "subscribe";
        };
      };

      "passdb users" = {
        driver = "passwd-file";
        passwd_file_path = "${users}/passwd";
      };
      "userdb users" = {
        driver = "passwd-file";
        passwd_file_path = "${users}/passwd";
        fields = {
          uid = "vmail";
          gid = "vmail";
          home = "${vmail}/%{user | username}";
        };
      };

      service = [
        {
          _section.name = "lmtp";
          "unix_listener lmtp" = {
            mode = "0660";
            user = "postfix";
            group = "postfix";
          };
        }
      ];
    };
  };

  # ---- Roundcube: webmail on the LAN ----------------------------------------
  services.roundcube = {
    enable = true;
    hostName = "mail.bridge"; # only nginx's name for it; reached by IP
    maxAttachmentSize = 25;
    extraConfig = ''
      $config['imap_host'] = '127.0.0.1:143';
      $config['smtp_host'] = '127.0.0.1:25';
      $config['smtp_user'] = ''';
      $config['smtp_pass'] = ''';
      // Log in as "nako"; the address is nako@${domain}.
      $config['username_domain'] = '${domain}';
      $config['mail_domain'] = '${domain}';
      $config['product_name'] = 'bridge mail';
    '';
  };

  services.nginx.virtualHosts."mail.bridge" = {
    forceSSL = false;
    enableACME = false;
    listen = [
      {
        addr = "0.0.0.0";
        port = mail.webPort;
      }
    ];
  };

  # Never from the internet. The containers (ve-*) may send; the LAN may
  # send and use the webmail.
  networking.firewall.extraInputRules = ''
    iifname "ve-*" tcp dport 25 accept comment "SMTP from the containers"
    ip saddr ${lab.lanSubnet} tcp dport { 25, ${toString mail.webPort} } accept comment "SMTP + webmail (LAN only)"
  '';

  # Grafana (monitoring.nix) alert mails.
  services.grafana.settings.smtp = {
    enabled = true;
    host = "127.0.0.1:25";
    from_address = "grafana@${domain}";
    from_name = "Grafana";
    startTLS_policy = "NoStartTLS";
  };
}

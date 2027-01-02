{
  config,
  pkgs,
  lib,
  ...
}: {
  options = {
    myNixOS.users = {
      enable = lib.mkEnableOption "the primary (wheel) user";

      name = lib.mkOption {
        type = lib.types.str;
        default = "nathan";
        example = "admin";
        description = ''
          The primary user's login name. Other modules (home-manager, nas,
          nixarr, virtualisation) take it from here. Renaming it on a running
          machine: see scripts/rename-user.sh.
        '';
      };
    };
  };

  config = lib.mkIf config.myNixOS.users.enable {
    # mutableUsers = true: passwords are set with `passwd` and persist across
    # rebuilds; none live in this (public) repo. On a fresh install,
    # nixos-install prompts for root's password — then, as root, run
    # `passwd <name>` before the first login.
    users.mutableUsers = true;

    users.users.${config.myNixOS.users.name} = {
      isNormalUser = true;
      shell = pkgs.zsh;
      # SSH is key-only (see ssh.nix). One key per client machine.
      openssh.authorizedKeys.keyFiles = [
        ../keys/blackeyedesktop.pub
      ];
      extraGroups = [
        "wheel"
        "networkmanager"
        "video"
        "audio"
        "input"
        "render"
      ];
    };
  };
}

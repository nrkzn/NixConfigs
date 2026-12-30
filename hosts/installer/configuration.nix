{
  lib,
  pkgs,
  modulesPath,
  ...
}:
# A NixOS installer that runs entirely from RAM (netboot image), for
# installing hosts remotely with nixos-anywhere when the machine can't kexec,
# e.g. the NAS from Unraid's GRUB menu. Root SSH is open to the keys below
# as soon as it boots; nothing else is set up. Build it with:
#   nix build path:.#nixosConfigurations.installer.config.system.build.kernel
#   nix build path:.#nixosConfigurations.installer.config.system.build.netbootRamdisk
#   nix build path:.#nixosConfigurations.installer.config.system.build.netbootIpxeScript  # kernel cmdline
{
  imports = [(modulesPath + "/installer/netboot/netboot-minimal.nix")];

  networking.hostName = "nixos-installer";

  # The installer profile enables sshd but keeps it from starting at boot
  # (mkOverride 50 []); without this the machine would be unreachable.
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };
  systemd.services.sshd.wantedBy = lib.mkForce ["multi-user.target"];

  users.users.root.openssh.authorizedKeys.keyFiles = [
    ../../keys/blackeyedesktop.pub
  ];

  # Networking: the installer profile's NetworkManager does DHCP on whatever
  # NIC comes up; the router hands out the address it already has on file
  # for the MAC. (Don't also force networking.useDHCP: that starts dhcpcd
  # next to NetworkManager on the same port.)

  # For cloning this repo onto the target before rebooting.
  environment.systemPackages = [pkgs.git];

  # A kernel panic reboots after 30 s instead of hanging forever.
  boot.kernelParams = ["panic=30"];

  system.stateVersion = "25.11";
}

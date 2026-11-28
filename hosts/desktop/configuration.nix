{
  config,
  pkgs,
  lib,
  inputs,
  ...
}: {
  imports = [
    ./hardware-configuration.nix
  ];

  myNixOS = {
    core.enable = true;
    boot.enable = true;
    users.enable = true;
    audio.enable = true;
    bluetooth.enable = true;
    fonts.enable = true;
    hyprland.enable = true;
    gaming.enable = true;
    ssh.enable = true;

    networking = {
      enable = true;
      hostName = "blackeye";
    };

    # Pick the GPU module that matches your hardware; both default off.
    gpu.nvidia.enable = false;
    gpu.amd.enable = true;

    virtualisation = {
      docker.enable = true;
      libvirt.enable = false;
    };
  };

  # Dual boot with Windows: systemd-boot stays on the Windows ESP (only 100 MB,
  # mounted at /efi) and kernels/initrds go on a separate XBOOTLDR partition
  # at /boot. Both mounts come from the generated hardware-configuration.nix.
  boot.loader.efi.efiSysMountPoint = "/efi";
  boot.loader.systemd-boot.xbootldrMountPoint = "/boot";

  # Windows keeps the RTC in local time; drop this once Windows is gone.
  time.hardwareClockInLocalTime = true;

  time.timeZone = "Europe/Berlin";
  console.keyMap = "de";
  # English UI, German formats (dates, numbers, units, paper size).
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "de_DE.UTF-8";
    LC_IDENTIFICATION = "de_DE.UTF-8";
    LC_MEASUREMENT = "de_DE.UTF-8";
    LC_MONETARY = "de_DE.UTF-8";
    LC_NAME = "de_DE.UTF-8";
    LC_NUMERIC = "de_DE.UTF-8";
    LC_PAPER = "de_DE.UTF-8";
    LC_TELEPHONE = "de_DE.UTF-8";
    LC_TIME = "de_DE.UTF-8";
  };

  zramSwap.enable = true;

  programs.gnupg.agent.enable = true;

  # For apps whose nixpkgs build is unreliable. Bambu Studio:
  #   flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  #   flatpak install flathub com.bambulab.BambuStudio
  services.flatpak.enable = true;

  environment.systemPackages = with pkgs; [
    firefox
    kitty
    proton-vpn
    ffmpeg
    android-tools
    # sops/age: edit secrets/mediaserver.yaml (key in ~/.config/sops/age/keys.txt)
    sops
    age
  ];

  system.stateVersion = "25.11";
}

{
  config,
  pkgs,
  lib,
  ...
}: {
  options = {
    myNixOS.gpu.amd.enable = lib.mkEnableOption "AMD GPU stack (Mesa, ROCm)";
  };

  config = lib.mkIf config.myNixOS.gpu.amd.enable {
    # Force amdgpu (in-kernel since 4.15); avoids X11 servers trying radeon.
    boot.initrd.kernelModules = ["amdgpu"];
    services.xserver.videoDrivers = lib.mkDefault ["amdgpu"];

    hardware.graphics = {
      enable = true;
      enable32Bit = true;
      # Vulkan is Mesa's RADV, enabled by default (amdvlk was removed from nixpkgs).
      extraPackages = with pkgs; [
        rocmPackages.clr.icd
        libva
        libvdpau-va-gl
      ];
    };
  };
}

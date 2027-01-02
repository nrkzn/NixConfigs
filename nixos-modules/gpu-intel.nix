{
  config,
  pkgs,
  lib,
  ...
}: let
  cfg = config.myNixOS.gpu.intel;
in {
  options = {
    myNixOS.gpu.intel = {
      enable = lib.mkEnableOption "Intel iGPU stack (VA-API / QuickSync for video, OpenCL for HDR tone mapping)";

      legacyOpenCL = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Use the legacy OpenCL runtime. Current intel-compute-runtime only
          supports Gen12+ iGPUs (11th-gen Core / Tiger Lake and newer, and
          N100-class Atoms). Set this on 8th-10th gen Core (e.g. ThinkCentre
          M720q/M920q/M70q Gen 1). Check with `lspci | grep VGA`.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    hardware.enableRedistributableFirmware = true;

    hardware.graphics = {
      enable = true;
      extraPackages = with pkgs;
        [
          intel-media-driver # VA-API "iHD" driver, Broadwell (5th gen) and newer
          vpl-gpu-rt # oneVPL QuickSync runtime (11th gen+); harmless on older
        ]
        ++ (
          if cfg.legacyOpenCL
          then [intel-compute-runtime-legacy1]
          else [intel-compute-runtime]
        );
    };

    # Pick iHD over the old i965 driver for anything that probes VA-API.
    environment.sessionVariables.LIBVA_DRIVER_NAME = "iHD";

    environment.systemPackages = with pkgs; [
      libva-utils # `vainfo` lists the codecs the iGPU decodes/encodes
      intel-gpu-tools # `intel_gpu_top` shows load during a transcode
    ];
  };
}

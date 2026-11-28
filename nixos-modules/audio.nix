{
  config,
  lib,
  ...
}: {
  options = {
    myNixOS.audio.enable = lib.mkEnableOption "PipeWire audio stack";
  };

  config = lib.mkIf config.myNixOS.audio.enable {
    security.rtkit.enable = true;
    services.pulseaudio.enable = false;

    services.pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
      # jack.enable is deprecated (global LD_LIBRARY_PATH); JACK apps still
      # work through PipeWire via the `pw-jack` wrapper.
      wireplumber.enable = true;
    };
  };
}

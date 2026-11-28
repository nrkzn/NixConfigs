{
  config,
  pkgs,
  lib,
  inputs,
  ...
}: {
  options = {
    myHomeManager.hyprland.enable = lib.mkEnableOption "Hyprland user config (keybinds, window rules, autostart)";
  };

  config = lib.mkIf config.myHomeManager.hyprland.enable {
    wayland.windowManager.hyprland = {
      enable = true;
      package = inputs.hyprland.packages.${pkgs.stdenv.hostPlatform.system}.hyprland;
      xwayland.enable = true;
      systemd.enable = true;
      # Hyprland 0.57+ only reads hyprland.lua.
      configType = "lua";

      # Each attribute becomes an `hl.<name>(...)` call. Home Manager emits
      # them sorted by name, so anything order-dependent (curves before the
      # animations that use them) and the binds live in extraConfig below.
      settings = {
        # highrr picks the highest refresh rate (165 Hz on the LG UltraGears).
        # Replace with one entry per connector from `hyprctl monitors` to fix the layout.
        monitor = {
          output = "";
          mode = "highrr";
          position = "auto";
          scale = "1";
        };

        env = [
          {_args = ["XCURSOR_SIZE" "24"];}
          {_args = ["HYPRCURSOR_SIZE" "24"];}
        ];

        config = {
          input = {
            kb_layout = "de";
            follow_mouse = 1;
            sensitivity = 0;
            touchpad.natural_scroll = true;
          };

          general = {
            gaps_in = 5;
            gaps_out = 10;
            border_size = 2;
            col = {
              active_border = {
                colors = ["rgba(33ccffee)" "rgba(00ff99ee)"];
                angle = 45;
              };
              inactive_border = "rgba(595959aa)";
            };
            layout = "dwindle";
          };

          decoration = {
            rounding = 8;
            blur = {
              enabled = true;
              size = 3;
              passes = 1;
            };
          };

          animations.enabled = true;

          dwindle.preserve_split = true;
        };
      };

      extraConfig = ''
        local mod         = "SUPER"
        local terminal    = "kitty"
        local menu        = "rofi -show drun"
        local browser     = "firefox"
        local fileManager = "thunar"

        -- waybar isn't here: it runs as a systemd user service (waybar.nix)
        hl.on("hyprland.start", function()
          hl.exec_cmd("hyprpaper")
          hl.exec_cmd("mako")
          hl.exec_cmd("nm-applet --indicator")
          hl.exec_cmd("blueman-applet")
        end)

        hl.curve("myBezier", { type = "bezier", points = { {0.05, 0.9}, {0.1, 1.05} } })

        hl.animation({ leaf = "windows",    enabled = true, speed = 7,  bezier = "myBezier" })
        hl.animation({ leaf = "windowsOut", enabled = true, speed = 7,  bezier = "default", style = "popin 80%" })
        hl.animation({ leaf = "border",     enabled = true, speed = 10, bezier = "default" })
        hl.animation({ leaf = "fade",       enabled = true, speed = 7,  bezier = "default" })
        hl.animation({ leaf = "workspaces", enabled = true, speed = 6,  bezier = "default" })

        hl.bind(mod .. " + Return", hl.dsp.exec_cmd(terminal))
        hl.bind(mod .. " + Q",      hl.dsp.window.close())
        hl.bind(mod .. " + M",      hl.dsp.exit())
        hl.bind(mod .. " + E",      hl.dsp.exec_cmd(fileManager))
        hl.bind(mod .. " + V",      hl.dsp.window.float({ action = "toggle" }))
        hl.bind(mod .. " + R",      hl.dsp.exec_cmd(menu))
        hl.bind(mod .. " + B",      hl.dsp.exec_cmd(browser))
        hl.bind(mod .. " + P",      hl.dsp.window.pseudo())
        hl.bind(mod .. " + J",      hl.dsp.layout("togglesplit"))
        hl.bind(mod .. " + F",      hl.dsp.window.fullscreen())

        for _, dir in ipairs({ "left", "right", "up", "down" }) do
          hl.bind(mod .. " + " .. dir,         hl.dsp.focus({ direction = dir }))
          hl.bind(mod .. " + SHIFT + " .. dir, hl.dsp.window.move({ direction = dir }))
        end

        -- Workspaces 1-10; 10 is on the 0 key
        for i = 1, 10 do
          local key = i % 10
          hl.bind(mod .. " + " .. key,         hl.dsp.focus({ workspace = i }))
          hl.bind(mod .. " + SHIFT + " .. key, hl.dsp.window.move({ workspace = i }))
        end

        hl.bind("Print", hl.dsp.exec_cmd([[grim -g "$(slurp)" - | wl-copy]]))

        hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true })
        hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

        hl.bind("XF86AudioRaiseVolume",  hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+"), { locked = true, repeating = true })
        hl.bind("XF86AudioLowerVolume",  hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"), { locked = true, repeating = true })
        hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd("brightnessctl set 5%+"),                     { locked = true, repeating = true })
        hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("brightnessctl set 5%-"),                     { locked = true, repeating = true })

        hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true })
        hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"),                       { locked = true })
        hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"),                             { locked = true })
        hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"),                         { locked = true })
      '';
    };

    home.packages = with pkgs; [
      hyprpaper
      mako
      rofi
      grim
      slurp
      wl-clipboard
      brightnessctl
      playerctl
    ];
  };
}

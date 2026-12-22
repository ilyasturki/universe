# Hyprland with its Lua config, logged in by greetd, mako for notifications.
{
  profile = "hyprland";
  node =
    { pkgs, session, ... }:
    {
      programs.hyprland.enable = true;
      services.greetd = {
        enable = true;
        settings.initial_session = {
          user = "alice";
          command = "start-hyprland";
        };
        settings.default_session.command = "${pkgs.greetd}/bin/agreety --cmd start-hyprland";
      };
      environment.systemPackages = [
        pkgs.grim
        pkgs.mako
      ];
      systemd.tmpfiles.rules = [
        "d /home/alice/.config 0755 alice users -"
        "d /home/alice/.config/hypr 0755 alice users -"
        "L+ /home/alice/.config/hypr/hyprland.lua - - - - ${pkgs.writeText "hyprland.lua" ''
          hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })
          hl.config({
              input = { kb_layout = "fr" },
              cursor = { no_hardware_cursors = 1 },
              misc = { disable_hyprland_logo = true, disable_splash_rendering = true, background_color = 0xff808000 },
              ecosystem = { no_update_news = true, no_donation_nag = true },
          })
          hl.on("hyprland.start", function()
              hl.exec_cmd("mako")
              hl.exec_cmd("${session}")
          end)
        ''}"
      ];
    };
}

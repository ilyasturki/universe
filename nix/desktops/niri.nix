# niri as `niri-session`, logged in by greetd, mako for notifications.
{
  profile = "niri";
  node =
    { pkgs, session, ... }:
    {
      programs.niri.enable = true;
      services.greetd = {
        enable = true;
        settings.initial_session = {
          user = "alice";
          command = "niri-session";
        };
        settings.default_session.command = "${pkgs.greetd}/bin/agreety --cmd niri-session";
      };
      environment.systemPackages = [
        pkgs.grim
        pkgs.mako
      ];
      systemd.tmpfiles.rules = [
        "d /home/alice/.config 0755 alice users -"
        "d /home/alice/.config/niri 0755 alice users -"
        "L+ /home/alice/.config/niri/config.kdl - - - - ${pkgs.writeText "config.kdl" ''
          input {
              keyboard {
                  xkb {
                      layout "fr"
                  }
              }
          }
          // The only output, at its own pixels.
          output "Virtual-1" {
              scale 1
          }
          layout {
              background-color "#808000"
          }
          // A hardware cursor is not in the VM's screen dump.
          debug {
              disable-cursor-plane
          }
          hotkey-overlay {
              skip-at-startup
          }
          screenshot-path null
          spawn-at-startup "mako"
          spawn-at-startup "${session}"
        ''}"
      ];
    };
}

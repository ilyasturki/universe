# niri as `niri-session`, logged in by greetd, mako for notifications.
{
  profile = "niri";
  node =
    { pkgs, session, ... }:
    {
      programs.niri.enable = true;
      # niri refuses a software renderer and the VM has no GPU: let it in, on the card's node, the only one it registers on.
      programs.niri.package = pkgs.niri.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace src/backend/tty.rs --replace-fail "!egl_device.is_software()," "true," \
            --replace-fail "let primary_render_node = primary_node" "let primary_render_node = primary_node; let _ = primary_node"
        '';
        doCheck = false;
      });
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
        pkgs.xwayland-satellite
      ];
      systemd.tmpfiles.rules = [
        "d /home/alice/.config 0755 alice users -"
        "d /home/alice/.config/niri 0755 alice users -"
        "d /home/alice/.config/mako 0755 alice users -"
        # niri draws a fullscreen window over mako's default layer.
        "L+ /home/alice/.config/mako/config - - - - ${pkgs.writeText "mako" ''
          layer=overlay
        ''}"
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

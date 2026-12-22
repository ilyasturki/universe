# Cinnamon on Wayland, logged in by lightdm.
{
  profile = "cinnamon";
  node =
    { pkgs, session, lib, ... }:
    {
      services.xserver.enable = true;
      services.desktopManager.cinnamon.enable = true;
      services.displayManager.defaultSession = "cinnamon-wayland";
      # The VM has no GPU: said to be on purpose, Cinnamon draws no warning over the games.
      environment.sessionVariables.CINNAMON_2D = "1";
      services.displayManager.autoLogin = {
        enable = true;
        user = "alice";
      };
      programs.dconf.profiles.user.databases = [
        {
          settings = {
            "org/cinnamon/desktop/input-sources".sources = [
              (lib.gvariant.mkTuple [
                "xkb"
                "fr"
              ])
            ];
            "org/cinnamon/desktop/background" = {
              picture-options = "none";
              primary-color = "#808000";
            };
            "org/cinnamon/desktop/session".idle-delay = lib.gvariant.mkUint32 0;
            "org/cinnamon/desktop/screensaver".lock-enabled = false;
            "org/cinnamon/settings-daemon/plugins/power".sleep-display-ac = lib.gvariant.mkInt32 0;
          };
        }
      ];
      environment.etc."xdg/autostart/desktop-vm.desktop".text = ''
        [Desktop Entry]
        Type=Application
        Name=desktop-vm
        Exec=${session}
      '';
    };
}

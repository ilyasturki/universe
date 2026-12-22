# Plasma 6 on Wayland, logged in by plasma-login-manager.
{
  profile = "kde";
  node =
    { pkgs, session, ... }:
    {
      services.xserver.enable = true;
      services.desktopManager.plasma6.enable = true;
      services.displayManager.plasma-login-manager.enable = true;
      services.displayManager.autoLogin = {
        enable = true;
        user = "alice";
      };
      environment.plasma6.excludePackages = [ pkgs.kdePackages.plasma-welcome ];
      # A hardware cursor is not in the VM's screen dump.
      environment.sessionVariables.KWIN_FORCE_SW_CURSOR = "1";
      environment.etc = {
        "xdg/autostart/desktop-vm.desktop".text = ''
          [Desktop Entry]
          Type=Application
          Name=desktop-vm
          Exec=${session}
        '';
        "xdg/kxkbrc".text = ''
          [Layout]
          Use=true
          LayoutList=fr
        '';
        "xdg/powerdevilrc".text = ''
          [AC][Display]
          DimDisplayWhenIdle=false
          TurnOffDisplayWhenIdle=false
        '';
        "xdg/kscreenlockerrc".text = ''
          [Daemon]
          Autolock=false
        '';
      };
    };
}

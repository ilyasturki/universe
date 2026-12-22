# COSMIC, logged in by cosmic-greeter.
{
  profile = "cosmic";
  node =
    { pkgs, session, ... }:
    let
      config = "/home/alice/.config";
      settings = {
        "com.system76.CosmicComp/v1/xkb_config" =
          ''(rules: "", model: "", layout: "fr", variant: "", options: None, repeat_delay: 600, repeat_rate: 25)'';
        # The stock wallpaper is too dark to tell the UI from it.
        "com.system76.CosmicBackground/v1/all" =
          ''(output: "all", source: Color(Single((0.5, 0.5, 0.0))), filter_by_theme: false, rotation_frequency: 3600)'';
        "com.system76.CosmicIdle/v1/screen_off_time" = "None";
        "com.system76.CosmicIdle/v1/suspend_on_ac_time" = "None";
      };
      dirs = [
        config
        "${config}/cosmic"
      ]
      ++
        builtins.concatMap
          (name: [
            "${config}/cosmic/${name}"
            "${config}/cosmic/${name}/v1"
          ])
          [
            "com.system76.CosmicBackground"
            "com.system76.CosmicComp"
            "com.system76.CosmicIdle"
          ];
    in
    {
      services.desktopManager.cosmic.enable = true;
      services.displayManager.cosmic-greeter.enable = true;
      services.displayManager.autoLogin = {
        enable = true;
        user = "alice";
      };
      environment.cosmic.excludePackages = [ pkgs.cosmic-initial-setup ];
      # A hardware cursor is not in the VM's screen dump.
      environment.sessionVariables.COSMIC_DISABLE_DIRECT_SCANOUT = "1";
      environment.etc."xdg/autostart/desktop-vm.desktop".text = ''
        [Desktop Entry]
        Type=Application
        Name=desktop-vm
        Exec=${session}
      '';
      systemd.tmpfiles.rules =
        map (dir: "d ${dir} 0755 alice users -") dirs
        ++ pkgs.lib.mapAttrsToList (
          key: value: "f ${config}/cosmic/${key} 0644 alice users - ${value}"
        ) settings;
    };
}

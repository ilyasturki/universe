# Universe in a real desktop session, one VM per file of nix/desktops: tools/desktop-vm/checks.py drives it and leaves screenshots
# and verdicts. `just desktop-vm <desktop>`.
{
  pkgs,
  module,
  universe,
  ui,
  corePy,
  desktopApp,
  src,
  name,
  desktop,
}:
let
  standin =
    pkgs.runCommandCC "desktop-vm-standin"
      {
        nativeBuildInputs = [ pkgs.pkg-config ];
        buildInputs = [
          pkgs.sdl3
          pkgs.libx11
        ];
      }
      "mkdir -p $out/bin; $CC -O2 -Wall -o $out/bin/desktop-vm-standin ${src}/tools/desktop-vm/standin.c $(pkg-config --cflags --libs sdl3 x11)";
  guestPython = pkgs.python3.withPackages (ps: [
    ps.evdev
    ps.jeepney
    corePy
  ]);
  # What a desktop runs at login: the environment a program started from it gets.
  session = pkgs.writeShellScript "desktop-vm-session" ''
    export -p > "$XDG_RUNTIME_DIR/desktop-vm.env.new"
    mv "$XDG_RUNTIME_DIR/desktop-vm.env.new" "$XDG_RUNTIME_DIR/desktop-vm.env"
  '';
in
pkgs.testers.runNixOSTest {
  name = "universe-vm-desktop-${name}";
  # The driver's script is one file for every desktop; neither check reads it as this flake's lint does.
  skipLint = true;
  skipTypeCheck = true;
  extraPythonPackages = ps: [ ps.pillow ];
  node.specialArgs = { inherit session; };
  nodes.machine =
    { pkgs, ... }:
    {
      imports = [
        module
        desktop.node
      ];
      programs.universe = {
        enable = true;
        gamescope.enable = false;
      };
      users.users.alice = {
        isNormalUser = true;
        uid = 1000;
        extraGroups = [ "input" ];
      };
      services.pipewire = {
        enable = true;
        pulse.enable = true;
      };
      environment.systemPackages = [
        universe
        ui
        desktopApp
        standin
        pkgs.wireplumber
      ];
      environment.etc."desktop-vm".source = pkgs.linkFarm "desktop-vm-guest" {
        "tools" = "${src}/tools";
        "tests" = "${src}/tests";
        "modules" = "${src}/modules";
        "python" = guestPython;
      };
      fonts.packages = [ pkgs.dejavu_fonts ];
      virtualisation = {
        memorySize = 4096;
        cores = 4;
        diskSize = 4096;
        qemu.options = [
          "-vga none"
          "-device virtio-gpu-pci,xres=1920,yres=1080"
          "-audiodev none,id=snd"
          "-device intel-hda"
          "-device hda-duplex,audiodev=snd"
        ];
      };
    };
  testScript = ''
    DESKTOP = "${desktop.profile}"
    exec(open("${src}/tools/desktop-vm/checks.py").read())
  '';
}

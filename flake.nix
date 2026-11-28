{
  description = "Universe: a gamepad-first game launcher for Linux (core in Rust, UI in Qt 6 via PySide6, modules and sources; no daemon)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      lib = pkgs.lib;
      version = (fromTOML (builtins.readFile ./Cargo.toml)).workspace.package.version;
      # What `universe --version` puts behind the version, set by the wrappers alone: in a Rust build it would rebuild every crate on each commit.
      gitRev = self.shortRev or self.dirtyShortRev or "";
      revArgs = lib.optionalString (gitRev != "") "--set UNIVERSE_GIT_REV ${gitRev}";

      relOf = path: lib.removePrefix (toString ./. + "/") (toString path);
      junk = [
        "__pycache__"
        ".pytest_cache"
        ".ruff_cache"
      ];

      # Kept out of rustSrc: an edit here leaves core and corePy cached
      pyOnly = [
        "crates/universe-py/tests"
        "crates/universe-py/typings"
      ];
      under = dir: rel: rel == dir || lib.hasPrefix "${dir}/" rel;

      rustFilter =
        path: type:
        let
          rel = relOf path;
        in
        !(lib.elem (baseNameOf path) junk)
        && !(lib.any (d: under d rel) pyOnly)
        && (
          lib.hasPrefix "crates" rel
          # the controller tests read the recorded pads
          || rel == "tests"
          || under "tests/pads" rel
          # the components tests read the tools each shipped source pins
          || (
            under "sources" rel
            && (
              type == "directory" && lib.length (lib.splitString "/" rel) <= 2 || baseNameOf path == "source.toml"
            )
          )
          || lib.elem rel [
            "Cargo.toml"
            "Cargo.lock"
            "rustfmt.toml"
            # the core embeds the changelog for the apps' About and what's-new pages
            "CHANGELOG.md"
            # the core embeds the shell extension for `universe setup`
            "extension"
            "extension/extension.js"
            "extension/metadata.json"
            # the install helper's tests read the polkit policy that names it
            "packaging"
            "packaging/system"
            "packaging/system/io.github.ilyasturki.universe.policy"
            # the config migration's cli test reads the controls module's settings
            "modules"
            "modules/controls"
            "modules/controls/module.toml"
          ]
        );
      rustSrc = lib.cleanSourceWith {
        src = ./.;
        filter = rustFilter;
      };
      # Kept out of rustSrc, so an edit to the gog source leaves the desktop app and the lint cached
      coreTestSrc = lib.cleanSourceWith {
        src = ./.;
        filter =
          path: type:
          let
            rel = relOf path;
          in
          rustFilter path type
          ||
            !(lib.elem (baseNameOf path) junk)
            && (
              # the paused download's cli test runs the gog source against its shims
              under "sources/gog/bin" rel || rel == "sources/gog/tests" || under "sources/gog/tests/shims" rel
            );
      };

      testOnly = [
        "tests"
        "sources"
        "packaging"
        "modules"
        "crates/universe/tests"
      ];
      members = [
        "crates/universe-desktop"
        "crates/universe-py"
      ];
      # A package's tree, without what only the tests read and with the members it does not build down to their manifests: an edit there leaves it cached
      packageSrc =
        kept:
        let
          stubbed = lib.subtractLists kept members;
        in
        lib.cleanSourceWith {
          src = rustSrc;
          filter =
            path: type:
            let
              rel = relOf path;
            in
            !(lib.any (d: under d rel) testOnly)
            && (
              lib.elem rel (stubbed ++ map (d: "${d}/Cargo.toml") stubbed) || !(lib.any (d: under d rel) stubbed)
            );
        };
      # cargo loads every workspace member, offline too, and refuses one without a target
      stubMembers =
        kept:
        lib.concatMapStrings (d: "mkdir ${d}/src && touch ${d}/src/lib.rs\n") (
          lib.subtractLists kept members
        );

      # The trees a Python check needs plus the root pytest configuration, so one tree's change leaves the others cached
      pySrc =
        dirs:
        lib.cleanSourceWith {
          src = ./.;
          filter =
            path: type:
            let
              rel = relOf path;
              within = dir: under dir rel || lib.hasPrefix "${rel}/" dir;
            in
            lib.cleanSourceFilter path type
            && !(lib.elem (baseNameOf path) junk)
            && (
              lib.elem rel [
                "pyproject.toml"
                "conftest.py"
              ]
              || lib.any within dirs
            );
        };

      lintSrc = lib.cleanSourceWith {
        src = ./.;
        filter =
          path: type:
          let
            rel = relOf path;
          in
          lib.cleanSourceFilter path type
          && !(lib.elem (baseNameOf path) (
            junk
            ++ [
              "target"
              ".venv"
            ]
          ))
          && !(lib.hasPrefix ".dev" rel)
          && rel != ".claude/worktrees"
          && !(lib.elem rel [
            "site/node_modules"
            "site/dist"
            "site/.astro"
          ]);
      };

      # nixpkgs' cargo hook now makes rustls' aws-lc-sys and rusqlite's libsqlite3-sys link the system libraries instead of building their own
      rustLibs = [
        pkgs.aws-lc
        pkgs.sqlite
      ];

      core = pkgs.rustPlatform.buildRustPackage {
        pname = "universe-core";
        inherit version;
        src = packageSrc [ ];
        postPatch = stubMembers [ ];
        cargoLock.lockFile = ./Cargo.lock;
        cargoBuildFlags = [
          "-p"
          "universe"
        ];
        # Its tests are the core-test check: in the package they cost 40% of every build.
        doCheck = false;
        nativeBuildInputs = [
          pkgs.pkg-config
          pkgs.installShellFiles
        ];
        buildInputs = rustLibs;
        # The helper installs from the distribution's packages, which NixOS gives no system tool.
        postInstall = ''
          rm $out/bin/universe-system-install
          $out/bin/universe __generate gen
          installShellCompletion --cmd universe --fish gen/universe.fish --bash gen/universe.bash --zsh gen/_universe
          installManPage gen/man/*.1
        '';
        meta.mainProgram = "universe";
      };

      # The core's and the GTK app's tests in the debug profile `just test` runs, on the tree they read: release with LTO took 3x as long
      coreTest = core.overrideAttrs (prev: {
        pname = "universe-core-test";
        src = coreTestSrc;
        dontBuild = true;
        doCheck = true;
        cargoCheckType = "debug";
        env = prev.env or { } // {
          CARGO_PROFILE_DEV_DEBUG = "0";
        };
        cargoTestFlags = [
          "-p"
          "universe"
          "-p"
          "universe-desktop"
        ];
        nativeBuildInputs = prev.nativeBuildInputs ++ desktopTools;
        buildInputs = rustLibs ++ desktopLibs ++ gstPlugins;
        postPatch = "patchShebangs sources";
        # chrono ignores TZDIR, so the zone is given as a file; a shared builder's load holds the speed budgets to their loose limits; the saves tests skip where ludusavi is missing, and the bus, sound and X tests where their server will not start, but not here
        preCheck = "export TZ=${pkgs.tzdata}/share/zoneinfo/Europe/Paris UNIVERSE_TEST_BUDGET_S=0 UNIVERSE_TEST_LUDUSAVI=1 UNIVERSE_TEST_DISPLAY=1";
        # reqwest's platform verifier refuses to build a client on an empty CA store; the NetworkManager and BlueZ tests run their own dbus-daemon, the volume keys' test its own PipeWire, the game session's an Xvfb for gamescope
        nativeCheckInputs = [
          pkgs.cacert
          pkgs.dbus
          pkgs.pipewire
          pkgs.strace
          pkgs.wireplumber
          pkgs.xvfb
          pkgs.python3
        ]
        ++ coreRuntime;
        installPhase = "touch $out";
        postInstall = "";
      });

      corePy = pkgs.python3Packages.buildPythonPackage {
        pname = "universe-core";
        inherit version;
        pyproject = true;
        src = packageSrc [ "crates/universe-py" ];
        postPatch = stubMembers [ "crates/universe-py" ];
        cargoDeps = pkgs.rustPlatform.importCargoLock { lockFile = ./Cargo.lock; };
        nativeBuildInputs = with pkgs.rustPlatform; [
          cargoSetupHook
          maturinBuildHook
          pkgs.pkg-config
        ];
        buildInputs = rustLibs;
        buildAndTestSubdir = "crates/universe-py";
        pythonImportsCheck = [ "universe_core" ];
      };

      treePkg =
        kind: src:
        pkgs.stdenvNoCC.mkDerivation {
          pname = "universe-${kind}";
          inherit version src;
          nativeBuildInputs = [ pkgs.python3 ];
          installPhase = ''
            mkdir -p $out/share/universe
            cp -r . $out/share/universe/${kind}
            rm -rf $out/share/universe/${kind}/*/tests $out/share/universe/${kind}/conftest.py $out/share/universe/${kind}/test_*.py
            patchShebangs $out/share/universe/${kind}
          '';
        };
      modulesPkg = (treePkg "modules" ./modules).overrideAttrs {
        postFixup = ''
          substituteInPlace $out/share/universe/modules/pads/bin/_sdl.py $out/share/universe/modules/controls/bin/_gamepads.py \
            --replace-fail '"@libSDL3@"' '"${lib.getLib pkgs.sdl3}/lib/libSDL3.so.0"'
        '';
      };
      sourcesPkg = treePkg "sources" ./sources;

      universe-shell-extension = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
        pname = "universe-shell-extension";
        inherit version;
        src = ./extension;
        installPhase = ''
          runHook preInstall
          install -Dm644 metadata.json extension.js -t \
            "$out/share/gnome-shell/extensions/${finalAttrs.passthru.extensionUuid}"
          runHook postInstall
        '';
        passthru.extensionUuid = "universe@ilyasturki.github.io";
      });

      # No gpu-screen-recorder here: it must match the host's setcap gsr-kms-server (nixos.nix pins that package).
      moduleRuntime = with pkgs; [
        ffmpeg
        trash-cli
        util-linux
      ];
      # The saves engine: on PATH it wins over the build Universe fetches, which NixOS would run in universe-fhs.
      coreRuntime = [ pkgs.ludusavi ];
      sourceRuntime = with pkgs; [
        gogdl
        comet-gog
        legendary-gl
        butler
      ];
      universeFhs = pkgs.buildFHSEnv (
        pkgs.appimageTools.defaultFhsEnvArgs
        // {
          name = "universe-fhs";
          # Host libraries catalogue builds expect beyond appimageTools' list: flycast libpng16, snes9x glibmm and libXv, SharpEmu ICU and SDL3.
          targetPkgs =
            p:
            pkgs.appimageTools.defaultFhsEnvArgs.targetPkgs p
            ++ [
              p.libpng
              (p.glibmm_2_4 or p.glibmm)
              p.libxv
              p.icu
              p.sdl3
            ];
          runScript = pkgs.writeShellScript "universe-fhs-run" ''exec "$@"'';
        }
      );
      runtimePath = lib.makeBinPath (
        moduleRuntime
        ++ sourceRuntime
        ++ coreRuntime
        ++ [
          pkgs.umu-launcher
          pkgs.systemd
          universeFhs
        ]
      );
      modulesDir = "${modulesPkg}/share/universe/modules";
      sourcesDir = "${sourcesPkg}/share/universe/sources";
      # The GTK frontend: what its build script runs, what it links, and what plays its recordings.
      desktopTools = with pkgs; [
        pkg-config
        blueprint-compiler
        glib
        gettext
        desktop-file-utils
        appstream
      ];
      desktopLibs = with pkgs; [
        gtk4
        libadwaita
      ];
      gstPlugins = with pkgs.gst_all_1; [
        gstreamer
        gst-plugins-base
        gst-plugins-good
        gst-plugins-bad
        gst-libav
      ];
      qtRuntime = with pkgs.qt6; [
        qtdeclarative
        qt5compat
        qtmultimedia
        qtsvg
        qtimageformats
      ];
      qmlImportPath = lib.concatMapStringsSep ":" (p: "${p}/lib/qt-6/qml") (
        with pkgs.qt6;
        [
          qtdeclarative
          qt5compat
          qtmultimedia
        ]
      );
      # Only wrapQtAppsHook sets this for a built app; the check and the dev shell run the host bare. qtimageformats: webp, which SteamGridDB serves
      qtPluginPath = lib.concatMapStringsSep ":" (p: "${p}/lib/qt-6/plugins") (
        with pkgs.qt6;
        [
          qtsvg
          qtimageformats
          qtmultimedia
        ]
      );
      # What the dev shell and the checks share; conftest.py sets the rest (TZ, locale, the offscreen platform)
      checkEnv = {
        QML2_IMPORT_PATH = qmlImportPath;
        QT_PLUGIN_PATH = qtPluginPath;
        TZDIR = "${pkgs.tzdata}/share/zoneinfo";
        # conftest.py makes it the tests' FONTCONFIG_FILE: the looks bundle their faces, this is every fallback.
        UNIVERSE_TEST_FONTCONFIG = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };
      };
      uiPy = ps: [
        ps.pyside6
        ps.qrcode
        ps.xkbcommon
      ];
      pyEnv = extra: pkgs.python3.withPackages (ps: [ ps.pytest ] ++ extra ps);

      ui = pkgs.python3Packages.buildPythonApplication {
        pname = "universe-ui";
        inherit version;
        pyproject = true;
        src = ./ui;
        build-system = [ pkgs.python3Packages.setuptools ];
        dependencies = uiPy pkgs.python3Packages ++ [ corePy ];
        nativeBuildInputs = [
          pkgs.qt6.wrapQtAppsHook
          pkgs.installShellFiles
          pkgs.scdoc
        ];
        postInstall = ''
          scdoc < universe-ui.1.scd > universe-ui.1
          installManPage universe-ui.1
          install -Dm644 universe-ui.desktop -t $out/share/applications
          install -Dm644 icons/hicolor/scalable/apps/universe-ui.svg $out/share/icons/hicolor/scalable/apps/universe-ui.svg
          install -Dm644 icons/hicolor/symbolic/apps/universe-ui-symbolic.svg $out/share/icons/hicolor/symbolic/apps/universe-ui-symbolic.svg
        '';
        buildInputs = with pkgs.qt6; [
          qtbase
          qtdeclarative
          qt5compat
          qtmultimedia
          qtwayland
          qtsvg
          qtimageformats
        ];
        # The hooks and systemd's ExecStopPost need the CLI; a Python process has no argv[0] to find it by.
        preFixup = ''
          qtWrapperArgs+=(--prefix LD_LIBRARY_PATH : ${
            lib.makeLibraryPath [
              pkgs.sdl3
              pkgs.pipewire
            ]
          })
          qtWrapperArgs+=(--set QT_FORCE_STDERR_LOGGING 1)
          qtWrapperArgs+=(--set UNIVERSE_BIN ${universe}/bin/universe ${revArgs})
          qtWrapperArgs+=(--set UNIVERSE_MODULES_PATH ${modulesDir})
          qtWrapperArgs+=(--set UNIVERSE_SOURCES_PATH ${sourcesDir})
          qtWrapperArgs+=(--prefix PATH : ${runtimePath})
        '';
        # Steam preloads its overlay into a non-Steam shortcut: the Qt wrapper goes behind a static entry point that drops it (nix/steam-safe.c).
        postFixup = ''
          for f in $out/bin/*; do wrapQtApp "$f"; done
          mv $out/bin/universe-ui $out/bin/.universe-ui-qt
          ${pkgs.pkgsStatic.stdenv.cc}/bin/${pkgs.pkgsStatic.stdenv.cc.targetPrefix}cc -static -O2 \
            -DTARGET='"'"$out/bin/.universe-ui-qt"'"' -o $out/bin/universe-ui ${./nix/steam-safe.c}
        '';
        doCheck = false;
        meta.mainProgram = "universe-ui";
      };

      # Compiled apart from its wrapper: the wrapper names the CLI, the modules and the rev, which change far more often than this crate.
      desktopUnwrapped = pkgs.rustPlatform.buildRustPackage {
        pname = "universe-desktop-unwrapped";
        inherit version;
        src = rustSrc;
        cargoLock.lockFile = ./Cargo.lock;
        cargoBuildFlags = [
          "-p"
          "universe-desktop"
        ];
        # Its tests are the core-test check's
        doCheck = false;
        env.UNIVERSE_DESKTOP_LOCALEDIR = "${placeholder "out"}/share/locale";
        nativeBuildInputs = desktopTools ++ [ pkgs.scdoc ];
        buildInputs = rustLibs ++ desktopLibs ++ gstPlugins;
        postInstall = ''
          data=crates/universe-desktop/data
          id=io.github.ilyasturki.UniverseDesktop
          install -Dm644 $data/$id.desktop -t $out/share/applications
          install -Dm644 $data/$id.service -t $out/share/dbus-1/services
          install -Dm644 $data/$id.search-provider.ini -t $out/share/gnome-shell/search-providers
          install -Dm644 $data/$id.metainfo.xml -t $out/share/metainfo
          install -Dm644 $data/icons/apps/$id.svg -t $out/share/icons/hicolor/scalable/apps
          install -Dm644 $data/icons/apps/$id-symbolic.svg -t $out/share/icons/hicolor/symbolic/apps
          mkdir -p $out/share/man/man1
          scdoc < crates/universe-desktop/universe-desktop.1.scd > $out/share/man/man1/universe-desktop.1
          desktop-file-validate $out/share/applications/$id.desktop
          appstreamcli validate --no-net $out/share/metainfo/$id.metainfo.xml
        '';
      };

      desktop = pkgs.stdenvNoCC.mkDerivation {
        pname = "universe-desktop";
        inherit version;
        dontUnpack = true;
        dontWrapGApps = true;
        nativeBuildInputs = [
          pkgs.wrapGAppsHook4
          pkgs.makeWrapper
        ];
        buildInputs = desktopLibs ++ gstPlugins;
        # D-Bus activation runs the .service's Exec with the bus's environment: it has to be the wrapper, by its path.
        installPhase = ''
          mkdir $out
          cp -r --no-preserve=mode ${desktopUnwrapped}/share $out/share
          id=io.github.ilyasturki.UniverseDesktop
          substituteInPlace $out/share/applications/$id.desktop $out/share/dbus-1/services/$id.service \
            --replace-fail 'Exec=universe-desktop' "Exec=$out/bin/universe-desktop"
        '';
        # The hooks and systemd's ExecStopPost call the CLI back; the games run the runtime tools off PATH.
        postFixup = ''
          makeWrapper ${desktopUnwrapped}/bin/universe-desktop $out/bin/universe-desktop --inherit-argv0 "''${gappsWrapperArgs[@]}" \
            --set UNIVERSE_BIN ${universe}/bin/universe ${revArgs} \
            --set UNIVERSE_MODULES_PATH ${modulesDir} \
            --set UNIVERSE_SOURCES_PATH ${sourcesDir} \
            --prefix PATH : ${runtimePath}
        '';
        meta.mainProgram = "universe-desktop";
      };

      universe = pkgs.symlinkJoin {
        name = "universe-${version}";
        paths = [
          core
          modulesPkg
          sourcesPkg
        ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/universe ${revArgs} --set UNIVERSE_MODULES_PATH "${modulesDir}" --set UNIVERSE_SOURCES_PATH "${sourcesDir}" --prefix PATH : "${runtimePath}"
        '';
        meta.mainProgram = "universe";
      };

      desktopTest =
        pkgs.runCommand "universe-desktop-test"
          {
            nativeBuildInputs = with pkgs; [
              weston
              dbus
              glib
              python3
            ];
            env = {
              UNIVERSE_DESKTOP = lib.getExe desktop;
              UNIVERSE_BIN = lib.getExe universe;
              FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.cantarell-fonts ]; };
              GSK_RENDERER = "cairo";
              XDG_DATA_DIRS = "${pkgs.adwaita-icon-theme}/share";
            };
          }
          ''
            export HOME=$TMPDIR XDG_RUNTIME_DIR=$TMPDIR/runtime
            mkdir -m 700 $XDG_RUNTIME_DIR
            DESKTOP_TEST_OUT=$out bash ${
              pySrc [
                "tools/desktop-test"
                "sources/steam"
              ]
            }/tools/desktop-test
          '';

      pytestOf =
        {
          name,
          dirs,
          tests ? dirs,
          py ? (ps: [ ]),
          runtime ? [ ],
          env ? { },
          xdist ? false,
          rerun ? false,
        }:
        pkgs.stdenvNoCC.mkDerivation {
          inherit name;
          src = pySrc dirs;
          env =
            checkEnv
            // {
              UNIVERSE_TEST_BUDGET_S = "0";
            }
            // env;
          dontWrapQtApps = true;
          nativeBuildInputs = [
            (pyEnv (
              ps: py ps ++ lib.optional xdist ps.pytest-xdist ++ lib.optional rerun ps.pytest-rerunfailures
            ))
          ]
          ++ runtime;
          postPatch = "patchShebangs .";
          # At most 4 workers, a hosted runner's cores; a test that fails once and then passes prints a RERUN line, which CI's build job lists as unstable
          buildPhase = ''
            export HOME=$TMPDIR
            python3 -m pytest -q -p no:cacheprovider ${lib.optionalString xdist "-n $(( NIX_BUILD_CORES < 4 ? NIX_BUILD_CORES : 4 ))"} ${lib.optionalString rerun "--reruns 1 -rR"} ${lib.escapeShellArgs tests}
          '';
          installPhase = "touch $out";
        };
      pytestUi = pytestOf {
        name = "universe-pytest-ui";
        # the core contract test lists the modules and sources the real core reads; the theme tests install examples/theme; the journeys play tools/sample's game; the docs-media tests check site/media/takes.toml and bump's hold on it; the promo test checks tools/promo.toml and cuts with it
        dirs = [
          "ui"
          "modules"
          "sources"
          "examples"
          "tools/sample"
          "tools/docs-media"
          "tools/promo"
          "tools/promo.toml"
          "tools/bump"
          "tools/changelog"
          "site/media"
          "tests/pads"
        ];
        tests = [ "ui" ];
        xdist = true;
        rerun = true;
        py =
          ps:
          uiPy ps
          ++ [
            corePy
            ps.pytest-qt
            ps.python-dbusmock
          ];
        runtime = qtRuntime ++ [
          pkgs.systemd
          pkgs.ffmpeg
          pkgs.dbus
          pkgs.gitMinimal
        ];
        # The first run's network test runs the real `universe network watch` against a mocked NetworkManager.
        env.UNIVERSE_BIN = lib.getExe core;
        env.LD_LIBRARY_PATH = lib.makeLibraryPath [ pkgs.sdl3 ];
      };
      pytestModules = pytestOf {
        name = "universe-pytest-modules";
        dirs = [
          "modules"
          "extension"
          "crates/universe/src/desktop/gnome.rs"
          "tests/pads"
        ];
        tests = [
          "modules"
          "extension"
        ];
        runtime = moduleRuntime;
        # The controls hook's launch test reads the game and its settings off the real core.
        env.UNIVERSE_BIN = lib.getExe core;
      };
      pytestSources = pytestOf {
        name = "universe-pytest-sources";
        dirs = [ "sources" ];
        runtime = sourceRuntime;
      };
      pytestCorePy = pytestOf {
        name = "universe-pytest-core-py";
        dirs = [
          "crates/universe-py/tests"
          "crates/universe-py/typings"
        ];
        tests = [ "crates/universe-py/tests" ];
        py = ps: [ corePy ];
      };

      # The package's vendored tree, linted instead of built: a lint failure leaves `nix build .#universe` alone
      rustLint = core.overrideAttrs (prev: {
        pname = "universe-rust-lint";
        src = rustSrc;
        postPatch = "";
        nativeBuildInputs =
          prev.nativeBuildInputs
          ++ desktopTools
          ++ [
            pkgs.clippy
            pkgs.rustfmt
            pkgs.python3
          ];
        buildInputs = rustLibs ++ desktopLibs ++ gstPlugins;
        # The two lines are `tools/lint rust`
        buildPhase = ''
          cargo fmt --check
          cargo clippy --workspace --all-targets --frozen -- -D warnings
        '';
        doCheck = false;
        installPhase = "touch $out";
        postInstall = "";
      });

      # What the VM check runs: the pad replayer, the recorded pads, and the uhid plumbing it shares with the pads module
      vmSrc = lib.cleanSourceWith {
        src = ./.;
        filter =
          path: type:
          let
            rel = relOf path;
          in
          !(lib.elem (baseNameOf path) junk)
          && (
            lib.elem rel [
              "tools"
              "tools/pad-check"
              "tests"
              "modules"
              "modules/pads"
              "modules/pads/bin"
              "modules/pads/bin/_uhid.py"
            ]
            || under "tools/padsim" rel
            || under "tests/pads" rel
          );
      };

      lint = pkgs.stdenvNoCC.mkDerivation {
        name = "universe-lint";
        src = lintSrc;
        dontWrapQtApps = true;
        nativeBuildInputs = [
          (pyEnv uiPy)
          pkgs.ruff
          pkgs.pyright
          pkgs.biome
          pkgs.nixfmt
          pkgs.actionlint
          pkgs.shellcheck
          pkgs.qt6.qtdeclarative
        ];
        postPatch = "patchShebangs tools";
        buildPhase = ''
          export HOME=$TMPDIR
          tools/lint tree
        '';
        installPhase = "touch $out";
      };
    in
    {
      packages.${system} = {
        inherit core universe universe-shell-extension;
        universe-core-py = corePy;
        modules = modulesPkg;
        sources = sourcesPkg;
        universe-ui = ui;
        universe-fhs = universeFhs;
        universe-desktop = desktop;
        default = universe;
      };

      devShells.${system}.default = pkgs.mkShell {
        packages =
          with pkgs;
          [
            cargo
            rustc
            clippy
            rustfmt
            rust-analyzer
            sccache
            pkg-config
            sqlite
            ruff
            pyright
            biome
            nixfmt
            actionlint
            shellcheck
            maturin
            # sharp's prebuilt addon, which optimizes the site's images, needs a libstdc++ NixOS keeps off the loader's path
            (writeShellScriptBin "bun" ''
              export LD_LIBRARY_PATH=${
                lib.makeLibraryPath [ stdenv.cc.cc.lib ]
              }''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
              exec ${bun}/bin/bun "$@"
            '')
            (pyEnv (
              ps:
              uiPy ps
              ++ [
                ps.setuptools
                ps.pytest-qt
                ps.pytest-xdist
                ps.python-dbusmock
              ]
            ))
            sway
            wf-recorder
            xdotool
            # `just crawl` stops the wall clock its shots show
            libfaketime
            dbus
            pipewire
            wireplumber
            strace
            xvfb
          ]
          ++ qtRuntime
          ++ moduleRuntime
          ++ sourceRuntime
          ++ coreRuntime
          ++ desktopTools
          # a headless compositor for `just desktop-shot`
          ++ [ weston ];
        buildInputs = desktopLibs ++ gstPlugins;
        # The saves tests skip where ludusavi is missing, and the bus, sound and X tests where their server will not start, but not in the dev shell
        env = checkEnv // {
          UNIVERSE_TEST_LUDUSAVI = "1";
          UNIVERSE_TEST_DISPLAY = "1";
        };
        shellHook = ''
          export UNIVERSE_MODULES_PATH="$PWD/modules"
          export UNIVERSE_SOURCES_PATH="$PWD/sources"
          export LD_LIBRARY_PATH="${
            lib.makeLibraryPath [
              pkgs.pipewire
              pkgs.sdl3
            ]
          }''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
          export QT_FORCE_STDERR_LOGGING=1
          export RUSTC_WRAPPER=sccache
          export XDG_DATA_DIRS="${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}:${pkgs.gtk4}/share/gsettings-schemas/${pkgs.gtk4.name}''${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}"
        '';
      };

      checks.${system} = {
        core = core;
        core-test = coreTest;
        desktop = desktop;
        desktop-test = desktopTest;
        lint = lint;
        rust-lint = rustLint;
        pytest-ui = pytestUi;
        pytest-modules = pytestModules;
        pytest-sources = pytestSources;
        pytest-core-py = pytestCorePy;
        # A stand-in for Steam's overlay with a dependency nothing resolves: it kills a dynamic binary, not universe-ui.
        steam-preload = pkgs.runCommandCC "universe-ui-steam-preload" { } ''
          mkdir gone overlay
          echo 'void gone(void) {}' > gone.c
          cc -shared -o gone/libgone.so gone.c
          echo 'void gone(void); void hook(void) { gone(); }' > overlay.c
          cc -shared -o overlay/gameoverlayrenderer.so overlay.c -Lgone -lgone
          preload=$PWD/overlay/gameoverlayrenderer.so
          if LD_PRELOAD=$preload ${pkgs.coreutils}/bin/true 2>/dev/null; then echo "the stand-in overlay failed nothing"; exit 1; fi
          LD_PRELOAD=$preload HOME=$PWD ${ui}/bin/universe-ui --help > /dev/null
          touch $out
        '';
      };

      # Out of `checks`, so `nix flake check` needs no KVM: `just test vm` and the nightly workflow build it.
      vmChecks.${system}.pads = import ./nix/vm-pads.nix {
        inherit pkgs universe ui;
        module = self.nixosModules.default;
        src = vmSrc;
      };

      nixosModules.default = import ./nix/nixos.nix {
        gsrPkg = pkgs.gpu-screen-recorder;
        uiPkg = ui;
      };
      homeModules.default = import ./nix/home-manager.nix {
        universePkg = universe;
        uiPkg = ui;
        desktopPkg = desktop;
        extensionPkg = universe-shell-extension;
      };
    };
}

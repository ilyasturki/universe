{
  description = "Universe: a gamepad-first game launcher for Linux (core in Rust, UI in Qt 6 via PySide6, modules and sources; no daemon)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  inputs.crane.url = "github:ipetkov/crane";
  # sway 1.12 fails to build against libinput 1.32 (-Werror on LIBINPUT_CONFIG_SCROLL_CIRCULAR): drop this hold once nixpkgs-unstable's sway builds again
  inputs.nixpkgs-sway.url = "github:NixOS/nixpkgs/9166c1c574e359658c018c4a8a852ded7e553a18";

  outputs =
    {
      self,
      nixpkgs,
      crane,
      nixpkgs-sway,
    }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      lib = pkgs.lib;
      version = (fromTOML (builtins.readFile ./Cargo.toml)).workspace.package.version;
      meta = {
        homepage = "https://universe.ilyasturki.com";
        license = lib.licenses.mit;
        platforms = lib.platforms.linux;
      };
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
              under "sources/gog/bin" rel
              || rel == "sources/gog/tests"
              || under "sources/gog/tests/shims" rel
              # the cli test holds docs/reference.md to the binary's commands
              || rel == "docs"
              || rel == "docs/reference.md"
              # the extension registry's cli test packs the examples
              || under "examples" rel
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

      rustLibs = [
        pkgs.aws-lc
        pkgs.sqlite
      ];

      craneLib = crane.mkLib pkgs;
      # The version is the workspace's own, and no dependency reads it: blanked in what the dependency builds see, or each release rebuilds them all
      depsVersion = "0.0.0";
      depsCrane = craneLib.overrideScope (
        _: prev: {
          cleanCargoToml =
            args:
            let
              toml = prev.cleanCargoToml args;
            in
            if toml ? workspace.package.version then
              lib.recursiveUpdate toml { workspace.package.version = depsVersion; }
            else
              toml;
        }
      );
      depsLock = pkgs.writeText "Cargo.lock" (
        lib.replaceStrings (map (name: "name = \"${name}\"\nversion = \"${version}\"\n") workspaceCrates) (
          map
            (name: "name = \"${name}\"\nversion = \"${depsVersion}\"\n")
            workspaceCrates
        ) (builtins.readFile ./Cargo.lock)
      );
      workspaceCrates = [
        "universe"
        "universe-desktop"
        "universe-py"
      ];
      cargoSetupHook = builtins.readFile (
        pkgs.path + "/pkgs/build-support/rust/hooks/cargo-setup-hook.sh"
      );
      # The dependency builds see only the manifests and the lock of this tree: a source edit leaves them cached
      rustCommon = {
        inherit version;
        src = rustSrc;
        cargoVendorDir = craneLib.vendorCargoDeps { cargoLock = ./Cargo.lock; };
        strictDeps = true;
        # What nixpkgs' cargo hook, which crane leaves out, sets: rustls' aws-lc-sys and rusqlite's libsqlite3-sys link the system libraries. An older nixpkgs (nixos-26.05) sets neither, and its aws-lc has no Rust bindings to link
        env = lib.filterAttrs (name: _: lib.hasInfix "export ${name}=" cargoSetupHook) {
          AWS_LC_SYS_USE_SYSTEM = "1";
          LIBSQLITE3_SYS_USE_PKG_CONFIG = "1";
        };
      };
      # A crate selection's dependency build and its package share cargo arguments, profile, inputs and env, or cargo rebuilds the dependencies
      selection =
        args:
        rustCommon
        // args
        // {
          env = rustCommon.env // args.env or { };
        };
      depsOf =
        sel: command:
        depsCrane.buildDepsOnly (
          sel
          // {
            version = depsVersion;
            src = lib.cleanSourceWith {
              src = rustSrc;
              filter = path: _: relOf path != "Cargo.lock";
            };
            cargoLock = depsLock;
            doCheck = false;
            buildPhaseCargoCommand = command;
          }
        );

      coreSel = selection {
        pname = "universe-core";
        cargoExtraArgs = "--locked -p universe";
        nativeBuildInputs = [
          pkgs.pkg-config
          pkgs.installShellFiles
        ];
        buildInputs = rustLibs;
      };
      coreDeps = depsOf coreSel "cargoWithProfile build ${coreSel.cargoExtraArgs}";
      core = craneLib.buildPackage (
        coreSel
        // {
          src = packageSrc [ ];
          postPatch = stubMembers [ ];
          cargoArtifacts = coreDeps;
          # Its tests are the core-test check: in the package they cost 40% of every build.
          doCheck = false;
          # The helper installs from the distribution's packages, which NixOS gives no system tool.
          postInstall = ''
            rm $out/bin/universe-system-install
            $out/bin/universe __generate gen
            installShellCompletion --cmd universe --fish gen/universe.fish --bash gen/universe.bash --zsh gen/_universe
            installManPage gen/man/*.1
          '';
          meta = meta // {
            description = "Universe: gamepad-first game launcher for Linux, command line";
            mainProgram = "universe";
          };
        }
      );

      # The core's and the GTK app's tests in the debug profile `just test` runs, on the tree they read: release with LTO took 3x as long
      testSel = selection {
        pname = "universe-core-test";
        cargoExtraArgs = "--locked -p universe -p universe-desktop";
        CARGO_PROFILE = "";
        env.CARGO_PROFILE_DEV_DEBUG = "0";
        nativeBuildInputs = desktopTools;
        buildInputs = rustLibs ++ desktopLibs ++ gstPlugins;
      };
      testDeps = depsOf testSel "cargo test --no-run ${testSel.cargoExtraArgs}";
      coreTest = craneLib.cargoTest (
        testSel
        // {
          # cargoTest appends -test
          pname = "universe-core";
          src = coreTestSrc;
          cargoArtifacts = testDeps;
          doInstallCargoArtifacts = false;
          postPatch = "patchShebangs sources examples";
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
        }
      );

      # The dependency build runs the same maturin command on its dummy tree: pyo3's build scripts rerun on any change to the interpreter env maturin sets
      pySel = selection {
        pname = "universe-core-py";
        cargoExtraArgs = "--locked -p universe-py";
        nativeBuildInputs = [
          pkgs.pkg-config
          pkgs.maturin
          pkgs.python3
        ];
        buildInputs = rustLibs;
      };
      maturinBuild = "maturin build --offline --locked --release --manylinux off --interpreter python3 --manifest-path crates/universe-py/Cargo.toml --out dist";
      pyDeps = depsOf pySel maturinBuild;
      corePyWheel = craneLib.buildPackage (
        pySel
        // {
          src = packageSrc [ "crates/universe-py" ];
          postPatch = stubMembers [ "crates/universe-py" ];
          cargoArtifacts = pyDeps;
          doCheck = false;
          buildPhaseCargoCommand = maturinBuild;
          doNotPostBuildInstallCargoBinaries = true;
          installPhaseCommand = "install -Dm644 dist/*.whl -t $out";
        }
      );
      corePy = pkgs.python3Packages.buildPythonPackage {
        pname = "universe-core";
        inherit version;
        format = "wheel";
        src = corePyWheel;
        unpackPhase = "mkdir dist && cp $src/*.whl dist/";
        # The zipped wheel hides its libraries from nix: out of the sandbox, the fixup's rpath shrink would drop them
        buildInputs = rustLibs;
        pythonImportsCheck = [ "universe_core" ];
        meta = meta // {
          description = "Universe: Python bindings of the game launcher's core";
        };
      };

      treePkg =
        kind: src:
        pkgs.stdenvNoCC.mkDerivation {
          pname = "universe-${kind}";
          inherit version src;
          meta = meta // {
            description = "Universe: ${kind} of the gamepad-first game launcher";
          };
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
        meta = meta // {
          description = "Universe: GNOME Shell extension for the game launcher";
        };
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
          meta = meta // {
            description = "Universe: FHS environment for the game launcher's catalogue builds";
            mainProgram = "universe-fhs";
          };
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
          pkgs.pipewire # pw-record and pw-dump, for voice questions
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
        meta = meta // {
          description = "Universe: gamepad-first game launcher for Linux, Qt interface";
          mainProgram = "universe-ui";
        };
      };

      # Compiled apart from its wrapper: the wrapper names the CLI, the modules and the rev, which change far more often than this crate.
      desktopSel = selection {
        pname = "universe-desktop-unwrapped";
        cargoExtraArgs = "--locked -p universe-desktop";
        nativeBuildInputs = desktopTools ++ [ pkgs.scdoc ];
        buildInputs = rustLibs ++ desktopLibs ++ gstPlugins;
      };
      desktopDeps = depsOf desktopSel "cargoWithProfile build ${desktopSel.cargoExtraArgs}";
      desktopUnwrapped = craneLib.buildPackage (
        desktopSel
        // {
          cargoArtifacts = desktopDeps;
          # Its tests are the core-test check's
          doCheck = false;
          env = desktopSel.env // {
            UNIVERSE_DESKTOP_LOCALEDIR = "${placeholder "out"}/share/locale";
          };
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
        }
      );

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
        # A desktop without GNOME installs no icon theme: every icon would draw as missing.
        postFixup = ''
          makeWrapper ${desktopUnwrapped}/bin/universe-desktop $out/bin/universe-desktop --inherit-argv0 "''${gappsWrapperArgs[@]}" \
            --set UNIVERSE_BIN ${universe}/bin/universe ${revArgs} \
            --set UNIVERSE_MODULES_PATH ${modulesDir} \
            --set UNIVERSE_SOURCES_PATH ${sourcesDir} \
            --prefix PATH : ${runtimePath} \
            --suffix XDG_DATA_DIRS : ${pkgs.adwaita-icon-theme}/share
        '';
        meta = meta // {
          description = "Universe: gamepad-first game launcher for Linux, desktop app";
          mainProgram = "universe-desktop";
        };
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
        meta = meta // {
          description = "Universe: a gamepad-first game launcher for Linux";
          mainProgram = "universe";
        };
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
                "examples/module"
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
          marks ? "",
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
            python3 -m pytest -q -p no:cacheprovider ${lib.optionalString xdist "-n $(( NIX_BUILD_CORES < 4 ? NIX_BUILD_CORES : 4 ))"} ${lib.optionalString rerun "--reruns 1 -rR"} ${
              lib.optionalString (marks != "") "-m ${lib.escapeShellArg marks}"
            } ${lib.escapeShellArgs tests}
          '';
          installPhase = "touch $out";
        };
      uiArgs = {
        name = "universe-pytest-ui";
        # the core contract test lists the modules and sources the real core reads; the theme tests install examples/theme; the journeys play tools/sample's game; the docs-media tests check site/media/takes.toml and bump's hold on it; the promo test checks tools/promo.toml and cuts with it; the recorder test runs tools/ui-record on a fake DRM tree; the Deck first-run journey seeds Steam with the core's shortcuts.vdf fixture
        dirs = [
          "ui"
          "modules"
          "sources"
          "examples"
          "tools/sample"
          "tools/docs-media"
          "tools/promo"
          "tools/promo.toml"
          "tools/ui-record"
          "tools/bump"
          "tools/changelog"
          "site/media"
          "tests/pads"
          "crates/universe/tests/fixtures/steam/shortcuts.vdf"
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
      # The layout check past its first window size runs before a release (`just check`, `just bump`), not in each push's CI
      pytestUi = pytestOf (uiArgs // { marks = "not layout_matrix"; });
      pytestLayout = pytestOf (
        uiArgs
        // {
          name = "universe-pytest-layout";
          tests = [ "ui/tests/test_layout.py" ];
          marks = "layout_matrix";
        }
      );
      # pytest-ui cut over CI's runners. The attribute names the count, so a workflow whose matrix disagrees with it finds no such shard
      uiShardCount = 10;
      uiShards = lib.listToAttrs (
        map (
          i:
          let
            name = "pytest-ui-${toString i}-of-${toString uiShardCount}";
          in
          lib.nameValuePair name (
            pytestOf (
              uiArgs
              // {
                name = "universe-${name}";
                marks = "not layout_matrix";
                env = uiArgs.env // {
                  UNIVERSE_TEST_SHARD = "${toString i}/${toString uiShardCount}";
                };
              }
            )
          )
        ) (lib.range 1 uiShardCount)
      );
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
      lintSel = selection {
        pname = "universe-rust-lint";
        cargoExtraArgs = "--locked --workspace --all-targets";
        CARGO_PROFILE = "";
        nativeBuildInputs = desktopTools ++ [
          pkgs.clippy
          pkgs.rustfmt
          pkgs.python3
        ];
        buildInputs = rustLibs ++ desktopLibs ++ gstPlugins;
      };
      # clippy checks the workspace's crates alone and reuses `cargo check`'s artifacts for the rest
      lintDeps = depsOf lintSel "cargo check ${lintSel.cargoExtraArgs}";
      rustLint = craneLib.mkCargoDerivation (
        lintSel
        // {
          cargoArtifacts = lintDeps;
          doInstallCargoArtifacts = false;
          # The two lines are `tools/lint rust`
          buildPhaseCargoCommand = ''
            cargo fmt --check
            cargo clippy ${lintSel.cargoExtraArgs} -- -D warnings
          '';
          installPhaseCommand = "touch $out";
        }
      );

      # CI's build job links it, so its saved store keeps every dependency build, the lint and core-test jobs' included, through the save's garbage collection
      rustDeps =
        (pkgs.linkFarm "universe-rust-deps" {
          core = coreDeps;
          desktop = desktopDeps;
          py = pyDeps;
          test = testDeps;
          lint = lintDeps;
          vendor = rustCommon.cargoVendorDir;
        }).overrideAttrs
          {
            meta = meta // {
              description = "Universe: vendored Rust dependencies and their build caches";
            };
          };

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
            || under "tools/desktop-vm" rel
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
          pkgs.python3Packages.vermin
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
        rust-deps = rustDeps;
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
            python3Packages.vermin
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
                ps.pytest-rerunfailures
                ps.python-dbusmock
              ]
            ))
            nixpkgs-sway.legacyPackages.${system}.sway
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
          # `nix develop --command` leaves its own TMPDIR behind, so pytest's keep-the-last-3-runs cleanup needs a root outside it
          PYTEST_DEBUG_TEMPROOT = "/tmp";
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
        pytest-layout = pytestLayout;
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

      # What ci.yml builds a job each and no package or check names; out of `checks`, which holds the whole pytest-ui
      ciBuilds.${system} = uiShards // {
        desktop-unwrapped = desktopUnwrapped;
      };

      # Out of `checks`, so `nix flake check` needs no KVM: `just test vm` and the nightly workflow build it.
      vmChecks.${system} = {
        pads = import ./nix/vm-pads.nix {
          inherit pkgs universe ui;
          module = self.nixosModules.default;
          src = vmSrc;
        };
      }
      # One `desktop-<name>` per file of nix/desktops: `just desktop-vm <name>`.
      // lib.mapAttrs' (
        file: _:
        let
          name = lib.removeSuffix ".nix" file;
        in
        lib.nameValuePair "desktop-${name}" (
          import ./nix/vm-desktop.nix {
            inherit
              pkgs
              universe
              ui
              name
              ;
            desktopApp = desktop;
            inherit corePy;
            desktop = import (./nix/desktops + "/${file}");
            module = self.nixosModules.default;
            src = vmSrc;
          }
        )
      ) (builtins.readDir ./nix/desktops);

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

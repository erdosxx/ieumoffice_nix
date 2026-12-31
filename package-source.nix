# IeumOffice built from source: npm workspaces (electron-vite) + the Rust
# xlsx-sidecar, packaged with electron-builder on top of nixpkgs' Electron.
#
# Network inputs the upstream build fetches itself are prefetched here:
#   - rhwp-studio (sparse checkout of edwardkim/rhwp at the pinned commit)
#   - libhangul's hanja.txt
#   - draw.io's draw.war
#   - the speech kit of voice notes (npm packages + the voice detector model)
{
  lib,
  symlinkJoin,
  stdenv,
  buildNpmPackage,
  fetchNpmDeps,
  rustPlatform,
  fetchFromGitHub,
  fetchgit,
  fetchurl,
  nodejs_22,
  electron_43,
  makeShellWrapper,
  wrapGAppsHook3,
  autoPatchelfHook,
  cmake,
  pkg-config,
  alsa-lib,
  gtk3,
  gsettings-desktop-schemas,
  libGL,
  libnotify,
  libsecret,
  libva,
  pipewire,
  systemd,
  wayland,
  libxkbcommon,
  xdg-utils,
  # UI language, e.g. "ko". null follows the OS locale (LANG). Sets upstream's
  # GENOFFICE_LANG as a default, so GENOFFICE_LANG=... at run time still wins.
  uiLanguage ? null,
  # Rebuild the rhwp HWP engine from source with ./rhwp/patches (see rhwp-core.nix).
  # false = the prebuilt engine IeumOffice ships in vendor/rhwp-core (also used
  # when ./rhwp/patches has no patches).
  withRhwpFixes ? true,
  callPackage,
  jq,
}:

# languages of packages/i18n/src/index.ts (LANGS)
assert
  uiLanguage == null
  || lib.assertOneOf "uiLanguage" uiLanguage [
    "zh"
    "en"
    "ja"
    "ko"
    "fr"
    "de"
    "es"
    "th"
    "id"
    "ru"
    "ar"
    "pt"
    "it"
    "pl"
    "cs"
    "nl"
    "ms"
    "he"
    "hi"
    "zh-TW"
    "vi"
  ];

let
  # v0.14.5 + 2 commits (main, 2026-12-30)
  version = "0.14.5-unstable-2026-12-30";
  rev = "bfc9f40324ee8a20683c8359fa4fffe3a70619fc";
  electron = electron_43;

  src = fetchFromGitHub {
    owner = "pblsketch";
    repo = "ieumoffice";
    inherit rev;
    hash = "sha256-SJ14mLCBT8kFiG5xZlDm/Mu/nzVscQ4WFdr+ievP4fw=";
  };

  # --- pinned inputs (must match the upstream tree at `version`) -----------
  # vendor/rhwp-core/package.json -> rhwp.tag / rhwp.commit
  rhwpTag = "v0.9.3";
  rhwpStudio = fetchgit {
    url = "https://github.com/edwardkim/rhwp.git";
    rev = "d29161a12171a8dab4982089752b25414fd2bd4f";
    # SPARSE_PATTERNS in apps/hwp/scripts/build-studio.mjs (skips GBs of samples)
    sparseCheckout = [
      "/LICENSE"
      "/THIRD_PARTY_LICENSES.md"
      "/rhwp-studio/index.html"
      "/rhwp-studio/src/"
      "/rhwp-studio/public/"
      "!/rhwp-studio/public/fonts"
      "!/rhwp-studio/public/samples"
      "/npm/hwpctrl-ocx/src/"
      "/npm/editor/"
      "/rhwp-shared/"
      "/assets/fonts/enclosed-pua-metrics.json"
      "/src/renderer/square_gradient.sksl"
    ];
    nonConeMode = true;
    hash = "sha256-5xMmmstJIhpubYk0jOUsiFgOmpVsHRXU8YvXR25pDzM=";
  };

  # apps/hwp/scripts/hanja-dict.mjs -> HANJA_COMMIT
  hanjaCommit = "717409ce61524bb3d8426060a384822f21354c62";
  hanja = fetchurl {
    url = "https://raw.githubusercontent.com/libhangul/libhangul/${hanjaCommit}/data/hanja/hanja.txt";
    hash = "sha256-sQBANFifE1farqNTSmE29rXvglr6h3mIayDwt5CLvjs=";
  };

  # vendor/drawio/drawio.json
  drawioVersion = "v32.6.9";
  drawWar = fetchurl {
    url = "https://github.com/jgraph/drawio/releases/download/${drawioVersion}/draw.war";
    sha256 = "31afc82b7920c409d0591f6126ccb6c377d7800e7f11ab324f88bdf1e4249ce7";
  };

  # vendor/speech-kit/kit.json: common + platforms.linux-x64 + detector, as
  # vendor/speech-kit/prepare.mjs caches them (<name with / as ->-<version>.tgz)
  speechKit = {
    "transcribe-cpp-0.6.0.tgz" = fetchurl {
      url = "https://registry.npmjs.org/transcribe-cpp/-/transcribe-cpp-0.6.0.tgz";
      hash = "sha512-tWm0W3i+Z6momq8xEV303TdD2tUCfg7OCeZBZ/C3X/8YmQVE7ncjYkwFtYNAuigrT7/uOQQp7NP5A76VKZn0HQ==";
    };
    "koffi-3.5.1.tgz" = fetchurl {
      url = "https://registry.npmjs.org/koffi/-/koffi-3.5.1.tgz";
      hash = "sha512-pCmXjnf0KQWd0b6mUwQiN0Rgf5DBqKiCDHa/zxNDFuQIOTg42GZPSXNohER/kvwZNFKxLXmFZz4Frv74VsYOkg==";
    };
    "@transcribe-cpp-linux-x64-cpu-vulkan-0.6.0.tgz" = fetchurl {
      url = "https://registry.npmjs.org/@transcribe-cpp/linux-x64-cpu-vulkan/-/linux-x64-cpu-vulkan-0.6.0.tgz";
      hash = "sha512-e263U+LEvahKQS907B+/gKymIQf0Znl8VzkD2VpJlkzYCj1W6dIkzr7qZcoy/EmKgmEg2g0xqapTZ0OrudIbUA==";
    };
    "@koromix-koffi-linux-x64-3.5.1.tgz" = fetchurl {
      url = "https://registry.npmjs.org/@koromix/koffi-linux-x64/-/koffi-linux-x64-3.5.1.tgz";
      hash = "sha512-JgonkVeXsic592tPyo7SWPouzxYRUi3dwHZwa7YY+Vkji1IYhz5CtmRzu8OP2wEINinPi1LtNDsvpa0y+a8MwA==";
    };
    # the detector (a .gguf, cached under the same naming scheme)
    "silero-vad-6.2.tgz" = fetchurl {
      url = "https://huggingface.co/handy-computer/silero-vad-v6.2-gguf/resolve/a9b2d61c20ae4ddf3644edb34969e8185a485448/silero-vad-v6.2-F32.gguf";
      hash = "sha256-DYcagAxCD91dGxejrqQpbRw5YI8P9KkpXrdkV+sciOY=";
    };
  };

  # patched rhwp source shared by the wasm engine and the native CLI
  rhwpSrc = callPackage ./rhwp/source.nix { ieumofficeSrc = src; };
  rhwpCore = callPackage ./rhwp-core.nix { inherit rhwpSrc; };
  rhwpCli = callPackage ./rhwp-cli.nix { inherit rhwpSrc; };
  localPatchNames = map (p: baseNameOf (toString p)) rhwpSrc.localPatches;
  # Without local fixes the rebuilt engine is IeumOffice's own; keep the vendored build.
  useRebuiltRhwp = withRhwpFixes && rhwpSrc.hasLocalPatches;
  # Our fixes to the rhwp-studio editor source (applied, in name order, to the
  # prefetched checkout before IeumOffice's own build-time studio patches run).
  studioPatches = lib.optionals (withRhwpFixes && builtins.pathExists ./rhwp/studio-patches) (
    map (name: ./rhwp/studio-patches + "/${name}") (
      lib.sort lib.lessThan (
        lib.filter (lib.hasSuffix ".patch") (lib.attrNames (builtins.readDir ./rhwp/studio-patches))
      )
    )
  );

  xlsx-sidecar = rustPlatform.buildRustPackage {
    pname = "ieumoffice-xlsx-sidecar";
    inherit version src;
    sourceRoot = "${src.name}/apps/sheets/native/xlsx-engine";
    cargoHash = "sha256-YZqBoranokH9agXXW0rjK80EdyAgQmenZWwf2CQorj8=";
    doCheck = false;
  };

  # text/thumbnail extraction sidecar (packages/file-parse, `npm run native:build`),
  # shipped as resources/native/ieum-parse-sidecar
  parse-sidecar = rustPlatform.buildRustPackage {
    pname = "ieumoffice-parse-sidecar";
    inherit version src;
    sourceRoot = "${src.name}/packages/file-parse/native/parse-sidecar";
    cargoHash = "sha256-n/J1cXsv0O8Uk+VEQKe9divBNNTJhqRepN4T/mClmhw=";
    doCheck = false;
  };

  # voice notes: recorder and tool (packages/voice-recorder, `tools/prepare-voice.mjs`),
  # shipped as resources/native/ieum-voice-{recorder,tool}; libopus is built with CMake
  voice-programs = rustPlatform.buildRustPackage {
    pname = "ieumoffice-voice-programs";
    inherit version src;
    sourceRoot = "${src.name}/packages/voice-recorder/native";
    cargoHash = "sha256-fiDLB2cOAhR39o0TLReZq2P031fCr3vav2AAOmXigZM=";
    nativeBuildInputs = [
      cmake
      pkg-config
    ];
    dontUseCmakeConfigure = true;
    buildInputs = [ alsa-lib ];
    doCheck = false;
  };

  # libraries Electron/Chromium dlopen at run time
  runtimeLibs = [
    libGL
    libnotify
    libsecret
    libva
    pipewire
    systemd
    wayland
    libxkbcommon
  ];
  withUiLanguage = import ./with-ui-language.nix { inherit lib symlinkJoin makeShellWrapper; };

  unwrapped = buildNpmPackage {
    pname = "ieumoffice";
    inherit version src;

    nodejs = nodejs_22;
    # fetched from the unpatched tree: postPatch (which needs jq) never touches
    # package-lock.json, and buildNpmPackage would run it in the fetcher too
    npmDeps = fetchNpmDeps {
      name = "ieumoffice-${version}-npm-deps";
      inherit src;
      hash = "sha256-fZXwL9JSwT7ttIK0HxNEl0htYdl+kL8pHE9B9SCFVXw=";
    };
    makeCacheWritable = true;

    patches = [
      # Sheets on Linux: the preload died in the sandbox, so .xlsx tabs stayed blank
      ./patches/0001-sheets-preload-system-memory-linux.patch
    ];

    env = {
      ELECTRON_SKIP_BINARY_DOWNLOAD = "1";
      PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = "1";
    };

    nativeBuildInputs = [
      jq
      makeShellWrapper
      wrapGAppsHook3
      autoPatchelfHook
    ];
    buildInputs = [
      gtk3
      gsettings-desktop-schemas
      # for the prebuilt speech engine (resources/speech/kit)
      stdenv.cc.cc.lib
    ];
    dontWrapGApps = true;
    # only the prebuilt speech engine is patched (postFixup)
    dontAutoPatchelf = true;

    postPatch = ''
          # the root postinstall downloads Electron; nixpkgs' Electron is used instead
          substituteInPlace package.json \
            --replace-fail '"postinstall": "install-electron",' ""

          # the sidecars are built by the xlsx-sidecar / parse-sidecar derivations
          substituteInPlace package.json \
            --replace-fail '"build:all": "npm run native:build -w @genoffice/file-parse && ' '"build:all": "'
          substituteInPlace apps/sheets/package.json \
            --replace-fail '"build": "npm run native:build && electron-vite build"' '"build": "electron-vite build"'

          # rhwp-studio is prefetched (no git / network in the sandbox)
          substituteInPlace apps/hwp/scripts/build-studio.mjs \
            --replace-fail '  fetchSource()
        checkPluginHooks()' '  checkPluginHooks()'

          # Don't symlink the CLI into ~/.local/bin from the nix store
          # (bin/ieumoffice-cli provides it); see package-bin.nix.
          substituteInPlace apps/shell/src/main/cli-link.ts \
            --replace-fail 'const outcome = installCliLink({ launcher })' \
              'const outcome = process.resourcesPath.startsWith("/nix/store/") ? { status: "skipped (nix store)" } : installCliLink({ launcher })'

          ${lib.optionalString useRebuiltRhwp ''
            # rhwp engine rebuilt from source with our fixes (rhwp-core.nix). Its
            # wasm-bindgen glue and wasm interface are identical to the vendored build.
            core=vendor/rhwp-core
            install -m644 ${rhwpCore}/{rhwp.js,rhwp.d.ts,rhwp_bg.wasm,rhwp_bg.wasm.d.ts} $core/
            ${lib.concatMapStrings (
              p: "install -m644 ${p} $core/patches/${baseNameOf (toString p)}\n"
            ) rhwpSrc.localPatches}
            sha=$(sha256sum $core/rhwp_bg.wasm | cut -d' ' -f1)
            jq --arg sha "$sha" --argjson extra '${builtins.toJSON localPatchNames}' \
              '.version += "-nix" | .rhwp.wasmSha256 = $sha | .rhwp.patches += $extra' \
              $core/package.json > $core/package.json.new
            mv $core/package.json.new $core/package.json

          ''}# Third-party notices are generated in buildPhase without network; the rhwp
          # crate list (needs a git checkout + cargo metadata) stays a pointer.
          substituteInPlace apps/shell/electron-builder.cjs \
            --replace-fail '    ensureThirdPartyNotices()
      ' ""
    '';

    buildPhase = ''
      runHook preBuild

      # nixpkgs' Electron where the npm package would have downloaded it
      # (electron-builder copies it into the app and reads LICENSES.chromium.html)
      rm -rf node_modules/electron/dist
      cp -r ${electron.dist} node_modules/electron/dist
      chmod -R u+w node_modules/electron/dist

      mkdir -p apps/sheets/native/xlsx-engine/target/release
      cp ${xlsx-sidecar}/bin/xlsx-sidecar apps/sheets/native/xlsx-engine/target/release/
      mkdir -p packages/file-parse/native/parse-sidecar/target/release
      cp ${parse-sidecar}/bin/ieum-parse-sidecar packages/file-parse/native/parse-sidecar/target/release/

      mkdir -p packages/voice-recorder/native/target/release
      cp ${voice-programs}/bin/ieum-voice-{recorder,tool} packages/voice-recorder/native/target/release/

      # speech kit of voice notes: prepare.mjs unpacks the prefetched packages and
      # loads the (prebuilt) engine once to check it
      mkdir -p vendor/speech-kit/.cache
      ${lib.concatStrings (
        lib.mapAttrsToList (name: file: ''
          cp ${file} vendor/speech-kit/.cache/${name}
        '') speechKit
      )}
      LD_LIBRARY_PATH=${lib.makeLibraryPath [ stdenv.cc.cc.lib ]} node vendor/speech-kit/prepare.mjs

      mkdir -p vendor/drawio/.cache/${drawioVersion}
      cp ${drawWar} vendor/drawio/.cache/${drawioVersion}/draw.war

      mkdir -p apps/hwp/node_modules/.cache/libhangul-hanja/${hanjaCommit}
      cp ${hanja} apps/hwp/node_modules/.cache/libhangul-hanja/${hanjaCommit}/hanja.txt

      mkdir -p apps/hwp/node_modules/.cache/rhwp-studio
      cp -r ${rhwpStudio} apps/hwp/node_modules/.cache/rhwp-studio/${rhwpTag}
      chmod -R u+w apps/hwp/node_modules/.cache/rhwp-studio
      ${lib.concatMapStrings (p: ''
        echo "applying studio patch ${baseNameOf (toString p)}"
        patch -p1 --no-backup-if-mismatch -d apps/hwp/node_modules/.cache/rhwp-studio/${rhwpTag} < ${p}
      '') studioPatches}

      npm run build:all
      node tools/gen-third-party-notices.mjs

      pushd apps/shell
      npx electron-builder --linux --dir --publish never \
        -c.electronDist=$PWD/../../node_modules/electron/dist \
        -c.electronVersion=${electron.version}
      popd

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall

      app=$out/opt/IeumOffice
      mkdir -p $out/opt $out/bin
      cp -r apps/shell/release/linux-unpacked $app
      rm -f $app/chrome-sandbox $app/resources/app-update.yml $app/resources/default_app.asar
      # musl build of koffi in the speech kit; the glibc one is used
      rm -rf $app/resources/speech/kit/linux-x64/node_modules/@koromix/koffi-linux-x64/musl_x64

      # icons, desktop entry, MIME types, "new document" templates
      for s in 16 32 48 64 128 256 512; do
        install -Dm644 apps/shell/build/icons/''${s}x''${s}.png \
          $out/share/icons/hicolor/''${s}x''${s}/apps/ieumoffice.png
      done
      install -Dm644 ${./ieumoffice.desktop} $out/share/applications/ieumoffice.desktop
      substituteInPlace $out/share/applications/ieumoffice.desktop --subst-var out
      # electron-builder writes this only into the deb (--dir builds none). Copy of
      # the deb's, minus the generic <icon> lines (see package-bin.nix).
      install -Dm644 ${./ieumoffice.xml} $out/share/mime/packages/ieumoffice.xml
      mkdir -p $out/share/templates
      cp $app/resources/shell-new/blank.docx "$out/share/templates/IeumOffice Document.docx"
      cp $app/resources/shell-new/blank.xlsx "$out/share/templates/IeumOffice Spreadsheet.xlsx"
      cp $app/resources/shell-new/blank.pptx "$out/share/templates/IeumOffice Presentation.pptx"

      runHook postInstall
    '';

    postFixup = ''
      app=$out/opt/IeumOffice
      autoPatchelf $app/resources/speech

      # Wrapped in place: the bundled CLI (resources/cli/ieumoffice) and the app's
      # headless export start ../../ieumoffice directly, so they need the env too.
      #
      # ulimit: raise the soft open-files limit (often 1024 in desktop sessions) to
      # the hard limit. Chromium raises it only for the browser process, after the
      # zygote is forked, so renderers keep 1024. The HWP editor keeps one fd per
      # local font it touches; at 1024 the next font blob() deadlocks and the editor
      # freezes.
      #
      # CHROME_DEVEL_SANDBOX: nixpkgs' source-built Chromium traps (SIGILL) when it
      # is unset; any value makes it fall back to the user-namespace sandbox.
      wrapProgramShell $app/ieumoffice \
        --run 'ulimit -Sn "$(ulimit -Hn)" 2>/dev/null || true' \
        --set-default CHROME_DEVEL_SANDBOX "" \
        "''${gappsWrapperArgs[@]}" \
        --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibs} \
        --suffix PATH : ${lib.makeBinPath [ xdg-utils ]} \
        --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations --enable-wayland-ime=true}}"

      ln -s $app/ieumoffice $out/bin/ieumoffice
      # bundled command line tool (runs genoffice.cjs on the app's Electron in node mode)
      ln -s $app/resources/cli/ieumoffice $out/bin/ieumoffice-cli
    '';

    passthru = {
      inherit
        rhwpSrc
        rhwpCore
        rhwpCli
        xlsx-sidecar
        parse-sidecar
        voice-programs
        speechKit
        rhwpStudio
        hanja
        drawWar
        ;
    };

    meta = {
      description = "Free, open-source AI office suite (Word, Excel, PowerPoint, PDF, HWP, Markdown, ...)";
      homepage = "https://github.com/pblsketch/ieumoffice";
      license = lib.licenses.asl20;
      platforms = [ "x86_64-linux" ];
      mainProgram = "ieumoffice";
    };
  };
in
withUiLanguage uiLanguage unwrapped

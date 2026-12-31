# IeumOffice from the upstream release .deb (prebuilt Electron app),
# patched with autoPatchelfHook — same approach as viber / hancom_hangul_nix.
{
  lib,
  symlinkJoin,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  makeShellWrapper,
  wrapGAppsHook3,
  asar,
  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  cairo,
  cups,
  dbus,
  expat,
  glib,
  gtk3,
  libdrm,
  libgbm,
  libGL,
  libnotify,
  libsecret,
  libuuid,
  libva,
  libxcrypt-legacy,
  libxkbcommon,
  nspr,
  nss,
  pango,
  pipewire,
  systemd,
  wayland,
  xdg-utils,
  libx11,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxrandr,
  libxcb,
  libxtst,
  libxscrnsaver,
  libxshmfence,
  # UI language, e.g. "ko". null follows the OS locale (LANG). Sets upstream's
  # GENOFFICE_LANG as a default, so GENOFFICE_LANG=... at run time still wins.
  uiLanguage ? null,
  # rhwp engine to use instead of the bundled one (rhwp-core.nix output); null = as shipped
  rhwpCore ? null,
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
  version = "0.14.5";

  # libraries Electron/Chromium dlopen at run time (not in DT_NEEDED)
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

  unwrapped = stdenv.mkDerivation {
    pname = "ieumoffice";
    inherit version;

    src = fetchurl {
      url = "https://github.com/pblsketch/ieumoffice/releases/download/v${version}/ieumoffice_${version}_amd64.deb";
      hash = "sha256-Qbr1xL02pZVmTc3+Tlgw5PF7ps9hY9YakjS4mvxoKic=";
    };

    nativeBuildInputs = [
      dpkg
      autoPatchelfHook
      makeShellWrapper
      wrapGAppsHook3
      asar
    ];

    buildInputs = [
      alsa-lib
      at-spi2-atk
      at-spi2-core
      cairo
      cups
      dbus
      expat
      glib
      gtk3
      libdrm
      libgbm
      libuuid
      # libcrypt.so.1 for the bundled Python's _crypt module (resources/python, since 0.13.9)
      libxcrypt-legacy
      nspr
      nss
      pango
      stdenv.cc.cc.lib
      libx11
      libxcomposite
      libxdamage
      libxext
      libxfixes
      libxrandr
      libxcb
      libxtst
      libxscrnsaver
      libxshmfence
    ]
    ++ runtimeLibs;

    unpackPhase = ''
      runHook preUnpack
      dpkg-deb -x $src .
      runHook postUnpack
    '';

    dontConfigure = true;
    dontBuild = true;
    dontWrapGApps = true; # wrapped manually below together with the Electron flags

    installPhase = ''
      runHook preInstall

      mkdir -p $out/bin $out/opt
      cp -r opt/IeumOffice $out/opt/IeumOffice
      cp -r usr/share $out/share

      app=$out/opt/IeumOffice
      # The nix store is nosuid, so the setuid sandbox helper cannot work;
      # without it Chromium uses the user-namespace sandbox instead.
      rm -f $app/chrome-sandbox
      # Not a deb install anymore (the in-app updater is AppImage-only on Linux anyway).
      rm -f $app/resources/package-type $app/resources/app-update.yml $app/resources/apparmor-profile

      # musl build of koffi in the speech kit (since 0.14.x); the glibc one is used
      rm -rf $app/resources/speech/kit/linux-x64/node_modules/@koromix/koffi-linux-x64/musl_x64

      # On every launch the app symlinks its CLI launcher into /usr/local/bin or
      # ~/.local/bin. From the nix store that link would pin a store path and
      # shadow bin/ieumoffice, so skip it there (bin/ieumoffice-cli provides the CLI).
      asar extract $app/resources/app.asar asar-src
      substituteInPlace asar-src/out/main/shell-main.js \
        --replace-fail 'const outcome = installCliLink({ launcher });' \
          'const outcome = process.resourcesPath.startsWith("/nix/store/") ? { status: "skipped (nix store)" } : installCliLink({ launcher });'

      # Sheets on Linux, same fix as patches/0001-sheets-preload-system-memory-linux.patch:
      # process.getSystemMemoryInfo() throws in the sandboxed preload, which left
      # every .xlsx tab blank. The main process passes the size instead.
      # (runtime$a is the Sheets module's runtime in this release's bundle.)
      substituteInPlace asar-src/out/main/shell-main.js \
        --replace-fail 'preload: runtime$a.preloadPath,' \
          'preload: runtime$a.preloadPath, additionalArguments: ["--system-memory-bytes=" + require("node:os").totalmem()],'
      grep -A12 '^function createSheetsView(' asar-src/out/main/shell-main.js | grep -q -e '--system-memory-bytes=' \
        || { echo "Sheets view not patched: check the runtime variable name"; exit 1; }
      substituteInPlace $app/resources/modules/sheets/preload/index.js \
        --replace-fail 'systemMemoryBytes: process.getSystemMemoryInfo().total * 1024,' \
          'systemMemoryBytes: (() => { try { return process.getSystemMemoryInfo().total * 1024; } catch { const p = "--system-memory-bytes="; return Number(process.argv.find((a) => a.startsWith(p))?.slice(p.length)) || void 0; } })(),'
      rm $app/resources/app.asar
      asar pack asar-src $app/resources/app.asar
      rm -rf asar-src

      ${
        lib.optionalString (rhwpCore != null) ''
          # Rebuilt rhwp engine (rhwp-core.nix): same wasm-bindgen glue and wasm
          # interface as the bundled one, so only the module itself is swapped.
          for f in $app/resources/wasm/rhwp_bg.wasm $app/resources/modules/hwp/renderer/studio/assets/rhwp_bg-*.wasm; do
            [ -e "$f" ] || { echo "missing rhwp wasm: $f"; exit 1; }
            install -m644 ${rhwpCore}/rhwp_bg.wasm "$f"
          done

        ''
      }# Same fix as the deb postinst: let MIME types use the generic icons.
      sed -i '/<icon name="x-office-document"/d' $out/share/mime/packages/ieumoffice.xml

      substituteInPlace $out/share/applications/ieumoffice.desktop \
        --replace-fail "Exec=/opt/IeumOffice/ieumoffice" "Exec=$out/bin/ieumoffice"

      # "New document" templates (the deb copies them to /usr/share/templates)
      mkdir -p $out/share/templates
      cp $app/resources/shell-new/blank.docx "$out/share/templates/IeumOffice Document.docx"
      cp $app/resources/shell-new/blank.xlsx "$out/share/templates/IeumOffice Spreadsheet.xlsx"
      cp $app/resources/shell-new/blank.pptx "$out/share/templates/IeumOffice Presentation.pptx"

      runHook postInstall
    '';

    postFixup = ''
      app=$out/opt/IeumOffice
      # Wrapped in place: the bundled CLI (resources/cli/ieumoffice) and the app's
      # headless export start ../../ieumoffice directly, so they need the env too.
      #
      # ulimit: raise the soft open-files limit (often 1024 in desktop sessions) to
      # the hard limit. Chromium raises it only for the browser process, after the
      # zygote is forked, so renderers keep 1024. The HWP editor keeps one fd per
      # local font it touches; at 1024 the next font blob() deadlocks and the editor
      # freezes.
      wrapProgramShell $app/ieumoffice \
        --run 'ulimit -Sn "$(ulimit -Hn)" 2>/dev/null || true' \
        "''${gappsWrapperArgs[@]}" \
        --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibs} \
        --suffix PATH : ${lib.makeBinPath [ xdg-utils ]} \
        --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations --enable-wayland-ime=true}}"

      ln -s $app/ieumoffice $out/bin/ieumoffice
      # bundled command line tool (runs genoffice.cjs on the app's Electron in node mode)
      ln -s $app/resources/cli/ieumoffice $out/bin/ieumoffice-cli
    '';

    meta = {
      description = "Free, open-source AI office suite (Word, Excel, PowerPoint, PDF, HWP, Markdown, ...)";
      homepage = "https://github.com/pblsketch/ieumoffice";
      license = lib.licenses.asl20;
      sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
      platforms = [ "x86_64-linux" ];
      mainProgram = "ieumoffice";
    };
  };
in
withUiLanguage uiLanguage unwrapped

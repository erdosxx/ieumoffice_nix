# IeumOffice (이음오피스) for Nix

Nix flake for [IeumOffice](https://github.com/pblsketch/ieumoffice), a free
open-source office suite (Word, Excel, PowerPoint, PDF, HWP/HWPX, Markdown,
mind maps, draw.io diagrams) with AI.

## Run

```shell
nix run github:erdosxx/ieumoffice_nix                    # GUI (source build)
nix run github:erdosxx/ieumoffice_nix -- report.hwpx
nix run github:erdosxx/ieumoffice_nix#cli -- --help      # command line tool
nix run github:erdosxx/ieumoffice_nix#ieumoffice-bin     # from the release .deb
```

## Versions

| Package | Upstream |
| --- | --- |
| `ieumoffice` (source) | `main` at [`bfc9f40`](https://github.com/pblsketch/ieumoffice/commit/bfc9f40324ee8a20683c8359fa4fffe3a70619fc) (v0.14.5 + 2 commits), version `0.14.5-unstable-2026-12-30` |
| `ieumoffice-bin` (deb) | release [v0.14.5](https://github.com/pblsketch/ieumoffice/releases/tag/v0.14.5) |
| `rhwp-core`, `rhwp-cli` | rhwp 0.9.3 + the source build's `vendor/rhwp-core` patches (97, `0.9.3-ieum.63`) + `rhwp/patches` (1) |

## Outputs

| Output                    | Description                                                     |
| ------------------------- | --------------------------------------------------------------- |
| `packages.*.ieumoffice`   | **Built from source** (default)                                 |
| `packages.*.ieumoffice-bin` | Upstream release `.deb`, patched with `autoPatchelfHook`      |
| `apps.*.default` / `apps.*.cli` | GUI / `ieumoffice-cli`                                    |
| `overlays.default`        | Adds `pkgs.ieumoffice` and `pkgs.ieumoffice-bin`               |

Both packages install:

- `bin/ieumoffice`: the GUI.
- `bin/ieumoffice-cli`: the bundled CLI (`info`, `convert`, `render`, `hwp`, `sheet`, `mcp`, ...).
- A desktop entry, icons, MIME types and "new document" templates.

## Use in NixOS / home-manager

```nix
inputs.ieumoffice = {
  url = "github:erdosxx/ieumoffice_nix";
  inputs.nixpkgs.follows = "nixpkgs";
};

home.packages = [ inputs.ieumoffice.packages.${system}.default ];   # or .ieumoffice-bin
```

## UI language

The UI follows the OS locale (`LANG`), so it is English with `en_US.UTF-8`. To
fix the language, use `uiLanguage` (works for both packages):

```nix
inputs.ieumoffice.packages.${system}.default.override { uiLanguage = "ko"; }
```

- It sets upstream's `GENOFFICE_LANG` in `bin/ieumoffice`, `bin/ieumoffice-cli`
  and the desktop entry. Every module (home, docs, sheets, HWP, ...) reads it.
- It is a thin wrapper around the unchanged package (`passthru.unwrapped`), so
  changing the language never rebuilds the app.
- Supported values: `zh en ja ko fr de es th id ru ar pt it pl cs nl ms he hi
  zh-TW vi`. Anything else fails at evaluation.
- While it is set, a language picked in the app's settings lasts only until the
  next start. To override it for one run: `GENOFFICE_LANG=en ieumoffice`.
- Without the option (`null`, the default), you can still choose the language in
  the app's own settings. The app stores it in
  `~/.config/IeumOffice/app-settings.json`.

## How the source build works (`package-source.nix`)

- The two Rust sidecars are built with `rustPlatform.buildRustPackage`:
  `xlsx-sidecar` (`apps/sheets/native/xlsx-engine`) and `parse-sidecar`
  (`packages/file-parse/native/parse-sidecar`, text and thumbnail extraction,
  shipped as `resources/native/ieum-parse-sidecar`). Their `native:build`
  steps are removed from the npm build, and the binaries are placed where
  electron-builder expects them.
- The other wasm modules (`hwp5-wasm`, `print-layout`, `whiteboard-engine`)
  are committed prebuilt upstream and used as is.
- The npm workspace is installed with `buildNpmPackage`. Its `npmDeps` are
  fetched with `fetchNpmDeps` from the unpatched tree (hash in `npmDeps.hash`):
  `buildNpmPackage` would run `postPatch`, which needs `jq`, in the fetcher too,
  and `postPatch` never touches `package-lock.json`. The
  root `postinstall` (Electron download) is removed. nixpkgs `electron_43` is
  placed in `node_modules/electron/dist`.
- The upstream build downloads three things itself. They are prefetched and put
  in its caches:
  - `rhwp-studio`: sparse `fetchgit` of `edwardkim/rhwp` at the pinned commit,
    without the GBs of sample documents. `rhwp/studio-patches/*.patch` (our
    editor fixes, in name order) are applied to it with `patch -p1` before
    IeumOffice's own build-time studio patches (`apps/hwp/scripts/rhwp-patches.mjs`)
    run; `withRhwpFixes = false` leaves them out. The deb ships a prebuilt
    editor, so these apply to the source build only.
  - libhangul `hanja.txt`.
  - draw.io `draw.war`.
- `npm run build:all` runs, then `electron-builder --linux --dir` on top of the
  nixpkgs Electron. The output is the same layout as the official deb, under
  `opt/IeumOffice`.
- `THIRD-PARTY-NOTICES.txt` is generated offline. The two Rust crate lists
  (which need `cargo metadata` with network) remain pointers.

## Nix-specific adjustments (both packages)

- `chrome-sandbox` is removed. The nix store is `nosuid`, so Chromium uses its
  user-namespace sandbox instead. The source build also sets
  `CHROME_DEVEL_SANDBOX=""`; nixpkgs' source-built Chromium crashes (SIGILL)
  without it.
- The Electron binary is wrapped **in place** (`opt/IeumOffice/ieumoffice`).
  The bundled CLI and the headless export (`convert … --to pdf`, `render`)
  start that path directly, so they get the same environment.
- The wrapper raises the soft open-files limit (`ulimit -Sn`) to the hard
  limit. Desktop sessions usually start programs with a soft limit of 1024.
  Chromium raises it only for its browser process, after the zygote is forked,
  so every renderer keeps 1024. The HWP editor keeps a file descriptor open for
  each installed font it touches (font picker previews, name lookups, font data
  for its renderer). With thousands of fonts it reaches 1024, and the next
  `FontData.blob()` deadlocks in a synchronous `BlobRegistry::Register` call.
  The editor then freezes on font changes, in the official build too.
- The app normally symlinks its CLI into `/usr/local/bin` or `~/.local/bin` on
  every launch. That is disabled when running from `/nix/store`: the link would
  pin a store path and shadow `bin/ieumoffice`. Use `ieumoffice-cli`, or
  `ln -s $(which ieumoffice-cli) ~/.local/bin/ieumoffice` if agent tools expect
  the `ieumoffice` name.
- Sheets: `patches/0001-sheets-preload-system-memory-linux.patch` (the deb gets
  the same edit in its bundles). Since v0.14.5 the Sheets preload calls
  `process.getSystemMemoryInfo()` while it loads. In a sandboxed renderer on
  Linux that throws (`/proc/meminfo` is hidden), the page gets no
  `window.desktopApi`, and every workbook, new or opened, stays blank. The main
  process passes `os.totalmem()` instead. Drop it once upstream has a fix.
- The in-app updater is inactive. Upstream only enables it for AppImage on
  Linux, and the updater files are removed. Update by bumping this flake.
- Wayland: set `NIXOS_OZONE_WL=1` to run natively on Wayland.

## rhwp engine rebuilt from source (`rhwp-core.nix`)

IeumOffice ships the rhwp HWP/HWPX engine prebuilt as `vendor/rhwp-core/rhwp_bg.wasm`.
`rhwp-core.nix` rebuilds it so engine bugs can be fixed here. The rebuilt engine
replaces the shipped one only while `rhwp/patches/` has patches. It has one
(native font loading performance, see below), so both packages run the rebuilt
engine. `flake.nix` swaps the deb's engine only when both are built from the
same rhwp version (`debRhwpVersion`): v0.14.5 ships `0.9.3-ieum.63`, the engine
the source build has in `vendor/rhwp-core` (v0.14.4 still had rhwp 0.9.1 and
kept its own).

- Source: rhwp 0.9.3 from crates.io. Its `src/` and `build.rs` are
  byte-identical, file by file, to the tag IeumOffice pins (`d29161a`).
  Two IeumOffice patches change workspace crates that the crate takes from
  crates.io: 0094 (`crates/rhwp-password-crypto`) and 0106
  (`vendor/rhwp-pdf-import-backend`). Those two come from the tag (sparse
  fetch) through `[patch.crates-io]`. `rhwp/Cargo.lock` is the crate's own
  lock without the registry source and checksum of these two.
- Patches: IeumOffice's own patches (`vendor/rhwp-core/patches`, in the order of
  its `package.json`), then `rhwp/patches/*.patch` in name order (the
  directory may be absent).
- The fetching and patching live in `rhwp/source.nix`, a single patched-source
  derivation shared by `rhwp-core.nix` (wasm engine) and `rhwp-cli.nix`
  (native command line tools), so both run the same code.
- Build: `cargo build --target wasm32-unknown-unknown`, then
  `wasm-bindgen --target web` (0.2.127, as locked), then `wasm-opt -O`. This is
  the same as upstream's `wasm-pack build --target web --release`.
- The generated `rhwp.js` glue is byte-identical to IeumOffice's, and the wasm
  import/export interface is identical (checked again at `bfc9f40`; the
  typings differ only in declaration order). With local patches, the source
  package copies the engine into `vendor/rhwp-core`, and the deb package swaps
  its two `rhwp_bg.wasm` copies.
- The deb (a release) and the source build (a commit) can carry different
  `vendor/rhwp-core` patch sets (v0.14.4 had 79 patches on rhwp 0.9.1 against
  97 on 0.9.3 at `57c43cf`; v0.14.5 and `bfc9f40` are the same). Before swapping the deb's engine
  (`debRhwpVersion` in `flake.nix`), check that the rebuilt engine matches the
  deb's engine interface (wasm imports and exports).
- Rendering with the rebuilt engine without our patches is identical to the
  official build. The only differences in a 48-document comparison were
  IeumOffice's own run-to-run noise, which also appears official-vs-official.

| Option | Effect |
| --- | --- |
| `ieumoffice.override { withRhwpFixes = false; }` | source build with the vendored prebuilt engine even when `rhwp/patches` has fixes |
| `ieumoffice-bin.override { rhwpCore = null; }` | deb build with the shipped engine even when `rhwp/patches` has fixes |
| `packages.*.rhwp-core` | the engine alone (`rhwp.js`, `rhwp_bg.wasm`, typings) |
| `packages.*.rhwp-cli` | native `rhwp`, `rhwp-q`, `rhwp-agent` from the same patched source |

### rhwp command line tools (`rhwp-cli.nix`)

`rhwp-core` contains no executables. `rhwp-cli` builds the crate's binaries
natively from `rhwp/source.nix`, like upstream's
`cargo build --release --features native-skia`:

```sh
nix build .#rhwp-cli          # or: nix profile install .#rhwp-cli
./result/bin/rhwp info file.hwp
./result/bin/rhwp export-svg file.hwp
./result/bin/rhwp export-png file.hwp -o out   # native-skia
```

- `native-skia` enables the Skia renderer: `export-png`, `export-sixel`,
  `export-kitty`. skia-bindings would download rust-skia's prebuilt
  binaries, which the sandbox forbids, so Skia is compiled from source (as in
  nixpkgs' neovide): `rhwp/skia.nix` provides `SKIA_SOURCE_DIR` (rust-skia/skia
  `m158.4`, the tag skia-bindings 0.158.0 pins, plus the externals from
  `rhwp/skia-externals.json`). When skia-bindings is bumped, update the tag
  and the externals (from skia's `DEPS`).
- `rhwp-cli.override { withSkia = false; }` builds the default features only.
- Release profile: thin LTO with 16 codegen units
  (`CARGO_PROFILE_RELEASE_LTO`, `CARGO_PROFILE_RELEASE_CODEGEN_UNITS`) instead of
  rhwp's `lto = true`, `codegen-units = 1`, which runs LTO and code generation
  on one core. On a 32-core builder the build takes 9.5 min instead of 30.4 min;
  PNG, SVG and PDF output is byte-identical, run time is the same (export-png
  of two 3.5 MB documents, CPU time within 2 %), the binaries are 18-29 %
  larger. `rhwp-core` keeps the upstream profile.

- `rhwp`: viewer / converter / exporter (`rhwp --help`)
- `rhwp-q`: document queries and diagnostics
- `rhwp-agent`: agent tooling
- `font-metric-gen` (`dev-tools` feature) is not built.

The overlay provides it as `pkgs.rhwp-cli` (also `ieumoffice.rhwpCli`).

## Upstream bugs patched here

- **`rhwp export-png` takes 7-45 s and 1.5-2.3 GB per document** on a system
  with thousands of fonts installed (here 3,868), even for an 18 KB file.
  `rhwp/patches/0001-native-font-loading-performance.patch`:
  - a PostScript name the document asks for is looked up with fontconfig
    (`FC_POSTSCRIPT_NAME`) and only that family's Skia style set is searched,
    instead of creating a typeface for every installed face (9,792 font-file
    opens per run);
  - the whole-program SHA-256 identities (`SHA256(bytes)` and
    `SHA256(bytes || face index)`) come from one pass and are remembered per
    process for byte-identical programs (`src/renderer/program_digest.rs`),
    so a 25 MB CJK collection is no longer hashed again for every
    bold/italic/source variant (1,138 MB hashed per run -> 184 MB on an
    i7-3612QE without SHA instructions);
  - a cached webfont (`~/.cache/rhwp/webfonts`) that was verified once gets a
    `verified.stamp` (size, mtime, inode, receipt hash) and is not re-hashed
    while that stays the same; each supply is prepared once per run;
  - `font_mgr.match_family_style` for explicit TrueType text is cached like
    the neighbouring lookups (Skia's fontconfig backend re-ran `FcFontMatch`
    and mapped the font file for every text run).

  Result on 5 documents (all pages): 7.4-45.6 s -> 1.75-4.2 s
  (3.0-10.8x), peak RSS 15-30 % lower; all 33 PNG pages byte-identical to
  the unpatched build. Most of the remaining RSS is font files mapped from disk
  (clean page cache). The fontconfig lookup is Linux-only (other systems keep
  the full PostScript index); the wasm engine gets only the one-pass digest
  (not memoized, so no font copies are kept in the wasm heap).

- **Opening an HWP/HWPX file takes 2.5-3x as long as a .docx** on a system
  with thousands of fonts (here 3,594 seen by the editor). On every open the
  editor (`rhwp-studio/src/core/local-fonts.ts`) loads its stored PC-font list
  (`rhwp-local-fonts` in localStorage, 2.8 MB) and normalizes every name of
  every font three times over (`normalizeSnapshot` -> `makeSnapshot` ->
  `cacheLocalFontSnapshot`), each time with NFC normalization, regexes and
  Korean `localeCompare` sorts: about 5 s of main thread on an i7-3612QE.
  `rhwp/studio-patches/0001-local-fonts-normalize-once.patch` caches the two
  pure name normalizations, sorts with one shared `Intl.Collator('ko')` (the
  same order as `localeCompare(b, 'ko')`) and does not re-normalize a list
  `normalizeLocalFontRecords` itself produced (it is idempotent; checked on the
  3,594-font list).

  Result: the editor's own load time for an 8-page HWP 3,388 ms -> 845 ms;
  editor busy until 12.8 s -> 7.3 s (fresh profile) and 15.5 s -> 9.5 s (with
  the stored list), 2 runs each. The font list, `getLocalFonts()` and
  `resolveLocalFont()` for all 12,953 names are byte-identical to the
  unpatched code, and the rendered pages of 3 documents are pixel-identical.
  Still per open and not addressed: reading, sanitizing and hashing the
  document's font files (~1-2 s) and recompiling the 27 MB rhwp wasm (no
  compiled-wasm cache for the `genoffice-app://` scheme).

- **HWP editor freezes on font changes** (#488): see the open-files limit note
  above. Since v0.13.0 upstream ships the same fix as a launcher,
  `resources/ieumoffice-launch` (`ulimit -Sn` to the hard limit), and the deb's
  postinst points the desktop entry at it. Our wrapper stays: it is on the
  Electron binary itself, so it also covers `bin/ieumoffice`, the bundled CLI
  and the headless export, which never go through that launcher.

### Fixed upstream (our patches dropped)

- **HWP table column narrower than stored, with text pushed out of the cell**
  ([ieumoffice#490](https://github.com/pblsketch/ieumoffice/issues/490),
  [rhwp#8626](https://github.com/edwardkim/rhwp/issues/8626)). Our
  `rhwp/patches/0001-table-stale-width-consensus.patch` (until 0.12.12) is
  replaced by IeumOffice's `0047-stale-table-width-rows-outvote.patch` (in
  v0.13.0), which no longer lets ours apply. It draws such tables at the cell
  widths, as Hancom's print does. Checked with the issue's document: 영 수 인
  is drawn at full width with the text inside.
- **HWP 파일 → 문서 정보: 닫기 does nothing** (`this.onConfirm is not a
  function`, #487). `DocumentInfoDialog` defines `onConfirm()` since v0.13.0;
  both packages dropped their patch.

## Updating to a new release

1. `package-bin.nix`: bump `version` and update the `.deb` `hash`.
2. `package-source.nix`: set `rev` (a tag is `"v${version}"`) and `version`
   (`X.Y.Z-unstable-YYYY-MM-DD` for a commit), then update `src.hash`,
   `cargoHash` and `npmDeps.hash`.
3. If upstream changed them, update the pinned inputs:
   - `vendor/rhwp-core/package.json`: `rhwp.tag` / `rhwp.commit` give
     `rhwpTag` and the `rhwpStudio` rev. The sparse patterns are in
     `apps/hwp/scripts/build-studio.mjs`.
   - `apps/hwp/scripts/hanja-dict.mjs`: `HANJA_COMMIT`.
   - `vendor/drawio/drawio.json`: the draw.io version and sha256.
   - The Electron major (`electron_43`) in `package.json`.

4. Check every local patch against the new tree: the `substituteInPlace
   --replace-fail` calls in both packages fail the build when their target
   changes, and `rhwp/patches/*.patch` must still apply after the new
   `vendor/rhwp-core/patches` list. `rhwp/studio-patches/*.patch` must apply
   to the new `rhwpStudio` checkout without breaking the anchors of
   IeumOffice's studio patches. Drop the ones upstream has fixed.

Set a hash to `lib.fakeHash`, build, and copy the `got:` value Nix prints.

# rhwp source as IeumOffice builds it: rhwp 0.9.3 + IeumOffice's patches
# (vendor/rhwp-core/patches, in the order of vendor/rhwp-core/package.json) +
# our fixes in ./patches/*.patch, if any. Shared by ../rhwp-core.nix (wasm
# engine) and ../rhwp-cli.nix (native command line tools), so both run the same
# code. With no local patches this is exactly IeumOffice's engine source.
{
  lib,
  stdenvNoCC,
  fetchCrate,
  fetchgit,
  git,
  jq,
  # IeumOffice source tree (provides vendor/rhwp-core/{patches,package.json})
  ieumofficeSrc,
  # apply ./patches (false = IeumOffice's engine as shipped, for comparisons)
  withFixes ? true,
}:

let
  # our engine fixes, applied after IeumOffice's patches in name order
  # (the directory may be absent when upstream has taken all of them)
  localPatches = lib.optionals (withFixes && builtins.pathExists ./patches) (
    map (name: ./patches + "/${name}") (
      lib.sort lib.lessThan (
        lib.filter (lib.hasSuffix ".patch") (lib.attrNames (builtins.readDir ./patches))
      )
    )
  );

  version = "0.9.3";
  # vendor/rhwp-core/package.json -> rhwp.commit (the v0.9.3 tag)
  rhwpCommit = "d29161a12171a8dab4982089752b25414fd2bd4f";

  # The crates.io package is byte-identical to the tag's src/ and build.rs
  # (verified file by file); ./Cargo.lock is the crate's own lock, except for
  # the two crates below. IeumOffice's patches touch src/, tests/ (which the
  # crate does not ship) and two workspace crates that the crate depends on
  # through crates.io: crates/rhwp-password-crypto (0094) and
  # vendor/rhwp-pdf-import-backend (0106).
  crate = fetchCrate {
    pname = "rhwp";
    inherit version;
    hash = "sha256-Kvtf73lp+k46xB6iFYoQLwtKz7iHzSYHmLFeJ6Ajano=";
  };

  # The two patched workspace crates, from the tag (the repository itself is
  # several GB: sparse fetch). Same versions as the crate's lock
  # (rhwp-password-crypto 0.1.1, rhwp-pdf-import-backend 0.3.78-rhwp.2).
  workspaceCrates = fetchgit {
    url = "https://github.com/edwardkim/rhwp.git";
    rev = rhwpCommit;
    sparseCheckout = [
      "/crates/rhwp-password-crypto/"
      "/vendor/rhwp-pdf-import-backend/"
    ];
    nonConeMode = true;
    hash = "sha256-QTncfjqeSuG0q8uA/ky/Cfo7kAzr2d+toeYnlHUlfNM=";
  };
in
stdenvNoCC.mkDerivation {
  pname = "rhwp-src" + lib.optionalString (!withFixes) "-unfixed";
  inherit version;
  src = crate;

  nativeBuildInputs = [
    git
    jq
  ];

  prePatch = ''
    cp ${./Cargo.lock} Cargo.lock
    chmod u+w Cargo.lock

    mkdir -p crates vendor
    cp -r ${workspaceCrates}/crates/rhwp-password-crypto crates/
    cp -r ${workspaceCrates}/vendor/rhwp-pdf-import-backend vendor/
    chmod -R u+w crates vendor
    # The backend's sibling vendor crates are published on crates.io with the
    # same locked versions; use those instead of the ../ paths of the monorepo.
    sed -i '/^path = "\.\.\//d' vendor/rhwp-pdf-import-backend/Cargo.toml

    cat >> Cargo.toml <<'EOF'

    [patch.crates-io]
    rhwp-password-crypto = { path = "crates/rhwp-password-crypto" }
    rhwp-pdf-import-backend = { path = "vendor/rhwp-pdf-import-backend" }
    EOF
  '';

  postPatch = ''
    core=${ieumofficeSrc}/vendor/rhwp-core
    for p in $(jq -r '.rhwp.patches[]' $core/package.json); do
      echo "applying IeumOffice patch $p"
      # test files are not part of the crate
      git apply --exclude='tests/*' "$core/patches/$p"
    done
  ''
  + lib.concatMapStrings (p: ''
    echo "applying ${baseNameOf (toString p)}"
    git apply ${p}
  '') localPatches;

  dontConfigure = true;
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    cp -r . $out
  '';

  passthru = {
    inherit
      crate
      workspaceCrates
      rhwpCommit
      withFixes
      localPatches
      ;
    # true when our own fixes are applied on top of IeumOffice's engine
    hasLocalPatches = localPatches != [ ];
  };
}

# rhwp source as IeumOffice builds it: rhwp 0.9.1 + IeumOffice's patches
# (vendor/rhwp-core/patches, in the order of vendor/rhwp-core/package.json) +
# our fixes in ./patches/*.patch, if any. Shared by ../rhwp-core.nix (wasm
# engine) and ../rhwp-cli.nix (native command line tools), so both run the same
# code. With no local patches this is exactly IeumOffice's engine source.
{
  lib,
  stdenvNoCC,
  fetchCrate,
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

  version = "0.9.1";
  # vendor/rhwp-core/package.json -> rhwp.commit (the v0.9.1 tag)
  rhwpCommit = "981ce66b4183b13c1a3b5907e04a8969c8c42034";

  # The crates.io package is byte-identical to the tag's src/ and build.rs
  # (verified file by file); ./Cargo.lock is the crate's own lock. IeumOffice's
  # patches touch only src/ (and tests/, which the crate does not ship), so the
  # vendored PDF backend comes from crates.io (rhwp-pdf-import-backend
  # 0.3.78-rhwp.2) like the crate's lock says.
  crate = fetchCrate {
    pname = "rhwp";
    inherit version;
    hash = "sha256-00v9RiB9agsgExthQH4LdBAieMz42BcVE2zJHtf6juU=";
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
      rhwpCommit
      withFixes
      localPatches
      ;
    # true when our own fixes are applied on top of IeumOffice's engine
    hasLocalPatches = localPatches != [ ];
  };
}

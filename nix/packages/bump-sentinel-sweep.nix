# The bump-sentinel sweep: .github/scripts/bump-sentinel-sweep.sh with every
# tool the sweep and the scripts it calls use, except gh and claude, which the
# caller puts on PATH (see modules/home-manager/bump-sentinel-sweep.nix).
{
  lib,
  writeShellApplication,
  bash,
  coreutils,
  curl,
  diffutils,
  esbuild,
  findutils,
  gawk,
  gnugrep,
  gnused,
  gnutar,
  gzip,
  jq,
  python3,
}:
let
  src = lib.fileset.toSource {
    root = ../../.;
    fileset = lib.fileset.unions [
      ../../.github/scripts
      ../../.github/bump-sentinel-prompt.txt
      ../../.github/bump-sentinel-schema.json
    ];
  };
in
writeShellApplication {
  name = "bump-sentinel-sweep";
  runtimeInputs = [
    bash
    coreutils
    curl
    diffutils
    esbuild
    findutils
    gawk
    gnugrep
    gnused
    gnutar
    gzip
    jq
    python3
  ];
  text = ''
    exec ${src}/.github/scripts/bump-sentinel-sweep.sh "$@"
  '';
}

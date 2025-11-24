# Add a system.build.imageScript attribute that builds the same image
# as system.build.image, but do so outside the nix sandbox in order to
# avoid storing generated images immutably in /nix/store.
{ lib, config, utils, pkgs, ... }:
let
  inherit (config.system.build) image;
  format = pkgs.formats.ini { listsAsDuplicateKeys = true; };

  definitionsDirectory = utils.systemdUtils.lib.definitions "repart.d" format (
    lib.mapAttrs (_n: v: { Partition = v.repartConfig; }) image.finalPartitions
  );

  environment =
    image.env // {
      inherit (config.image) baseName;
      inherit (image)
        partitionsJSON
        amendRepartDefinitions
        finalRepartDefinitions
      ;
      inherit definitionsDirectory;
      systemdRepartFlags = lib.concatStringsSep " " image.systemdRepartFlags;

      TMPDIR = "/tmp";
      PATH = lib.makeBinPath [
        pkgs.systemd
        pkgs.dosfstools
        pkgs.mtools
        pkgs.e2fsprogs
        pkgs.erofs-utils
        pkgs.fakeroot
        pkgs.bash
        pkgs.coreutils
        pkgs.gnutar
        pkgs.pigz
      ];
    };

  environmentFlags =
    lib.concatMapAttrsStringSep
      " \\\n"
      (n: v: "--setenv ${n} '${v}'")
      environment;
in
{
  system.build.imageScript = pkgs.writeShellApplication {
    name = "build-disk-image";

    runtimeInputs = [
      pkgs.bubblewrap
    ];

    excludeShellChecks = [ "SC2016" ];

    text = ''
        TEMPDIR=$(mktemp --directory --suffix "disk-image-builder" --tmpdir="/var/tmp")
        trap 'rm -r $TEMPDIR' EXIT
        bwrap \
          --unshare-all \
          --ro-bind /nix/store /nix/store \
          --ro-bind ${lib.getExe pkgs.bash} /bin/sh \
          --bind "$PWD" /output \
          --bind "$TEMPDIR" /tmp \
          --proc /proc \
          --dev /dev \
          --clearenv \
          ${environmentFlags} \
          --new-session \
          bash -c '
           amendedRepartDefinitionsDir=$($amendRepartDefinitions <(echo "$partitionsJSON") "$definitionsDirectory")
           ln -s $amendedRepartDefinitionsDir $finalRepartDefinitions
           fakeroot systemd-repart \
             $systemdRepartFlags \
             /tmp/disk.raw
           tar --format=oldgnu -Sc -C /tmp disk.raw | pigz > /output/$baseName.tar.gz
           echo $baseName.tar.gz
          '
    '';

  };
}

# Google Compute Engine EFI image, built with systemd-repart.
# Please remember to explicitly declare EFI support during image creation, e.g.
# gcloud compute images create --guest-os-features=UEFI_COMPATIBLE
{
  pkgs,
  lib,
  config,
  modulesPath,
  ...
}:

{
  imports = [
    "${modulesPath}/image/repart.nix"
    "${modulesPath}/virtualisation/google-compute-config.nix"
  ];

  disabledModules = [
    "${modulesPath}/virtualisation/google-compute-image.nix"
  ];

  config = {
    # Opt-in to systemd-boot, systemd-in-initrd, and running systemd-repart during boot.
    boot.loader.systemd-boot.enable = true;
    boot.initrd.systemd.enable = true;
    boot.initrd.systemd.repart.enable = true;

    nix.settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
    };

    # Add root images partition to systemd-repart's runtime config for resizing during boot.
    systemd.repart.partitions."20-root" = config.image.repart.partitions."20-root".repartConfig;
    boot.growPartition = lib.mkForce false; # systemd-repart handles resizing the disk now.

    fileSystems =
      let
        parts = config.image.repart.partitions;
      in
      {
        "/" = {
          device = lib.mkForce "/dev/disk/by-partlabel/${parts."20-root".repartConfig.Label}";
          fsType = parts."20-root".repartConfig.Format;
          neededForBoot = true;
        };
        "/boot" = {
          device = lib.mkForce "/dev/disk/by-partlabel/${parts."00-esp".repartConfig.Label}";
          fsType = parts."00-esp".repartConfig.Format;
          neededForBoot = true;
        };
        "/.ro-store" = {
          device = "/dev/disk/by-partlabel/${parts."10-store".repartConfig.Label}";
          fsType = parts."10-store".repartConfig.Format;
          neededForBoot = true;
        };
        "/nix" = {
          overlay = {
            lowerdir = [ "/.ro-store" ];
            upperdir = "/.rw-store/upper";
            workdir = "/.rw-store/work";
          };
          neededForBoot = true;
        };
      };

    image = {
      extension = lib.mkForce "raw";
      repart = {
        sectorSize = 512;

        # Compress the erofs image used for /nix/store. This could
        # be further tweaked with i.e. a larger cluster size and
        # -Eedupe, but would result in longer build time and we
        # we saw diminishing returns in terms of file size.
        mkfsOptions.erofs = [
          "-zlz4"
          "-Efragments,ztailpacking"
        ];

        partitions = {
          "00-esp" = {
            contents =
              let
                efiArch = pkgs.stdenv.hostPlatform.efiArch;
              in
              {
                "/EFI/BOOT/BOOT${lib.toUpper efiArch}.EFI".source =
                  "${pkgs.systemd}/lib/systemd/boot/efi/systemd-boot${efiArch}.efi";

                "/EFI/Linux/${config.system.boot.loader.ukiFile}".source =
                  "${config.system.build.uki}/${config.system.boot.loader.ukiFile}";
              };
            repartConfig = {
              Label = "esp";
              Type = "esp";
              Format = "vfat";
              SizeMinBytes = "128M";
            };
          };
          "10-store" =
            let
              storePaths = [ config.system.build.toplevel ];
              closureInfo = pkgs.closureInfo { rootPaths = storePaths; };
            in
            {
              inherit storePaths;
              nixStorePrefix = "/store";
              contents = {
                # Lets register paths from our read-only nix store by
                # creating /nix/var/nix/db & friends by loading our
                # closure snix path.
                "/var".source =
                  pkgs.runCommand "dump-nix-db"
                    {
                      nativeBuildInputs = [ pkgs.nix ];
                    }
                    ''
                      mkdir -p $out/nix/db
                      export NIX_STATE_DIR=$out/nix
                      nix-store --load-db < ${closureInfo}/registration
                    '';

              };
              repartConfig = {
                Format = "erofs";
                Label = "store";
                Minimize = "best";
                Type = "linux-generic";
              };
            };

          "20-root" = {
            repartConfig = {
              Type = "root";
              Format = "ext4";
              Label = "root";
            };
          };
        };
      };
    };
  };
}

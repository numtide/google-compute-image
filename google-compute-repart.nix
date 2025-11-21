# Google Compute Engine EFI image, built with systemd-repart.
# Please remember to explicitly declare EFI support during image creation, e.g.
# gcloud compute images create --guest-os-features=UEFI_COMPATIBLE
{
  pkgs,
  lib,
  config,
  utils,
  modulesPath,
  ...
}:

{
  imports = [
    "${modulesPath}/virtualisation/google-compute-image.nix"
    "${modulesPath}/image/repart.nix"
  ];

  config = {
    assertions = [
      {
        assertion = config.virtualisation.googleComputeImage.efi;
        message = ''
          google-compute-repart.nix does not support legacy boot, but EFI only.
          Please set config.virtualisation.googleComputeImage.efi = true;
        '';
      }
    ];

    # Opt-in to systemd-boot, systemd-in-initrd, and running systemd-repart during boot.
    boot.loader.systemd-boot.enable = true;
    boot.initrd.systemd.enable = true;
    boot.initrd.systemd.repart.enable = true;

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
        "/nix/.ro-store" = {
          device = "/dev/disk/by-partlabel/${parts."10-store".repartConfig.Label}";
          fsType = parts."10-store".repartConfig.Format;
          neededForBoot = true;
        };
        "/nix/.rw-store" = {
          device = "none";
          fsType = "tmpfs";
          options = [
            "mode=0755"
          ];
          neededForBoot = true;
        };
        "/nix/store" = {
          overlay = {
            lowerdir = [ "/nix/.ro-store" ];
            upperdir = "/nix/.rw-store/upper";
            workdir = "/nix/.rw-store/work";
          };
          neededForBoot = true;
        };
      };

    image = {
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
          "10-store" = {
            storePaths = [ config.system.build.toplevel ];
            nixStorePrefix = "/";
            repartConfig = {
              Format = "erofs";
              Label = "store";
              Minimize = "best";
              Type = "linux-generic";
            };
          };

          "20-root" =
            let
              # Map upstreams.virtualisation.googleComputeImage.contents to systemd-repart's CopyFiles mechanism.
              contentsToRepart =
                contents:
                lib.listToAttrs (
                  lib.map (
                    entry:
                    if (entry ? "user" || entry ? "group" || entry ? "mode") then
                      throw ''
                        virtualisation.googleComputeImage.contents: systemd-repart does not support setting user, group & mode.
                        If you need them, please use systemd.tmpfiles.rules instead.
                      ''
                    else
                      {
                        name = entry.target;
                        value.source = entry.source;
                      }
                  ) contents
                );
            in
            {
              contents = contentsToRepart config.virtualisation.googleComputeImage.contents;
              repartConfig = {
                Type = "root";
                Format = "ext4";
                Label = "root";
              };
            };
        };
      };
    };

    image.extension = lib.mkForce "raw";
    ## TODO: This hack just vendors this system.build.image from image/repart.nix
    ## to add a single .overrideAttrs call at the end. For an proposal on how
    ## to ease this upstream, see https://github.com/NixOS/nixpkgs/issues/463249
    system.build.image = lib.mkForce (
      let
        cfg = config.image.repart;
        mkfsOptionsToEnv =
          opts:
          lib.mapAttrs' (fsType: options: {
            name = "SYSTEMD_REPART_MKFS_OPTIONS_${lib.toUpper fsType}";
            value = builtins.concatStringsSep " " options;
          }) opts;

        fileSystems = lib.filter (f: f != null) (
          lib.mapAttrsToList (_n: v: v.repartConfig.Format or null) cfg.partitions
        );

        format = pkgs.formats.ini { listsAsDuplicateKeys = true; };

        definitionsDirectory = utils.systemdUtils.lib.definitions "repart.d" format (
          lib.mapAttrs (_n: v: { Partition = v.repartConfig; }) cfg.finalPartitions
        );

        mkfsEnv = mkfsOptionsToEnv cfg.mkfsOptions;
        val = pkgs.callPackage "${modulesPath}/image/repart-image.nix" {
          systemd = cfg.package;
          inherit (config.image) baseName;
          inherit (cfg)
            name
            version
            compression
            split
            seed
            sectorSize
            finalPartitions
            ;
          inherit fileSystems definitionsDirectory mkfsEnv;
        };
      in
      lib.asserts.checkAssertWarn cfg.assertions cfg.warnings (
        val.overrideAttrs (old: {
          # Put the generated image in a tar.gz before writing it to the store.
          # The result can be directly uploaded to google compute engine
          postInstall = ''
            mv $out/${config.image.filePath} disk.raw
            tar -Sczf $out/${config.image.baseName}.tar.gz disk.raw
          '';
        })
      )
    );
  };
}

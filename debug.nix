# Insecure settings that nevertheless help with debugging.
{ modulesPath, lib, ... }:
{
  disabledModules = [
    # disables tty, emergency mode and sets boot.panic_on_fail
    "${modulesPath}/profiles/headless.nix"
  ];
  config = {
    warnings = [
      "debug.nix module enabled. Do NOT run this in production"
    ];

    boot.initrd.systemd.emergencyAccess = true;
    systemd.enableEmergencyMode = true;

    services.getty.autologinUser = "root";
    users.users.root.initialPassword = "";

    boot.kernelParams = lib.mkForce [
      "console=ttyS0"
      "root=fstab"
      "loglevel=4"
      "net.ifnames=0"
      "lsm=landlock,yama,bpf"
    ];
  };
}

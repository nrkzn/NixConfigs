{lib, ...}: let
  # The N2's built-in eMMC, by its stable by-id name. Find it on the running
  # machine (Unraid or the NixOS installer) with:
  #   ls -l /dev/disk/by-id/ | grep mmcblk0
  # and pick the `mmc-...` link that points at `mmcblk0` itself, not at a
  # partition (`-part1`) or `mmcblk0boot0`/`mmcblk0boot1`.
  #
  # DISKO ERASES THIS DISK. A by-id name of the eMMC means it can never pick
  # one of the NVMe or SATA drives by mistake.
  emmc = "/dev/disk/by-id/mmc-AKL11X_0x5b6f01dd";
in {
  # This file also defines the `/` and `/boot` mounts, so generate the
  # hardware config without them: `nixos-generate-config --no-filesystems`
  # (nixos-anywhere's --generate-hardware-config does that already).
  disko.devices.disk.emmc = {
    type = "disk";
    device =
      if lib.hasInfix "REPLACE_ME" emmc
      then throw "hosts/nas/disk-config.nix: set `emmc` to the eMMC's /dev/disk/by-id/mmc-... path first."
      else emmc;
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = ["umask=0077"];
          };
        };
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
            # eMMC wears out with writes: no atime updates.
            mountOptions = ["noatime"];
          };
        };
      };
    };
  };
}

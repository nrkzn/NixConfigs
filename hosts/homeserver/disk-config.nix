{lib, ...}: let
  # The ThinkCentre's system SSD, by its stable by-id name. Find it on the
  # running installer with `ls -l /dev/disk/by-id/` and pick the `nvme-...`
  # (or `ata-...`) link that points at the whole disk, not a `-part1`.
  #
  # DISKO ERASES THIS DISK.
  # SanDisk SSD PLUS 480GB (SATA), formerly cargo's cache SSD.
  system = "/dev/disk/by-id/ata-SanDisk_SSD_PLUS_480GB_2117D0443414";
in {
  # This file also defines the `/` and `/boot` mounts, so generate the
  # hardware config without them: `nixos-generate-config --no-filesystems`
  # (nixos-anywhere's --generate-hardware-config does that already).
  disko.devices.disk.system = {
    type = "disk";
    device =
      if lib.hasInfix "REPLACE_ME" system
      then throw "hosts/homeserver/disk-config.nix: set `system` to the SSD's /dev/disk/by-id/ path first."
      else system;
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
            mountOptions = ["noatime"];
          };
        };
      };
    };
  };
}

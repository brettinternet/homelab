# Storage changes

Do not use `mount -o remount` on FUSE/mergerfs — it stacks another mergerfs instance instead of reloading options.

After adding, removing, or changing disks or options in the storage pool, stop services using `/mnt/storage` (or reboot) and remount cleanly:

```sh
sudo umount /mnt/storage
sudo mount /mnt/storage
sudo exportfs -arv
```

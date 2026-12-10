# Phase 2 — Plan: boot first

Phase 2 ends with a minimal system without `/usr` that boots. This file
fixes the order of its steps. Decided by Vic on 5 December 2026.

**Why this order.** The basic root (step 1) works, but nothing has booted
yet. Booting is where the hidden `/usr` paths, the missing initramfs (D-22)
and our own boot services (D-18b) all meet, so it is the real test of the
approach. A rough boot as early as possible tells us whether the approach
holds before we spend time on more packages, each of which is one more patch
to rebase at every sync with Chimera.

## Steps

### Step 1 — A basic root without `/usr` (done)

Shell, core utilities, sd-tools and apk, installed by apk alone into an empty
root. Done on 5 December 2026: [`phase-2-root.md`](phase-2-root.md),
`image/check-root.sh`.

### Step 2 — Kernel without initramfs and a manual QEMU boot (done)

Done on 5 December 2026, in the cloud and on Vic's laptop:
[`phase-2-boot.md`](phase-2-boot.md), `image/boot-qemu.sh`, kernel package
`main/linux-nonux` (D-29).

1. Our own kernel configuration (D-22): ext4 and the common storage drivers
   (NVMe, SATA/AHCI, virtio, USB storage) built in, not modules;
   `CONFIG_BLK_DEV_INITRD` kept enabled for the microcode option of D-16; the
   kernel's default `/sbin` paths (`modprobe`, shutdown) set to `/bin` in the
   configuration or via `sysctl`, as `hier.md` says.
2. The kernel package built with `CBUILD_TARGET_PREFIX=/`.
3. A disk image made from the step 1 root: one plain ext4 partition, packages
   installed by apk alone, as `check-root.sh` does.
4. A manual boot in QEMU (x86_64), kernel given directly to QEMU, root on the
   plain partition, `init=/bin/sh`. Reaching a shell is enough.

**Done when:** QEMU reaches a shell from the image without `/usr`, and
whatever failed on the way (paths, missing drivers, devices) is written down
with how it was fixed or why it is left for later.

### Step 3 — Our own boot services (D-18b), tested on that image (done: boots on GitHub, 7 December, and on Vic's laptop, 8 December)

Work and results: [`phase-2-services.md`](phase-2-services.md).

1. dinit, and only the packages the services need to bring the system up
   (for example `util-linux` for mounting, `kmod` for modules).
2. Our services in `services/`, which call programs directly; a shell script
   only as a documented exception (D-18b). `dinit-chimera` is not modified.
3. Each change is tried by booting the step 2 image in QEMU by hand.

**Done when:** the image boots under dinit with our services to a login
prompt.

### Step 4 — More packages, only after it boots (in progress)

The rest of the minimal system (for example LVM and software RAID, D-20) is
added only once step 3 boots. Each new package is checked by booting the
image again. Started on 8 December 2026: [`phase-2-packages.md`](phase-2-packages.md).

## What does not change

- The automated QEMU boot test in CI (D-23) and the measurements (D-25) stay
  in phase 3. The boots of phase 2 are checked on Vic's laptop; since step 3
  they also run on GitHub (`.github/workflows/boot.yml`), because long runs
  go there (5 December 2026). That workflow builds everything from source:
  it is not yet D-23, which needs a published package repository and the
  forbidden-path tracer.
- Risky changes still get the adversarial review (D-26), including the boot
  services in `services/` and the check scripts in `image/`.

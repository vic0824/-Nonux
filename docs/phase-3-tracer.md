# Phase 3 — The forbidden-path tracer

Point 3 of [`phase-3-plan.md`](phase-3-plan.md), the second half of D-23.
A missing `/usr` only gives `ENOENT`, which most programs ignore, so a
system can look for `/usr` at every step and still boot. Now
`image/boot-qemu.sh --check`, and with it the Boot workflow, fails when
anything in the image looks up `/usr` or another path that
[`hier.toml`](hier.toml) forbids, unless `image/trace/allow.toml` lists that
program with that path and a reason.

## What is traced

Every boot of `--check` that ends with a power off, from before the kernel
starts init until the kernel powers off, plus one more boot that runs the
everyday commands of `image/trace/guest-smoke.sh` (users, files,
compression, apk, disks, udev, modules, dinit, openssl). A command of that
list that fails is an error too.

Not traced: the two boots that the script kills on purpose (the dirty root,
and the recovery prompt after a fatal fsck error), and whatever no boot or
command runs. Finding paths in programs that are never run is the job of the
path audit (point 4).

## How it works

The plan foresaw filters on the file names given to system calls. The
kernel's own lookup turned out to be a better place: two kprobes, on
`__d_lookup_rcu` and `__d_lookup`, the functions that look one name up in one
directory. Each event has the rest of the path from that name on, the
directory, the disk and the program:

```
useradd-127 ... lk_rcu: name="usr/etc/skel" parent="/" up="/" dev="vda1" comm="useradd"
```

- It does not matter how the path was written: `/usr/x`, `usr/x` from `/`,
  `../usr/x`, `openat` from an open directory, or a symlink to `/usr/x` all
  look up `usr` in the root directory. Filters on system calls miss all
  but the first.
- The kernel's own lookups and static programs are seen like any other.
- It needs nothing in the image and no kernel change: `KPROBE_EVENTS` and BTF
  (which gives the names of the fields, so no offsets to keep up to date) are
  in Chimera's configuration. The probes are set on the kernel command line.

`guest-trace.sh` runs before the power off. It makes lookups on purpose
("controls"), prints the matching events from the trace buffer, and then
has the kernel send matching events straight to the console, because nobody
can read the buffer while the system goes down. `path_trace.py` reads the
console log on the host. It fails when a control is missing (one for each
forbidden path, a relative path, `..`, a symlink, a removal, the console, and
one made when dinit terminates all processes), when events were lost, or when
the trace does not start before init. So a kernel that renames one of the
two functions makes the check fail instead of pass.

Only the root filesystem counts: `usr` at the top of another one, such as
`/run/usr`, is not `/usr`. A program that changes its root directory and then
opens `/usr` there is not seen.

## The allow-list

`image/trace/allow.toml`: program, exact path, reason. An entry that no boot
of the run needed is reported, to be removed. "Fix what runs" (decided for
point 4) means that this list shrinks to nothing or nearly so; what the first
run found is there for now:

| Program | Path | Cause |
|---------|------|-------|
| kernel | `/sbin/init` | tried before `/bin/init`, at every boot; `CONFIG_DEFAULT_INIT="/bin/init"` ends it |
| `useradd`, `usermod`, `passwd` and the other tools of shadow | `/usr/sbin/sss_cache` | clears the cache of SSSD, which Nonux does not have |
| `useradd` | `/sbin/pam_tally2` | resets a PAM counter; Nonux has no PAM (D-30) |
| `useradd` | `/usr/etc/skel` | second skeleton directory |
| `bzmore` | `/usr/bin/*` | `/usr/bin` first in its `PATH` |
| `whereis` | `/usr/src/*` | built-in list of source directories |

Apart from the kernel's `/sbin/init`, a boot to the login prompt and the
power off look up no forbidden path at all.

## By hand

`TRACE=1 image/boot-qemu.sh` boots to the prompt with the probes on. After
trying something, this prints the forbidden paths looked up so far (the
`nonux-control` ones are the script's own):

```
sh /root/nonux-trace usr sbin lib64 lib32 libexec opt media srv var/run var/lock var/tmp
```

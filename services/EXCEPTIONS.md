# Shell scripts at boot: the exceptions

Nonux's boot services call programs directly. A shell script is allowed
only where a service needs logic that a dinit service file cannot express,
and each one is listed here with its reason (D-18b).

| Id | Script | Why it cannot be a plain service | Lines |
|----|--------|----------------------------------|-------|
| E-1 | `lib/hostname` (installed as `/lib/nonux-services/hostname`) | `hostname` takes the name as an argument, and a service file cannot read it from `/etc/hostname`: dinit's `env-file` wants `NAME=value` lines, while `/etc/hostname` holds the bare name, as every other tool expects. | 17 |
| E-2 | `lib/fsck` (installed as `/lib/nonux-services/fsck`) | fsck's exit status is a bit mask: 1 (errors corrected) is a success, 2 (the mounted root was changed) needs a reboot, 4 (errors left) must fail the boot. dinit treats every status other than 0 as a failure and has no setting to map statuses. | 29 |

To remove E-1: a `hostname` that reads the file itself (like `hostname -F`
of other implementations; chimerautils' FreeBSD `hostname` has no such
option), or a small compiled helper.

To remove E-2: a dinit setting for the exit statuses that count as success
(none in dinit 0.23), or a small compiled helper that runs fsck and maps its
status.

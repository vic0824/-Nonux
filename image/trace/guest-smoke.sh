# Runs inside the booted image, as root, with the forbidden-path tracer on
# (docs/phase-3-tracer.md): everyday commands, so that the tracer sees
# more than the boot. boot-qemu.sh puts it in /root/nonux-smoke. A command
# that fails is an error too: it may have stopped before looking anything up.
set -u
failed=0
run() {
    timeout 60 sh -c "$1" </dev/null >/tmp/nonux-smoke.out 2>&1 || {
        echo "SMOKE-FAILED ($?): $1: $(tail -1 /tmp/nonux-smoke.out)"
        failed=$((failed + 1))
    }
}
mkdir -p /tmp/nonux-smoke
cd /tmp/nonux-smoke || exit 1

# users and passwords (shadow)
run 'useradd -m smoke'
run 'echo smoke:nonux-smoke | chpasswd'
run 'su -l smoke -c "id && ls -la"'
run 'su smoke -s /bin/sh -c "echo \$PATH"'
run 'chage -l smoke'
run 'chfn -f Smoke smoke'
run 'chsh -s /bin/sh smoke'
run 'usermod -c Smoke smoke'
run 'groupadd smokers && gpasswd -a smoke smokers && groupdel smokers'
run 'passwd -S smoke'
run 'passwd -l smoke'
run 'userdel -r smoke'
run 'pwck -r; grpck -r; lastlog'
run 'getent passwd root && id && groups && who && users'

# files and text
run 'ls -l /bin /etc /lib && du -s /etc && df && stat / && find /etc -type f'
run 'seq 100 > a && sort -r a > b && ! diff a b && ! cmp a b && sed s/1/2/ a | awk "{ print \$1 }" | grep 2 | wc -l'
run 'cp -a /etc/passwd p && mv p q && ln -s q r && readlink -f r && chmod 600 q && rm q r'
run 'date && TZ=Europe/Rome date && LC_ALL=it_IT.UTF-8 date'
run 'mktemp && hexdump -C a | head -3 && printf "1+1\n" > c && xargs echo < c'
run 'TERM=linux tput cols && TERM=xterm infocmp && TERM=vt100 tset -q'
run 'echo x | ed -s a; :'

# compression, with the scripts around it
run 'gzip -k a && zcat a.gz && zgrep 1 a.gz && zcmp a.gz a.gz && zdiff a.gz a.gz && zmore a.gz && gunzip -c a.gz'
run 'bzip2 -k a && bzcat a.bz2 && bzgrep 1 a.bz2 && bzcmp a.bz2 a.bz2 && bzdiff a.bz2 a.bz2 && bzmore a.bz2'
run 'xz -k a && xzcat a.xz && xzgrep 1 a.xz && xzcmp a.xz a.xz && xzdiff a.xz a.xz'
run 'zstdgrep --version; gzexe a; znew -f a; zforce a; :'
run 'seq 9 > log && savelog log'

# packages: the offline half of apk
run 'apk --version; ! command -v apk || { apk info && apk info -L musl && apk audit --system && apk policy musl; }'
run 'apk=$(command -v apk) || exit 0; apk --no-network fix --simulate'
run 'update-ca-certificates'

# disks and filesystems
run 'lsblk -f && blkid && findmnt && mount && swapon --show && losetup -a'
run 'truncate -s 16M fs && mkfs.ext4 -q fs && fsck.ext4 -f -y fs && tune2fs -l fs && resize2fs fs 12M && dumpe2fs -h fs && debugfs -R ls fs'
run 'mkdir m && mount -o loop fs m && mountpoint m && touch m/x && umount m'
run 'fsck -N /'
run 'mdadm --detail --scan && mdadm --examine --scan; :'
run 'partx -s "/dev/$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")"'

# devices, modules, services
run 'udevadm info --export-db && udevadm trigger --action=change --subsystem-match=mem && udevadm settle'
run 'udevadm test /sys/class/mem/null && udevadm verify && udevadm control --reload'
run 'udev-hwdb query "usb:v1D6Bp0001"'
run 'lsmod && modinfo nlmon && rmmod nlmon && modprobe nlmon && depmod -n'
run 'dinitctl list && dinitctl status boot && dinitctl catlog rng && dinit-check'
run 'dinitctl restart hostname'
run 'sd-tmpfiles --create --remove --clean; sd-sysusers --dry-run'

# the rest
run 'openssl version -a && echo x | openssl sha256 && openssl rand -hex 8 && openssl req -x509 -newkey rsa:2048 -nodes -keyout k -out crt -subj /CN=x'
run 'ldd /bin/ls && ldconfig; :'
run 'getconf PATH; iconv -l; :'
run 'script -q typescript echo hello'
run 'logger -s hello; wall hello; mesg; write root </dev/null; :'
run 'whereis ls && which ls && uuidgen && mcookie && lsb_release -a; :'
run 'run-parts --test /etc/dinit.d; uname -a && hostname'
run 'nice -n 5 setsid -w taskset 1 ionice -c 3 true && flock lock true && timeout 5 sleep 0'
run 'chroot / /bin/true'
run 'sh -lc "no-such-command"; :'

cd / && rm -rf /tmp/nonux-smoke /tmp/nonux-smoke.out
echo "SMOKE-END-$((6 * 7)) failed=$failed."

# Runs inside the booted image, as root, just before poweroff: reports what
# the forbidden-path tracer saw (docs/phase-3-tracer.md). boot-qemu.sh puts
# it in /root/nonux-trace; path_trace.py reads the report from the console.
#
# The probes were set on the kernel command line, so the trace buffer has
# every path component looked up since before init started.
#
# Usage: sh nonux-trace FORBIDDEN...   (without the first /, e.g. usr var/run)
set -u
# names are bytes: in a UTF-8 locale grep skips the lines that are not UTF-8
export LC_ALL=C
T=/sys/kernel/tracing
grep -q " $T tracefs " /proc/mounts || mount -t tracefs tracefs "$T" || exit 1

top='' var='' retop='' revar=''
for f; do
    case $f in
        var/*) f=${f#var/}
            var="$var${var:+ || }name == \"$f\" || name ~ \"$f/*\""
            revar="$revar${revar:+|}$f" ;;
        # inside another entry (usr/local in usr)
        */*) ;;
        *) top="$top${top:+ || }name == \"$f\" || name ~ \"$f/*\""
            retop="$retop${retop:+|}$f" ;;
    esac
done

# Lookups the tracer must see, or it proves nothing. path_trace.py knows
# them by "nonux-control" and wants each of them
cd /
for f; do [ -e "/$f/nonux-control" ]; done
[ -e usr/nonux-control-relative ]
cd /bin && [ -e ../usr/nonux-control-dots ]
ln -sfn /usr/nonux-control-link /tmp/nonux-control-link
[ -e /tmp/nonux-control-link ]
# removing or creating a name uses the other lookup function, and the name
# is then the forbidden one itself: the program's name marks it
ln -sfn /bin/rmdir /tmp/nonux-control
/tmp/nonux-control /media 2>/dev/null
rm -f /tmp/nonux-control /tmp/nonux-control-link

# From here on the matching lookups, and only they, also go to the console:
# nobody can read the buffer once the system is going down. The console
# shows warnings, the level these messages have; less serious ones stay out
for e in lk lk_rcu; do
    echo "(parent == \"/\" && ($top)) || (parent == \"var\" && up == \"/\" && ($var))" \
        > "$T/events/kprobes/$e/filter" || exit 1
done
echo 1 > /proc/sys/kernel/tracepoint_printk
echo 5 > /proc/sys/kernel/printk
[ -e /usr/nonux-control-console ]
# and one looked up when dinit terminates all processes, its services
# already stopped
setsid sh -c 'trap "" HUP; trap "[ -e /usr/nonux-control-shutdown ]; exit" TERM
    while :; do sleep 1; done' </dev/null >/dev/null 2>&1 &

cat "$T/trace" > /tmp/nonux-trace.txt
# each different lookup once, without process number and time
grep -E "name=\"($retop)[/\"].* parent=\"/\"|name=\"($revar)[/\"].* parent=\"var\" up=\"/\"" \
    /tmp/nonux-trace.txt | sed 's/^.*: \(lk[_rcu]*\): ([^)]*) /TRACE \1: /' |
    sort -u > /tmp/nonux-trace.hits
cat /tmp/nonux-trace.hits
sum() { cat "$T"/per_cpu/cpu*/stats | awk -v k="$1:" 'index($0, k) == 1 { n += $NF } END { print n + 0 }'; }
# broken: events cut in two by a newline in a name
starts=$(grep -cE ': lk(_rcu)?: \(' /tmp/nonux-trace.txt)
whole=$(grep -cE ': lk(_rcu)?: \(.* name=".*" parent=".*" up=".*" dev=".*" comm=".*"$' /tmp/nonux-trace.txt)
# root: the disk where the kernel found init, which also proves that the
# probes were on before init ran
echo "TRACE-STATS lines=$(grep -c . /tmp/nonux-trace.hits)" \
    "events=$starts broken=$((starts - whole))" \
    "overrun=$(sum overrun) dropped=$(sum 'dropped events')" \
    "misses=$(awk '{ n += $3 } END { print n + 0 }' "$T/kprobe_profile")" \
    "faults=$(grep -c '(fault)' /tmp/nonux-trace.txt)" \
    "root=$(awk -F'"' '/ name="bin\/init" parent="\/".* comm="swapper\/0"$/ { print $8; exit }' /tmp/nonux-trace.txt)."
rm -f /tmp/nonux-trace.txt /tmp/nonux-trace.hits
echo "TRACE-END-$((6 * 7))"

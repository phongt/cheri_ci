#!/bin/sh
# Minimal init for the purecap remote-lldb-server smoke test.
set -x
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
mount -t devtmpfs none /dev 2>/dev/null || true
mkdir -p /proc /dev/pts /dev/mqueue /dev/shm /sys /sys/fs/cgroup /etc /tmp
ln -sf /proc/mounts /etc/mtab
mount -t proc none /proc
mount -t devpts none /dev/pts
mount -t mqueue none /dev/mqueue 2>/dev/null || true
mount -t tmpfs none /dev/shm
mount -t sysfs none /sys
mount -t tmpfs none /tmp
mknod -m 600 /dev/console c 5 1 2>/dev/null || true
mknod -m 666 /dev/null c 1 3 2>/dev/null || true
mknod -m 666 /dev/zero c 1 5 2>/dev/null || true
mknod -m 666 /dev/random c 1 8 2>/dev/null || true
mknod -m 666 /dev/urandom c 1 9 2>/dev/null || true
# QEMU user-mode networking defaults (slirp): guest 10.0.2.15, gateway 10.0.2.2.
ip link set lo up
ip link set eth0 up
ip addr add 10.0.2.15/24 dev eth0
ip route add default via 10.0.2.2
echo LLDB_SERVER_READY
sleep 1
exec /usr/bin/lldb-server gdbserver 0.0.0.0:1234 -- /usr/bin/smoke_c

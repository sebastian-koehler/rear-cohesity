# rear 2.6 ships /var/run as a real directory in its skeleton. systemd rewrites
# PIDFile=/var/run/... to /run/... so the agent's PID file is never found.
# Make /var/run a symlink to /run like on the original system (done by rear 2.9 itself).
test -L "$ROOTFS_DIR/var/run" && return 0
mkdir -p "$ROOTFS_DIR/run" "$ROOTFS_DIR/var"
if test -d "$ROOTFS_DIR/var/run" ; then
    cp -a "$ROOTFS_DIR/var/run/." "$ROOTFS_DIR/run/"
    rm -rf "$ROOTFS_DIR/var/run"
fi
ln -s ../run "$ROOTFS_DIR/var/run"

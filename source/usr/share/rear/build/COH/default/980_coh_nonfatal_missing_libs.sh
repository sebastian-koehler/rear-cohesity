# rear before 2.7 has no LD_LIBRARY_PATH_FOR_BACKUP_TOOL in 990_verify_rootfs.sh, so its ldd test
# can't find the libraries bundled with the agent. Exporting LD_LIBRARY_PATH instead breaks the
# test (bundled libc vs. rootfs bash). Only warn for the agent files (linux_agent_exec and everything below its bin directory).
grep -q LD_LIBRARY_PATH_FOR_BACKUP_TOOL "$SHARE_DIR/build/default/990_verify_rootfs.sh" && return 0
NON_FATAL_BINARIES_WITH_MISSING_LIBRARY="${NON_FATAL_BINARIES_WITH_MISSING_LIBRARY:+$NON_FATAL_BINARIES_WITH_MISSING_LIBRARY|}^$COH_LD_LIBRARY_PATH/|^/opt/cohesity/agent/software/crux/bin/|^/bin/linux_agent_exec$"

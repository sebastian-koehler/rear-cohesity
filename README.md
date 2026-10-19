# rear-cohesity

Deliver rear's `BACKUP=NBU` (Cohesity NetBackup) and `BACKUP=COH` (Cohesity
DataProtect) backends onto an already-installed [rear](https://github.com/rear/rear)
— typically a distro package (RPM) — **without replacing or rebuilding that
package**.

Both backends live entirely in plain data/shell files, never in rear's core
engine, so overlaying them onto an existing install is safe: nothing here
touches `rear`'s own binary, its core `lib/`, or any other `BACKUP=` method's
configuration.

Use this when:

- The target host runs rear from its distro's repo (RHEL AppStream, an ISO
  repo, EPEL, ...) and you can't or don't want to replace that RPM.
- That distro's rear predates one or both of these backends (most distro
  rear packages do — `BACKUP=COH` and `BACKUP=NBU` are both recent upstream
  additions).
- You want the backend available now, without waiting for the distro or
  upstream rear to ship a new package.

## What's in here

```
apply-cohesity-overlay.sh   the overlay/revert script
source/                     the files it overlays, mirroring rear's own layout
  doc/user-guide/19-Cohesity-COH.md
  doc/user-guide/20-Cohesity-NBU.md
  usr/share/rear/
    build/COH/...          (rear < 2.7 workaround, see README)
    prep/{NBU,COH}/...
    rescue/{NBU,COH}/...
    verify/{NBU,COH}/...
    restore/{NBU,COH}/...
    finalize/{NBU,COH}/...
    skel/{NBU,COH}/...
    conf/default.conf       (full file — only its BACKUP=NBU/BACKUP=COH blocks are used)
```

## Usage

```
./apply-cohesity-overlay.sh [-y|--yes] [SOURCE_TREE] [TARGET_ROOT]
./apply-cohesity-overlay.sh --revert [-y|--yes] BACKUP_TAR [TARGET_ROOT]
```

- `SOURCE_TREE` — defaults to `./source` next to the script, so running it
  from a checkout of this repo needs no arguments at all. Pass a different
  path if you've copied `source/` somewhere else (e.g. a full rear checkout
  also works, since it has the same layout).
- `TARGET_ROOT` — the installed rear's share root (the directory containing
  `conf/default.conf`, `prep/`, `verify/`, ...). Auto-detected via the
  installed `rear` RPM (`rpm -ql rear`), falling back to `/usr/share/rear`.
- `-y` / `--yes` — skip the confirmation prompt (for scripted use).

### Apply

```
git clone <this repo> rear-cohesity
cd rear-cohesity
./apply-cohesity-overlay.sh
```

The script prints the resolved source tree and target root and asks for
confirmation before touching anything. It then:

1. Backs up every path it's about to touch (only the ones that currently
   exist) to a timestamped tarball under `./backups/`, with a manifest
   recording which paths existed beforehand.
2. Wipes and recreates each backend's own stage directories
   (`prep/NBU`, `verify/COH`, ...) from `source/`, so any file the backend's
   upstream history deleted or renamed doesn't linger as a stale copy.
3. Splices just the `BACKUP=NBU` and `BACKUP=COH` blocks in `default.conf` —
   every other backend's defaults in that file are left exactly as they
   were, whether or not NBU/COH already had blocks there.
4. Copies the two reference docs into `doc/user-guide/` under the target
   root.

### Revert

Every apply prints the exact revert command to run, e.g.:

```
./apply-cohesity-overlay.sh --revert ./backups/overlay-backup_20261004_134803.tar.gz /usr/share/rear
```

This restores every path to precisely its pre-overlay state: paths that
existed before are restored byte-for-byte, and paths the overlay introduced
(because they didn't exist before) are removed.

## Verifying

After applying, confirm every overlaid path matches the source tree exactly
(the backup/finalize/doc paths are listed in the "What's in here" section
above):

```
diff -ru source/usr/share/rear/verify/NBU <target-root>/verify/NBU
diff -ru source/usr/share/rear/verify/COH <target-root>/verify/COH
# ... etc for each stage directory
```

No output means a clean match.

## Known distro gotchas (`rear mkrescue`)

These aren't bugs in this overlay — they're pre-existing gaps in how `rear
mkrescue` resolves EFI boot tooling and shared library dependencies on
certain distros, caught while validating this package on real RHEL and
Ubuntu test clients. Worth checking *before* your first `mkrescue` on a
fresh/minimal install, since the second one is harder to diagnose from the
log alone.

- **RHEL 9 (minimal install): missing `grub2-efi-x64-modules`.** A minimal
  RHEL 9 clone can have `grub2-mkstandalone`/`grub2-probe` installed but no
  `/usr/lib/grub/x86_64-efi/moddep.lst` — the actual EFI GRUB2 *modules*,
  a separate package. Without it, `mkrescue` fails outright at
  `250_populate_efibootimg.sh`:
  ```
  grub2-mkstandalone: error: /usr/lib/grub/x86_64-efi/modinfo.sh doesn't exist.
  ```
  Fix: `dnf install grub2-efi-x64-modules` before running `mkrescue`.

- **Debian/Ubuntu: `ldconfig` doesn't recurse into subdirectories.**
  Modern systemd packaging on Debian-family distros splits
  `libsystemd-core-<ver>.so` out from the public binaries, with its own
  further dependency on `libsystemd-shared-<ver>.so` — both living in
  `/usr/lib/<arch>/systemd/`, a *subdirectory* `ldconfig` never scans
  unless that exact path is listed in `/etc/ld.so.conf.d/*.conf` (it does
  not recurse into subdirectories of the paths it does scan). `rear
  mkrescue`'s own post-copy library check then reports:
  ```
  /usr/lib/x86_64-linux-gnu/systemd/libsystemd-core-255.so requires additional libraries
  	libsystemd-shared-255.so => not found
  ```
  This is non-fatal — `mkrescue` still writes the ISO — but the rescue
  environment's systemd may not actually work once booted. Adding the
  missing file via `COPY_AS_IS` in `local.conf` does **not** fix it (the
  file landing in the rescue root isn't the same as it being resolvable
  through the dynamic linker's search path). The real fix, on the live
  client, before `mkrescue`:
  ```
  echo /usr/lib/x86_64-linux-gnu/systemd > /etc/ld.so.conf.d/systemd-libs.conf
  ldconfig
  ```
  Confirm with `ldconfig -p | grep libsystemd-shared` before rebuilding.

- **Thin-provisioned virtual disks (VMware etc.): `mkfs` discard/TRIM is
  slow.** Both `mkfs.xfs` and `mke2fs` discard the whole block device by
  default, which can take several minutes against a thin-provisioned
  virtual disk for no benefit in a rescue-recovery context. rear exposes
  `MKFS_XFS_OPTIONS="-K"` for XFS; there's no equivalent rear variable for
  ext2/3/4 (rear's own `mkfs -t ext4 ...` invocation has no options hook at
  all), so skip it via `/etc/mke2fs.conf`'s `[defaults]` section
  (`discard = 0`) instead if an ext-family root filesystem is taking a
  long time to build.

## Notes

- This package only ever touches the specific NBU/COH-owned paths listed
  above. It never runs `dnf`/`rpm`/`yum` and never modifies rear's RPM
  database entry — `rpm -V rear` will start flagging the overlaid files as
  modified, which is expected and harmless.
- A future official rear package upgrade can overwrite files this overlay
  changed. Re-run `apply-cohesity-overlay.sh` after any such upgrade to
  reapply it.
- Requires `bash`, `tar`, `awk`, and `sed` on the target — no extra tooling.

## rear 2.6 (RHEL 8/9 AppStream)

rear 2.6's `build/default/990_verify_rootfs.sh` has no `LD_LIBRARY_PATH_FOR_BACKUP_TOOL`
hook, so its `ldd` check can't find the bundled COH libraries and `rear mkbackup` fails with
"required libraries are missing". `build/COH/default/980_coh_nonfatal_missing_libs.sh` makes
that check warn-only for the agent's files. It does nothing on rear 2.7+.

It also adds `build/COH/default/004_var_run_symlink.sh`. rear 2.6 ships `/var/run` as a real
directory, so systemd (which rewrites `PIDFile=/var/run/...` to `/run/...`) never finds the
agent's PID file and `cohesity-agent.service` keeps restarting. The script makes it a symlink
to `../run`, like rear 2.9 does.

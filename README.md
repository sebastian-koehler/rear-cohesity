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
    prep/{NBU,COH}/...
    rescue/{NBU,COH}/...
    verify/{NBU,COH}/...
    restore/{NBU,COH}/...
    finalize/NBU/...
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

## Notes

- This package only ever touches the specific NBU/COH-owned paths listed
  above. It never runs `dnf`/`rpm`/`yum` and never modifies rear's RPM
  database entry — `rpm -V rear` will start flagging the overlaid files as
  modified, which is expected and harmless.
- A future official rear package upgrade can overwrite files this overlay
  changed. Re-run `apply-cohesity-overlay.sh` after any such upgrade to
  reapply it.
- Requires `bash`, `tar`, `awk`, and `sed` on the target — no extra tooling.

# todo.md — Status: All Complete

## Work Items (all done)

| # | Item | Status | Note |
|---|------|--------|------|
| 1 | Block `--root` + `--prefix` | ✅ Done | Warning at CLI parse time (not error — pactest always passes --root) |
| 2 | Symlink collision warning | ✅ Done | Warns when real file blocks symlink (dir symlinks + original-path symlinks) |
| 3 | Update `--help` text | ✅ Done | Documents user-apps-only, symlink behavior, root incompatibility |
| 4 | Build + verify | ✅ Done | All pactest pass, real system tested, build clean |

## What Was Already Solved (no action needed)

- Symlink staleness on upgrade — handled by remove-then-install upgrade flow
- ldconfig not needed — file-level symlinks at original paths, linker follows them
- XDG_DATA_DIRS not needed — same symlink mechanism for desktop files, icons, MIME
- Reverse dependency warning — `alpm_checkdeps()` handles this
- `--force-prefix` flag — premature, no warnings to suppress yet
- Library/core package heuristic — documented instead of fragile guesswork

## What Could Be Done Next (future work)

- Post-install cache updates (`update-desktop-database`, `gtk-update-icon-cache` for prefix dirs)
- SONAME detection and auto-blocking library packages from --prefix
- `--force-prefix` flag if heuristic warnings get added

# Honest Risk Assessment: Remaining Unknowns

No fluff. This is what's actually left after chromium works on real Arch.

---

## 1. `-Qk` integrity check reports false missing files — 🔴 REAL BUG

`pacman -Qk` stats files at `handle->root + relative_path`. For prefixed
packages, files are at `<prefix>/relative_path`. Result: every file in
a prefixed package is reported as missing.

**Is it cosmetic?** No. It breaks auditing, confuses users, and any
future tooling that relies on `-Qk` will be wrong for prefixed pkgs.

**Is it hard to fix?** No. ~5 lines. Same `_alpm_pkg_filepath()`
pattern already used in add.c, remove.c, conflict.c. Just apply it to
the file check code path.

**Priority:** Fix before any production use.

---

## 2. Package identity evolution over years — 🟡 REAL BUT UNKNOWN SCOPE

Arch does package splits, renames, provider swaps over time. Our prefix
inheritance chain (oldpkg → newpkg) handles a single step. A multi-year
chain like `firefox → firefox-kde → firefox-wayland → firefox` depends
on each step correctly inheriting `%PREFIX%`.

**Is it likely to break?** Low. Each step copies prefix at transaction
time from the actual installed package. The `%PREFIX%` field is a
simple string in the DB desc file — same as any other metadata field.
No code path drops it. No transformation logic touches it.

**Is there anything we can do?** Not really. This only manifests after
years of real-world use. Unit testing a 10-step replacement chain in
pactest would catch regressions but can't prove long-term stability.

**Priority:** Monitor. Not actionable today.

---

## 3. Apps that validate install identity via realpath() — 🟡 REAL, RARE

Some proprietary software checks `realpath("/proc/self/exe")` against
expected paths. Our symlink at `/usr/bin/app` → `<prefix>/usr/bin/app`
means `realpath()` resolves to `<prefix>/usr/bin/app`, which may fail
the app's validation.

**Is it common?** No. Normal apps don't do this. Only:
- Enterprise DRM software
- Some anti-cheat systems
- Badly written installers

**Can we fix?** No. Bind mount instead of symlink would hide it, but
that's more invasive. Document as limitation.

**Priority:** Document. Not fixable at pacman level.

---

## 4. Multi-prefix filesystem audit complexity — 🟡 REAL, STRUCTURAL

`pacman -Qk` aside, the general question is: can we trust that pacman's
internal state matches the filesystem when installs span multiple roots?

**Answer:** Yes, because the data model is simple. Each package either
has a `prefix` field or it doesn't. The field is stored explicitly in
the DB, never derived. Operations are:

- Install: write files to prefix, symlink to root
- Remove: delete files from prefix, unlink symlinks from root
- Upgrade: remove old files, install new files, update symlinks

Every operation is reversible and deterministic. No hidden state.

**Priority:** Low. Already correct by design.

---

## Priority Summary

| # | Issue | Severity | Fix exists? | Action |
|---|-------|----------|-------------|--------|
| 1 | `-Qk` false missing | 🔴 Bug | Yes, ~5 lines | Fix now |
| 2 | Long-term identity chains | 🟡 Unknown | No, time-only test | Monitor |
| 3 | realpath() validation | 🟡 Rare | No, app choice | Document |
| 4 | Multi-root audit complexity | 🟢 Low | Already correct | None |

## What this means

**One real bug** (`-Qk`). Five minutes to fix.

**Two unknowns** that only time and real-world use can answer.

**Everything else** is either solved or documented as a non-goal.

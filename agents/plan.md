Perfect, then skip the clone step. Here's the complete revised specification:

---

# Specification: Per-Package Install Prefix for Pacman

## Goal
Add a `--prefix` flag to `pacman -S` allowing individual packages to be installed to a custom directory (e.g., `/mnt/slow-hdd`). The prefix must be stored per-package in the local database so updates, queries, and removals automatically use the correct location. Target: non-critical user applications only.

---

## Phase 1: Source Exploration (Read-Only)

Explore the existing source tree and compile findings. Do not modify files yet.

### 1.1 Package struct
Find the package struct definition (likely `__alpm_pkg_t` in a header under `lib/libalpm/`).
- List all existing fields.
- Identify where a new `char *prefix` field would be added.

### 1.2 Local database format
- How does the local DB store per-package metadata? (Check `lib/libalpm/db.c` and `lib/libalpm/be_local.c`)
- What files make up a package entry? (Typically `desc`, `files`, `mtree`, etc.)
- Which file contains general package metadata that would store a prefix string?
- How is the `desc` file parsed and written? Show the exact functions.

### 1.3 Package installation flow
Trace the code path from `pacman -S firefox` to actual file extraction:
- Where is the CLI argument parsed? (likely `src/pacman/pacman.c` and `src/pacman/conf.c`)
- Where is the transaction prepared? (likely `lib/libalpm/trans.c`)
- Where are package files actually extracted to disk? (likely `lib/libalpm/add.c`)
- What function opens the archive and iterates over files?
- What variable/path is prepended to each extracted file? (likely `handle->root`)

### 1.4 Package removal flow
- How does `pacman -R` know which files to delete?
- Where does it read the file list from?
- What function removes the files?

### 1.5 Dependency resolution
- Where are dependencies checked across installed packages?
- Is it path-based or purely package-name-based?
- Would a different prefix break `pacman -Q` queries?

### 1.6 Query info display
- Where does `pacman -Qi` get its information?
- How hard would it be to add a "Prefix" line showing the custom path?

---

## Phase 2: Implementation Plan

Based on Phase 1 findings, provide a step-by-step plan with:

### Step 2.1: Add prefix field to package struct
- **File:** [identified in 1.1]
- **Action:** Add `char *prefix;` member.
- **Justification:** Every package needs to optionally carry its custom install path. Defaults to `NULL` meaning standard root.

### Step 2.2: Initialize/free the prefix field
- **Files:** [package allocation/deallocation functions]
- **Action:** Set `prefix = NULL` on new package, `free(prefix)` on destruction.
- **Justification:** Prevent memory leaks and undefined behavior.

### Step 2.3: Add --prefix CLI flag
- **Files:** `src/pacman/pacman.c`, `src/pacman/conf.c`
- **Action:** Add `--prefix` option that stores the path string.
- **Justification:** User needs a way to specify the target directory at install time.

### Step 2.4: Store prefix in local database
- **Files:** [database write functions identified in 1.2]
- **Action:** Write a `%PREFIX%` line (or similar) to the `desc` file for that package.
- **Justification:** Must survive across reboots and be queryable later.

### Step 2.5: Read prefix from local database
- **Files:** [database read functions identified in 1.2]
- **Action:** Parse the `%PREFIX%` line back into the `prefix` field.
- **Justification:** Pacman needs to know where existing packages live.

### Step 2.6: Use prefix during file extraction
- **Files:** [extraction function identified in 1.3]
- **Action:** If package has a prefix, prepend it to `handle->root` when constructing the destination path.
- **Justification:** This is the core feature — files land on the correct drive.

### Step 2.7: Use prefix during file removal
- **Files:** [removal function identified in 1.4]
- **Action:** Read prefix from DB and prepend to file paths before deletion.
- **Justification:** `pacman -R` must remove from the correct drive.

### Step 2.8: Show prefix in query output
- **Files:** [query display identified in 1.6]
- **Action:** Print "Install Prefix : /mnt/slow-hdd" (or "/" for default) in `pacman -Qi` output.
- **Justification:** Users need to see where packages actually live.

### Step 2.9: Conflict detection
- **Files:** [conflict checking code]
- **Action:** Verify existing conflict checks use full paths; they should already work since prefix is prepended.
- **Justification:** Prevent two packages claiming the same file. Likely works automatically.

### Step 2.10: Build system
- **File:** `meson.build`
- **Action:** Confirm no changes needed unless new source files were added.
- **Justification:** The feature is in-place modifications.

---

## Phase 3: Testing Strategy

- Build the modified pacman with `meson setup build && ninja -C build`
- Test in a container/VM with two simulated drives
- Test: Install Firefox with `--prefix /mnt/slow-hdd`
- Test: `pacman -Qi firefox` shows correct prefix
- Test: `pacman -Syu` updates Firefox correctly to same prefix
- Test: `pacman -R firefox` removes from correct prefix
- Test: Install a dependency (e.g., gtk) without prefix, Firefox with prefix — verify linking works
- Test: `pacman -Q` still lists all packages regardless of prefix

---

## Deliverables from the AI Agent

For each Phase 1 task: Provide the exact file names, line numbers, function names, and relevant code snippets found.

For Phase 2: Provide the exact diff/patch for each file, with explanations of what each change does and why.

---

This is ready to paste into an AI agent session. It'll guide systematic exploration first, then a surgical implementation plan.

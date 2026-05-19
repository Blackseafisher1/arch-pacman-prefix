# Final Implementation Plan: Per-Package Install Prefix for Pacman

**Strategy**: Store `char *prefix` on `struct _alpm_pkg_t`. Serialize as `%PREFIX%` in local DB `desc` file. Use prefix instead of `handle->root` for file paths during install/remove/upgrade. Prefix = absolute path (e.g. `/mnt/slow-hdd`). Files at `prefix/relative_path`.

**Inheritance rule**: `pacman -Syu` copies prefix from installed pkg to replacement. User does not re-specify `--prefix` for upgrades.

**Dependency rule**: `--prefix` only affects explicitly named pkgs. Dependencies install to root. This is intentional — shared libs belong on fast storage.

**Group rule**: `--prefix` applies to all pkgs in a group, all pkgs in the transaction.

---

## Unified Path Helper

Add to `lib/libalpm/util.h` (declare) and `lib/libalpm/util.c` (define):

```c
size_t _alpm_pkg_filepath(const alpm_pkg_t *pkg, alpm_handle_t *handle,
        const char *relpath, char *buf, size_t bufsz)
{
    const char *base = (pkg && pkg->prefix) ? pkg->prefix : handle->root;
    size_t baselen = strlen(base);
    int slash = (baselen > 0 && base[baselen - 1] == '/');
    return snprintf(buf, bufsz, "%s%s%s", base, slash ? "" : "/", relpath);
}
```

**Slash consistency fix** (improvements #1). Root has trailing `/` (guaranteed). Prefix may or may not. Helper handles both.

For frontend code (no access to libalpm internals), add `path_join()` static helper in `src/pacman/package.c`:
```c
static size_t path_join(const char *base, const char *rel,
        char *buf, size_t bufsz)
{
    size_t blen = strlen(base);
    int has_slash = (blen > 0 && base[blen-1] == '/');
    return snprintf(buf, bufsz, "%s%s%s", base, has_slash ? "" : "/", rel);
}
```

Replace ALL manual `snprintf(path, PATH_MAX, "%s%s", handle->root, ...)` with `_alpm_pkg_filepath()` in:
- `add.c:216` — `extract_single_file`
- `remove.c:324` — `can_remove_file`
- `remove.c:448` — `unlink_file`
- `conflict.c:315` — `dir_belongsto_pkgs`
- `conflict.c:331` — `dir_belongsto_pkgs`
- `conflict.c:449` — `_alpm_db_find_fileconflicts` CHECK 1
- `conflict.c:511` — `_alpm_db_find_fileconflicts` CHECK 2
- `package.c:460` — `dump_pkg_files`
- `package.c:375` — `get_backup_file_status`

---

## File Changes

### 1. `lib/libalpm/package.h:97` — field

After `char *arch;` add:
```c
char *prefix;
```

### 2. `lib/libalpm/package.c` — lifecycle

**`_alpm_pkg_free`** (line 696): Add `FREE(pkg->prefix);`

**`_alpm_pkg_dup`** (line 601): Add `STRDUP(newpkg->prefix, pkg->prefix, goto cleanup);`

**Getter** (after `alpm_pkg_get_arch`):
```c
const char SYMEXPORT *alpm_pkg_get_prefix(alpm_pkg_t *pkg)
{
    ASSERT(pkg != NULL, return NULL);
    pkg->handle->pm_errno = ALPM_ERR_OK;
    return pkg->prefix;
}
```

### 3. `lib/libalpm/alpm.h` — declare getter

After `alpm_pkg_get_arch` declaration:
```c
const char *alpm_pkg_get_prefix(alpm_pkg_t *pkg);
```

### 4. `lib/libalpm/be_local.c` — DB serialization

**`ALPM_LOCAL_DB_VERSION`**: 9 → 10

**`local_db_read()`** (line 780, before `%REPLACES%` block): Add:
```c
} else if(strcmp(line, "%PREFIX%") == 0) {
    READ_AND_STORE(info->prefix);
}
```
Must come before the `else` sinkhole at line 838.

**`_alpm_local_db_write()`** (after arch block at line 1018): Add:
```c
if(info->prefix) {
    fprintf(fp, "%%PREFIX%%\n%s\n\n", info->prefix);
}
```

### 5. `lib/libalpm/add.c` — install

**`extract_single_file()`** (line 216): Replace:
```c
// OLD:
filename_len = snprintf(filename, PATH_MAX, "%s%s", handle->root, entryname);
// NEW:
filename_len = _alpm_pkg_filepath(newpkg, handle, entryname, filename, PATH_MAX);
```

**`commit_single_pkg()`** (line 537): chdir save/restore (fixes improvements #2):
```c
// Before chdir — save cwd
char cwd[PATH_MAX];
const char *install_dir = newpkg->prefix ? newpkg->prefix : handle->root;
if(!getcwd(cwd, sizeof(cwd))) { cwd[0] = '\0'; }
if(chdir(install_dir) != 0) {
    // ... error handling ...
}
// ... extraction loop ...
// After extraction (before _alpm_archive_read_free):
if(cwd[0] && chdir(cwd) != 0) {
    _alpm_log(handle, ALPM_LOG_ERROR, _("could not restore working directory (%s)\n"),
            strerror(errno));
}
```

**Prefix inheritance** (add after line 512, before DB prepare): Copy prefix from oldpkg to newpkg for upgrade path:
```c
/* IMPROVEMENT #8: NULL before STRDUP to prevent double-free */
newpkg->prefix = NULL;
if(oldpkg && oldpkg->prefix && !newpkg->prefix) {
    STRDUP(newpkg->prefix, oldpkg->prefix, ; /* no-op on failure, prefix stays NULL */);
}
```

### 6. `lib/libalpm/remove.c` — removal

**`can_remove_file()`** — add `const char *prefix` param:
```c
static int can_remove_file(alpm_handle_t *handle, const char *prefix,
        const alpm_file_t *file)
{
    char filepath[PATH_MAX];
    _alpm_pkg_filepath(NULL, handle, file->name, filepath, PATH_MAX);
    // ... rest unchanged — wait, we need pkg for helper, but we have prefix directly
    // Better: use prefix directly:
    const char *base = prefix ? prefix : handle->root;
    size_t baselen = strlen(base);
    int slash = (baselen > 0 && base[baselen-1] == '/');
    snprintf(filepath, PATH_MAX, "%s%s%s", base, slash ? "" : "/", file->name);
}
```
Actually, pass prefix directly rather than pkg:
```c
static int can_remove_file(alpm_handle_t *handle, const char *prefix,
        const alpm_file_t *file);
```
Implementation uses `prefix ? prefix : handle->root` for path.
Call site in `remove_package_files()` at line 624:
```c
const char *pkg_prefix = oldpkg->prefix;
if(!should_skip_file(handle, newpkg, file->name)
        && !can_remove_file(handle, pkg_prefix, file)) {
```

**`unlink_file()`** (line 448): Replace:
```c
file_len = _alpm_pkg_filepath(oldpkg, handle, fileobj->name, file, PATH_MAX);
```

### 7. `lib/libalpm/conflict.c` — conflict detection

**CHECK 1** (target vs target, line 449): Replace:
```c
_alpm_pkg_filepath(p1, handle, filename, path, sizeof(path));
```

**CHECK 2** (target vs filesystem, line 511): Replace:
```c
pathlen = _alpm_pkg_filepath(p1, handle, filestr, path, sizeof(path));
```
Remove old `relative_path = path + rootlen`. Replace with:
```c
relative_path = filestr;
```

**`dir_belongsto_pkgs()`** (line 315): Replace:
```c
_alpm_pkg_filepath(NULL, handle, dirpath, full_path, sizeof(full_path));
```

### 8. `lib/libalpm/sync.c` — sysupgrade

**`alpm_sync_sysupgrade()`** (line 243): Inherit prefix from local pkg:
```c
if(check_literal(handle, lpkg, spkg, enable_downgrade)) {
    /* IMPROVEMENT #3: free before strdup */
    if(lpkg->prefix) {
        free(spkg->prefix);
        spkg->prefix = strdup(lpkg->prefix);
    }
    trans->add = alpm_list_add(trans->add, spkg);
}
```

**`check_replacers()`** (line 193): Same fix:
```c
spkg->removes = alpm_list_add(NULL, lpkg);
if(lpkg->prefix) {
    free(spkg->prefix);
    spkg->prefix = strdup(lpkg->prefix);
}
```

**`load_packages()`** (line 1217): Transfer prefix ownership:
```c
pkgfile->prefix = spkg->prefix;
spkg->prefix = NULL;
```

### 9. `lib/libalpm/sync.c` — **IMPROVEMENT #4**: Sync cache cleanup

In `_alpm_sync_commit()` or `_alpm_sync_prepare()` cleanup section, or in `alpm_trans_release()`:

After transaction completes, clear prefix from all sync-origin packages to prevent cache contamination:

```c
/* In alpm_trans_release() or _alpm_sync_commit cleanup */
alpm_list_t *i;
for(i = handle->dbs_sync; i; i = i->next) {
    alpm_db_t *db = i->data;
    alpm_list_t *j;
    for(j = alpm_db_get_pkgcache(db); j; j = j->next) {
        FREE(((alpm_pkg_t *)j->data)->prefix);
    }
}
```

Place in `_alpm_sync_commit()` after removal and install are done, before return. Or in `alpm_trans_release()` which is always called at end of any transaction.

### 10. `lib/libalpm/handle.h` — handle-level prefix (optional, for #4 alternative)

If using handle-level prefix approach instead of cleaning cache: add `char *prefix` to `struct _alpm_handle_t`. But the sync cache cleanup approach (#9) is simpler and preferred.

### 11. `src/pacman/conf.h` — CLI constants

In Long Operations enum (before `OP_DISABLESANDBOXSYSCALLS`):
```c
OP_PREFIX,
```

In `struct __config_t` (after `char *sysroot`):
```c
char *prefix;
```

### 12. `src/pacman/conf.c` — lifecycle

**`config_free()`**: Add `free(oldconfig->prefix);`

### 13. `src/pacman/pacman.c` — parsing

**`opts[]`** array:
```c
{"prefix",    required_argument, 0, OP_PREFIX},
```

**`parsearg_global()`**:
```c
case OP_PREFIX: {
    /* IMPROVEMENT #7: validate path exists */
    struct stat st;
    if(stat(optarg, &st) != 0 || !S_ISDIR(st.st_mode)) {
        pm_printf(ALPM_LOG_ERROR,
                _("prefix directory '%s' does not exist\n"), optarg);
        return 2;
    }
    free(config->prefix);
    config->prefix = strdup(optarg);
    break;
}
```

**`usage()`**: Add to PM_OP_SYNC and PM_OP_UPGRADE:
```c
addlist(_("      --prefix <dir>    install package(s) to alternate directory\n"
          "                       (absolute path, e.g. /mnt/slow-hdd).\n"
          "                       Only explicitly named packages, not dependencies.\n"));
```

**IMPROVEMENT #6**: Document `--prefix` is host-absolute, independent of `--root`. In `parsearg_global` error message or usage text. Add note: "Warning: --prefix is relative to host filesystem, not --root."

### 14. `src/pacman/sync.c` — apply prefix

**`process_pkg()`**: Set `pkg->prefix = strdup(config->prefix)` before `alpm_add_pkg`:
```c
static int process_pkg(alpm_pkg_t *pkg)
{
    if(config->prefix) {
        /* IMPROVEMENT #4 accepted: sync cache entry modified temporarily.
         * Cleanup in trans_release restores all sync caches. */
        free(pkg->prefix);
        pkg->prefix = strdup(config->prefix);
    }
    int ret = alpm_add_pkg(config->handle, pkg);
    if(ret == -1) { ... }
    config->explicit_adds = alpm_list_add(config->explicit_adds, pkg);
    return 0;
}
```

### 15. `src/pacman/upgrade.c` — apply prefix for -U

In `load_packages()` (line 34), after `alpm_pkg_load` and before `alpm_add_pkg`:
```c
if(config->prefix) {
    pkg->prefix = strdup(config->prefix);
}
if(alpm_add_pkg(config->handle, pkg) == -1) { ... }
```

### 16. `src/pacman/package.c` — display

Add static helper at top of file (after includes):
```c
/* Join base path and relative path, handle trailing slash on base */
static size_t path_join(const char *base, const char *rel,
        char *buf, size_t bufsz)
{
    size_t blen = strlen(base);
    int has_slash = (blen > 0 && base[blen-1] == '/');
    return snprintf(buf, bufsz, "%s%s%s", base, has_slash ? "" : "/", rel);
}
```

**`dump_pkg_full()`** — Add "Install Prefix" line after "Install Script":
```c
const char *pkg_prefix = alpm_pkg_get_prefix(pkg);
if(from == ALPM_PKG_FROM_LOCALDB && pkg_prefix) {
    string_display("Install Prefix  :", pkg_prefix, cols);
}
```

**`dump_pkg_files()`** (line 442): Replace root-only paths:
```c
const char *pkg_prefix = alpm_pkg_get_prefix(pkg);
const char *display_root = pkg_prefix ? pkg_prefix : root;
// Replace printf("%s%s\n", root, file->name) and quiet variant:
printf("%s/%s\n", display_root, file->name);
```
Note: assumes no trailing slash on base. `path_join()` would add `/` correctly, but the output format `root + file->name` currently has root with trailing `/`. For prefix (no trailing `/`), `path_join(base, file->name)` produces `prefix/file/name` — correct. For root with trailing `/`, we need to strip it or detect. Since `root` always has trailing `/`, use `path_join(root, file->name)` would produce `//file/name` (double slash). So: **strip trailing slash from root before passing to path_join, or use root without trailing slash**.

Actually, `root` is cached from `alpm_option_get_root()` which may or may not have trailing `/`. The current code uses `snprintf("%s%s", root, file->name)` meaning root IS assumed to have trailing `/`. So:

```c
// Strip trailing slash from root for path_join
size_t rlen = strlen(root);
if(rlen > 0 && root[rlen-1] == '/') { rlen--; }
// Use path_join for consistent slash handling
char rootbuf[PATH_MAX];
memcpy(rootbuf, root, rlen);
rootbuf[rlen] = '\0';

const char *display_root = pkg_prefix ? pkg_prefix : rootbuf;
// Then use path_join for output:
// non-quiet: printf("%s%s ", colstr->title, pkgname); path_join(...)
// quiet: path_join(display_root, file->name, buf, sizeof(buf)); printf("%s\n", buf);
```

**`get_backup_file_status()`** — Add `const char *prefix` param, use `path_join`:
```c
static const char *get_backup_file_status(const char *root,
        const alpm_backup_t *backup, const char *prefix)
{
    char path[PATH_MAX];
    const char *base = prefix ? prefix : root;
    path_join(base, backup->name, path, sizeof(path));
    // ... rest unchanged (access, checksum, etc.)
```

**`dump_pkg_backups()`** — Update call site:
```c
const char *pkg_prefix = alpm_pkg_get_prefix(pkg);
const char *base = pkg_prefix ? pkg_prefix : root;
value = get_backup_file_status(root, backup, pkg_prefix);
// Build display line with path_join:
char display_path[PATH_MAX];
path_join(base, backup->name, display_path, sizeof(display_path));
size_t needed = strlen(display_path) + 1 + strlen(value) + 1;
line = malloc(needed);
snprintf(line, needed, "%s %s", display_path, value);
```
```c
const char *pkg_prefix = alpm_pkg_get_prefix(pkg);
const char *base = pkg_prefix ? pkg_prefix : root;
size_t baselen = strlen(base);
int slash = (baselen > 0 && base[baselen-1] == '/');
needed = baselen + 1 + strlen(backup->name) + 1 + strlen(value) + 1;
line = malloc(needed);
snprintf(line, needed, "%s%s%s %s", base, slash ? "" : "/", backup->name, value);
```

### 17. `src/pacman/query.c` — file ownership (IMPROVEMENT #5, #13)

**`query_fileowner()`** — Replace loop at line 212 with fast/slow path:
```c
for(i = packages; i && (!found || is_dir); i = alpm_list_next(i)) {
    alpm_pkg_t *pkg = i->data;
    const char *pkg_prefix = alpm_pkg_get_prefix(pkg);
    
    if(!pkg_prefix) {
        /* Fast path: compare against root */
        if(strncmp(rpath, root, rootlen) != 0) continue;
        rel_path = rpath + rootlen;
        if(alpm_filelist_contains(alpm_pkg_get_files(pkg), rel_path)) {
            print_query_fileowner(rpath, pkg);
            found = 1;
        }
        continue;
    }
    
    /* Slow path: compare against prefix */
    size_t plen = strlen(pkg_prefix);
    if(strncmp(rpath, pkg_prefix, plen) != 0) continue;
    const char *rel = rpath + plen;
    while(*rel == '/') rel++;
    if(alpm_filelist_contains(alpm_pkg_get_files(pkg), rel)) {
        print_query_fileowner(rpath, pkg);
        found = 1;
    }
}
```
Remove old `rel_path = rpath + rootlen` at line 201 — that's now handled per-pkg in loop.

---

## Summary of All 30 Changes

| # | File | Change | Fixes |
|---|------|--------|-------|
| 1 | `lib/libalpm/util.h` | Declare `_alpm_pkg_filepath()` | #1 |
| 2 | `lib/libalpm/util.c` | Define `_alpm_pkg_filepath()` | #1 |
| 3 | `lib/libalpm/package.h:97` | Add `char *prefix` | — |
| 4 | `lib/libalpm/package.c:696` | `FREE(pkg->prefix)` | — |
| 5 | `lib/libalpm/package.c:601` | `STRDUP` in `_alpm_pkg_dup` | — |
| 6 | `lib/libalpm/package.c` | `alpm_pkg_get_prefix()` | — |
| 7 | `lib/libalpm/alpm.h` | Declare getter | — |
| 8 | `lib/libalpm/be_local.c:48` | Bump DB version 9→10 | — |
| 9 | `lib/libalpm/be_local.c:780` | Parse `%PREFIX%` | — |
| 10 | `lib/libalpm/be_local.c:1019` | Write `%PREFIX%` | — |
| 11 | `lib/libalpm/add.c:216` | Use `_alpm_pkg_filepath()` | #1 |
| 12 | `lib/libalpm/add.c:537` | chdir save/restore | #2 |
| 13 | `lib/libalpm/add.c` | Inherit prefix from oldpkg, NULL before STRDUP | #8 |
| 14 | `lib/libalpm/remove.c:324` | Add prefix param to `can_remove_file` | #1 |
| 15 | `lib/libalpm/remove.c:448` | Use `_alpm_pkg_filepath()` | #1 |
| 16 | `lib/libalpm/remove.c:624` | Pass `oldpkg->prefix` | — |
| 17 | `lib/libalpm/conflict.c` | Use `_alpm_pkg_filepath()` in all checks | #1 |
| 18 | `lib/libalpm/sync.c:243` | Inherit prefix, free before strdup | #3 |
| 19 | `lib/libalpm/sync.c:193` | Inherit prefix in replacers, free before strdup | #3 |
| 20 | `lib/libalpm/sync.c:1217` | Transfer prefix in load_packages | — |
| 21 | `lib/libalpm/trans.c` or `sync.c` | Sync cache cleanup after transaction | #4 |
| 22 | `src/pacman/conf.h` | Add `OP_PREFIX` | — |
| 23 | `src/pacman/conf.h` | Add `char *prefix` to config_t | — |
| 24 | `src/pacman/conf.c` | Free prefix in `config_free` | — |
| 25 | `src/pacman/pacman.c` | `--prefix` flag + path validation | #7 |
| 26 | `src/pacman/sync.c:537` | Apply prefix in process_pkg | — |
| 27 | `src/pacman/upgrade.c` | Apply prefix for -U | — |
| 28 | `src/pacman/package.c` | Show prefix in -Qi, -Ql, backups | — |
| 29 | `src/pacman/query.c` | Fast/slow path in query_fileowner | #5, #13 |
| 30 | `src/pacman/pacman.c` | Usage text for --prefix | #6, #14, #15 |

---

## Edge Cases & Documented Behavior

| # | Scenario | Behavior |
|---|----------|----------|
| 1 | `--prefix /data --root /chroot` | Prefix = host `/data`, NOT `/chroot/data`. Document: prefix always host-absolute. | #6 |
| 2 | `pacman -S plasma --prefix /data` | All 50+ group members get `/data` prefix. Intentional. | #14 |
| 3 | Deps installed during transaction | Go to root, NOT prefix. Only explicitly named pkgs get prefix. | #15 |
| 4 | Upgrade via `-Syu` | Prefix inherited from installed pkg. No need to re-specify. | — |
| 5 | Old DB (no `%PREFIX%`) | `prefix = NULL` → normal root install. Backward-compatible. | — |
| 6 | DB version 10 → standard pacman | Standard pacman rejects v10 DB with `ALPM_ERR_DB_VERSION`. Provide downgrade script to strip `%PREFIX%` lines. | #9 |
| 7 | Diskspace on alternate drive | NOT checked by `_alpm_check_diskspace`. User must manage manually. | #11 |
| 8 | Scriptlets chroot | Run in `handle->root`, NOT prefix. User apps rarely have impactful scripts. | #12 |
| 9 | `--prefix /nonexistent` | Rejected at CLI parse time with clear error. | #7 |
| 10 | PATH/ldconfig/XDG not updated | Out of scope. Document manual steps: add `/mnt/slow-hdd/usr/{bin,lib,share}` to config. | #10 |

---

## Verification Checklist

- [ ] `_alpm_pkg_filepath()` handles root trailing `/` and prefix without `/`
- [ ] chdir restored after prefixed pkg extraction (next non-prefixed pkg not affected)
- [ ] Sync cache prefixes cleaned after transaction (no leak, no stale data)
- [ ] `query_fileowner` fast path for NULL prefix (no perf regression)
- [ ] `--prefix` + `--root` interaction documented (prefix is host-absolute)
- [ ] Path validated at CLI parse time
- [ ] Double-free impossible (NULL before STRDUP)
- [ ] DB downgrade script available
- [ ] Dependency-inheritance documented (deps → root, not prefix)

Yes, surprisingly easy. Let me break down exactly what's needed:

---

## Implementation scope

### 1. Symlink logic (new function in `add.c`, ~40 lines)

```c
static int _alpm_create_prefix_symlinks(alpm_handle_t *handle, alpm_pkg_t *pkg)
{
    const char *prefix = pkg->prefix;
    alpm_filelist_t *files = alpm_pkg_get_files(pkg);
    
    for(size_t i = 0; i < files->count; i++) {
        const char *relpath = files->files[i].name;
        
        /* Only symlink regular files, not directories */
        if(strlen(relpath) == 0 || relpath[strlen(relpath)-1] == '/')
            continue;
        
        /* Build target: /usr/local/<relpath> */
        char localpath[PATH_MAX];
        snprintf(localpath, PATH_MAX, "/usr/local/%s", relpath);
        
        /* Build source: $PREFIX/<relpath> */
        char srcpath[PATH_MAX];
        snprintf(srcpath, PATH_MAX, "%s/%s", prefix, relpath);
        
        /* Create parent directories if needed */
        char *lastslash = strrchr(localpath, '/');
        *lastslash = '\0';
        _alpm_makepath(localpath);
        *lastslash = '/';
        
        /* Symlink if target doesn't exist */
        if(symlink(srcpath, localpath) != 0 && errno != EEXIST) {
            _alpm_log(handle, ALPM_LOG_WARNING,
                _("could not create symlink %s -> %s\n"), localpath, srcpath);
        }
    }
    
    return 0;
}
```

### 2. Track symlinks for removal (~20 lines)

Store the list of created symlinks. Can be derived: if package has prefix, all `/usr/local/<file>` symlinks belong to it. On removal, iterate files and unlink the corresponding `/usr/local/` path.

### 3. Call it in `commit_single_pkg` (2 lines)

```c
if(newpkg->prefix) {
    _alpm_create_prefix_symlinks(handle, newpkg);
}
```

### 4. Cleanup in `remove.c` (~15 lines)

In `remove_package_files()`, after unlinking files from prefix, also unlink corresponding `/usr/local/` symlinks.

### 5. Directory symlinks for hardcoded paths (~25 lines)

Same idea but only for directories matching package name under `usr/lib/`, `usr/share/`, `etc/`:

```c
/* If package has usr/lib/chromium/ dir, symlink it */
char dirpath[PATH_MAX];
snprintf(dirpath, PATH_MAX, "usr/lib/%s", pkg->name);
if(alpm_filelist_contains(files, dirpath)) {
    char src[PATH_MAX], dst[PATH_MAX];
    snprintf(src, PATH_MAX, "%s/%s", prefix, dirpath);
    snprintf(dst, PATH_MAX, "/%s", dirpath);
    symlink(src, dst);
}
```

---

## Total effort

| Component | Lines of C | Difficulty |
|-----------|-----------|------------|
| File symlinks to `/usr/local/` | ~40 | Trivial |
| Directory symlinks for hardcoded paths | ~25 | Trivial |
| Track/cleanup in removal | ~15 | Trivial |
| Hook into commit_single_pkg | ~2 | Trivial |
| **Total** | **~80 lines** | **One function + two call sites** |

No new database fields needed. No CLI flags. No configuration. It's entirely automatic based on the existing `prefix` field. The symlinks are derived from the file list, so no extra tracking is strictly necessary — on removal, you compute the same symlink paths and unlink them.

---

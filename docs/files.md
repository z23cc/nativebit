# Browse a folder on macOS

The Files example opens a real directory in a NativeBit window. From the source checkout or an SDK root that includes the example, build the existing macOS host and choose the directory to browse.

```sh
bash scripts/build_macos_host.sh
moon run --target native examples/files_demo -- --root "$PWD"
```

Without `--root`, the example uses its current working directory. Click a disclosure arrow to expand or collapse a folder, or click a row to select it. With the list focused, use the arrow keys to change selection and Return to expand or collapse a folder. The list scrolls and only renders rows near the viewport. The **Refresh** button in the window toolbar rescans all open folders. Close the window normally or press Command-Q to release the service.

Open folders update when directory entries are added, removed, or renamed. Replacing an open folder also refreshes its open descendants. To see live updates, open a temporary directory containing a subfolder, expand the subfolder, then create or rename a file in it from a separate terminal. The row should update without pressing Refresh. Selection follows the relative path while that row remains visible. Collapsing a folder moves a descendant selection to its folder row. Deleting the selected item clears selection.

## Use the packages in an app

- `z23cc/nativebit/filetree` holds the backend-independent tree model. Keep one `Tree::new()` per root and cache the depth-first `Tree::rows()` snapshot for rendering. The root row has the empty relative path and stays expanded. The other rows expose their path, name, depth, kind, and optional open-folder status. Use `select(path)`, `toggle(path)`, and `refresh(path)` for user actions.
- `z23cc/nativebit/platform/macos/files` keeps one bounded listing job and native vnode watches for a tree. Create `Service::new(root)`, call `pump(tree)` once before entering the host loop, then keep pumping it on the window thread. Send a model message to refresh the cached rows when `pump` returns true. `active()` lets a `WindowSource` sleep when the service has no job or watch. Call `dispose()` on exit, including error paths. To change the root, dispose the old service and create a new service and tree. [Example wiring](../examples/files_demo/main.mbt)
- A different platform adapter can use `Tree::next_scan()` and `Tree::complete(scan, result)`. Each issued scan needs a completion, even if its folder closed before the result arrived. The model discards stale results and drops descendants whose parent disappeared or changed from a directory to another kind.

Directory reads run off the window thread. A watch registers before enumeration, so changes during a scan can trigger another scan. The service closes watches as folders collapse or disappear. Disposing cancels pending work and returns immediately. A filesystem call already in progress can finish asynchronously before its worker releases the remaining descriptors.

The service lists names and kinds without opening file contents or changing filesystem data. The chosen root is resolved by macOS. Symlinks inside it appear as leaf rows, and descendant scans open each directory component without following symlinks. The example uses the process's normal filesystem permissions.

Each listing takes up to 256 entries in filesystem enumeration order and sorts the displayed subset with directories first. Larger folders and omitted filenames show **Partial listing**. The tree allows up to 16 open folders including the root, with folder nesting up to 12 levels below the root. Live watches cover open folder entries. If a folder becomes unavailable or the filesystem rejects its watch, the row displays the issue and **Refresh** retries it. Refresh also retries an inaccessible root after it returns.

## Verify from the source checkout

```sh
moon check --deny-warn --target all filetree
moon test --deny-warn --target all filetree
moon test --deny-warn --target native platform/macos/files
bash scripts/build_macos_host.sh
moon build --deny-warn --target native examples/files_demo
NATIVEBIT_BENCH_CLOSE_MS=1200 moon run --target native examples/files_demo -- --root "$PWD"
```

The last command opens and closes the example automatically using the host's benchmark close timer. The native tests use temporary directories and exercise real listings, symlink handling, change notifications, truncation, and descriptor cleanup.

## Source documents

The macOS package `z23cc/nativebit/platform/macos/files` also provides synchronous, explicit access to small local source documents. Use the [Studio example](studio.md) to try the flow in a temporary directory.

- Open an existing regular file with `@files.DocumentFile::open(root, relative_path)`. Paths below the chosen root cannot pass through symlinks. The file must be valid UTF-8 without NUL and fit in 128 KiB. The returned `text()` includes any byte order mark and original line endings.
- On an explicit save, replace the baseline with the result of `file.save(new_text)`. Keep the previous baseline and the draft if this raises `DocumentError`. The API writes the exact UTF-8 text supplied by the editor. It never creates a missing source file.
- A changed identity, changed bytes or a busy advisory lock can produce `Conflict`. Reloading starts a new baseline. Never retry by opening the file and blindly applying an old draft.

The adapter checks the current file under a nonblocking advisory lock, writes and syncs a temporary sibling, rechecks the path and bytes, then renames the sibling over the original. The directory must allow replacement. The adapter preserves ownership, permission bits, ACLs, extended attributes and the hidden, no-dump and tracked user flags. It refuses read-only files, set-ID files and files with other BSD flags. Other hard links still reference the old inode. A writer ignoring the lock could modify the file between the final check and rename. Use a trusted local project directory. This protocol does not guarantee recovery after power loss.

## Draft recovery store

`DocumentFile::version()` returns an opaque version token derived from the project, parent and file identities and the original bytes. Check it before attaching a recovered draft to a freshly opened file.

On macOS, `DraftStore::open(root, absolute_path)` reserves an external recovery file for one session. Call `load()` to read the optional UTF-8 payload, `save(text)` to publish a replacement and `dispose()` when the session ends. A missing file returns `None`. An empty payload returns `Some("")`. The binary envelope includes a format version, project identity, length and SHA-256 digest. Payloads are limited to 12 MiB. The application validates its own schema.

Choose an existing private parent directory outside the project. The store and its stable `.lock` sidecar require mode 0600, one link, the current effective user as owner and no ACL. The sidecar stays in place after the exclusive lock is released. Contents are unencrypted. Each save checks the directory binding and previous snapshot, syncs a temporary sibling and renames it into place. Other writers ignoring the lock can race the final checks. Directory metadata durability after power loss is not guaranteed. See the [Studio recovery example](studio.md#recover-drafts).

## Project scans

On macOS, start a background scan with `ProjectScan::start(root, query)`. The nonempty literal must be UTF-8 without NUL and at most 128 KiB. The worker walks directories depth-first, independently of the UI tree, using exact byte matches. It skips dot-prefixed names, `node_modules`, `_build`, descendant symlinks and files that fail the regular UTF-8 document checks.

Call `poll()` on the UI thread. On `Waiting`, yield to the next turn. Each `Found(path, file)` carries a relative path and the matching `DocumentFile` snapshot. Use [editor search](editor.md#literal-search) for individual occurrences. `Finished` reports scanned text files, skipped entries and whether a limit cut the scan short. A skipped subtree counts once. Root read errors yield `Failed`.

When combining disk hits with open drafts, check both the path and `opened.same_file(file)`. The latter compares the captured file identities without reading the disk, so a rename or hard link still identifies the open file. Before navigating to a disk hit, reopen the path and compare `version()` to detect stale contents.

Each scan buffers one match. Poll until completion or call `dispose()` when replacing the query or closing the view. Disposal is idempotent and lets an outstanding read finish in the background. Starting a fifth simultaneous worker fails. Each scan can inspect 4,096 entries, attempt 1,024 files, return 256 matching files and descend 12 levels. This traversal does not interpret Git ignore files.

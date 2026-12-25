# 应用文件与目录监听

应用导入 `z23cc/nativebit/services/files`，由入口传入 `Port`。桌面入口导入 `platform/services/files` 为 `@native`，用 `@native.files(bus, identifier=info.identifier)` 连接[系统服务队列](system.md#连接宿主)。标识符来自 `app_info()`，仅查询应用目录时必需。Web 入口把 `./js/files.mjs` 的 `connectFiles(context, app)` 加入 setup，传入与 `connectStore` 相同的应用标识，再用 `platform/web_services/files` 的 `files()`。OPFS 需要安全上下文，仅接受应用目录内用 `/` 分隔的相对路径，拒绝绝对路径、空分量、`.`、`..` 和反斜杠。

```moonbit
let stop = files.read(scope, path, done, offset=4096L, length=1024, max_bytes=1024)
```

- 每项调用返回取消函数。一次性操作按提交顺序在后台执行，结果由主线程派发。参数错误可以当场返回。调用取消函数或释放 scope 后，已投递的回调也不执行。已开始的系统修改可能完成。所有接口拒绝空路径和 NUL。
- `read` 默认读到结尾，`offset` 为字节偏移，给出 `length` 时至多读取这么多字节，遇到结尾返回短数据。整读、写入和 `copy` 受 `max_bytes` 限制，超出报告 `Limit`。内容为原始字节。
- `write` 默认跟随指向已有文件的链接，在目标旁写临时文件，刷盘后原子替换。macOS 和 Linux 保留目标模式，Windows 用 ReplaceFileW 保留访问控制和文件属性。`append=true` 直接追加，不提供整文件替换保证。OPFS 在可写流关闭时提交。
- `info` 返回类型、字节数和修改时间（Unix 毫秒，未知为 0）。`mkdir` 创建一层目录，`rename` 移动条目，`remove` 删除一个文件、链接本身或空目录。回收使用 `Links.trash`。Web 优先用句柄的 `move`。不支持时，在新位置复制整个条目后再从叶子起逐个删除源，限 4096 个条目，目标已存在则返回 `Exists`。这一路径不保证原子性，中断可能留下两份数据。支持 Web Locks 时同应用各页的文件修改串行执行。移动期间不要绕过接口另写同一条目。
- `link_target(scope, path, done)` 读出符号链接或 Windows 目录联接里存的文字，不跟随，不检查目标是否存在。文字可以是相对路径，相对的是链接所在的目录。不是链接的条目返回 `Invalid`，Web 没有链接，返回 `Unsupported`。
- `folder(scope, Data, done)` 创建并返回应用数据目录，桌面端可直接传给 `@store.open(directory)`。`Cache` 和 `Temporary` 分别用于可重建的数据和临时文件。Web 三者都在本应用的 OPFS 空间内。
- `list(scope, path, done, count=100, max_bytes=65536)` 保持同一个枚举句柄。每次回调收到一页，`page.next` 为 `Some(next)` 时调用一次 `next()` 继续，`None` 表示结束。提前停止要取消以关闭句柄。每页最多 count 个条目，文件名 UTF-8 总字节数超过预算则报告 `Limit`。每页反映系统当时给出的条目，目录变化时应重新枚举。可选的 `below` 在 macOS 和 Linux 逐层拒绝子目录链接，Windows 不支持这个参数。
- `watch(scope, path, on_change)` 注册后先回报 `Rescan`。FSEvents、ReadDirectoryChangesW 或 [Linux inotify](linux.md) 把创建、修改、移动和删除合并为 `Paths` 提示。名称可能缺失或重复，不要用来重建操作历史。溢出或通知积压时 `Rescan` 要求重新检查整个目录。Web 递归监听 OPFS，`Paths` 含监听目录前缀。没有 `FileSystemObserver` 时每 500 毫秒比较路径、文件大小和修改时间，可能漏掉间隔内的短暂变化或同时间戳的等长改写。超过 4096 项或路径总长超过 1048576 个 UTF-16 单元时，每两秒提示 `Rescan`。
- `@files.fake` 把每次请求的编号、参数和回调交给测试。列表下一页和监听复用编号。见 [files_test.mbt](../packages/nativebit/services/files/files_test.mbt)。

## Studio 目录树

Studio 的 `platform/macos/files.Service` 用同一个文件接口监听根目录并更新 `filetree.Tree`。它每次只显示一页 256 项，按目录优先排序，余项显示 **Partial listing**。树最多展开 16 个目录，深度最多 12。根目录由系统解析，子目录逐层用 `openat` 和 `O_NOFOLLOW` 打开，链接是叶节点。替换项目或退出时调用 `dispose()`。

## Verify from the source checkout

```sh
moon check --deny-warn --target all filetree
moon test --deny-warn --target all filetree
moon test --deny-warn --target all packages/nativebit/services/files
bash scripts/build_macos_host.sh
moon test --deny-warn --target native packages/nativebit/platform/macos/files
```

The native tests use temporary directories and exercise real listings, symlink handling, change notifications, truncation, and descriptor cleanup.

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

`Tree::rows(compact=true)` 把已扫描、完整且无监听错误的单子目录链显示为一行，根目录单列。用 `row.path` 展开、折叠、重命名或移动末级目录，勿把显示名当作单个文件名。选择或定位中间目录时用 `row.covers(path)` 找到所在行，操作该目录仍传原路径。刷新后重新取行，分叉会自动拆开。

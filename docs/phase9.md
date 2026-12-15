# Phase 9 · 桌面文档

## 9.1 保存本地文件

在 macOS [Studio](studio.md) 中打开项目文件，编辑后点 **Save** 或在编辑器内按 **⌘S**。文件名旁的圆点表示草稿与上次读取或保存的内容不同。保存保留撤销历史，切换文件不会写盘。

[DocumentFile](files.md#source-documents) 保存打开时的文件身份和原始字节。保存时发现磁盘内容被修改、文件被替换或删除，Studio 会保留草稿。此时可复制编辑内容，再点 **Reload**。对未保存的修改，**Keep editing** 取消重载，**Discard & reload** 仅在重新读取成功后替换草稿。

本阶段支持已有的本地 UTF-8 常规文件，最多 128 KiB。目录监听只刷新文件列表，冲突检查在保存时进行。协作锁无法阻止忽略锁的其他程序在最后一次校验与重命名之间写入。

## 9.2 关闭确认与草稿恢复

在 [Studio](studio.md) 的编辑器按 **⌘P** 搜索已打开的文档，按 **F6** 循环切换，按 **⌘W** 关闭当前项目文件。关闭窗口或退出时逐份确认未保存的修改。取消只中止剩余操作。欢迎页草稿和磁盘版本已变化的恢复副本需要先复制内容。

macOS 和 Windows 的 `run_windows` 新增可选参数 `on_close`。返回 `None` 允许关闭，返回 `Some(message)` 将消息交给该窗口并暂缓关闭。退出时会检查全部窗口，只要有一个暂缓就保留所有窗口。应用处理完提示后，可在 `on_turn` 中调用 `manager.close(id)` 直接关闭。传给 `manager.open` 的同名回调仍负责关闭后的资源清理。参见 [Studio 的宿主接入](../examples/studio/main.mbt)。

macOS 可将 `NATIVEBIT_STUDIO_DRAFTS` 设为项目外的绝对文件路径，启用[草稿恢复](studio.md#recover-drafts)。重启时按文件身份和原始字节核对版本。若磁盘版本已变化，保留草稿并禁用直接保存。草稿以明文存储，默认关闭。检查点按约 300 毫秒合并写入，异常退出可能丢失最近一次写入之后的修改。

## 9.3 项目搜索与跨文件跳转

在 macOS [Studio](studio.md#search-project-text) 按 **⇧⌘F** 或点击 **Search project**，输入单行文本。用上下键选中结果，回车跳转，也可以直接点击结果。按 Esc 取消。**⌘P** 仍按名称查找已打开的文档。

搜索区分大小写。打开的项目文档按当前草稿匹配，欢迎页不参与。后台扫描未展开目录，跳过隐藏项、符号链接、`node_modules`、`_build` 及不符合文档读取条件的文件。最多显示 200 处匹配。磁盘结果跳转前重新检查文件版本，若已变化，点击 **Refresh** 重新搜索。

可移植的 [editor](editor.md#literal-search) 提供匹配、行列换算和选区定位。[ProjectScan](files.md#project-scans) 是 macOS 后台目录扫描接口。扫描和跳转都不写项目文件。

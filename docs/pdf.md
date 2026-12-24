# PDF 文档

在纯包 `z23cc/nativebit/pdf` 中用 `PdfDocument::new(outlines, title~, lang~)` 建文档。传宿主的 `AppContext::outlines()` 或测试用的字形提供器。先等字体就绪。应用负责确认所用字体的许可允许嵌入。编码器不读取字体文件。

`doc.page(w,h)` 的尺寸和坐标单位都是点（1/72 英寸），左上角为原点。`page.text` 接收一行文字、左端和基线坐标、字号与颜色，返回宽度。`path` 填充矢量路径，`image` 复制 BGRA 像素，`clip` 和 `restore` 成对使用。`link` 仅接受 HTTP(S)。`doc.finish()` 生成 `PreparedPdf`，`bytes` 可直接保存。相同命令、像素和字形轮廓给出相同字节。系统字体回退可能随设备而变。

每个 Type 3 字体子集只嵌入用过的文字簇，ToUnicode 保留对应的 UTF-16 序列。文档写入标题、语言及显示标题偏好，不带标记结构。缺少轮廓或遇到彩色字形时返回 `MissingResource`。文档最多 256 页、每边 14,400 点、8,160 个不同的文字簇及度量组合、64 层裁剪、64 MiB 输出。

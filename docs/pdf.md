# PDF 文档

导出时逐个压缩页面内容、字形、图片及透明度数据。长度至少 256 字节且压缩能节省空间的流使用 FlateDecode。

在纯包 `z23cc/nativebit/pdf` 中用 `PdfDocument::new(outlines, title~, lang~)` 建文档。传宿主的 `AppContext::outlines()` 或测试用的字形提供器。先等字体就绪。应用负责确认所用字体的许可允许嵌入。编码器不读取字体文件。

`doc.page(w,h)` 的尺寸和坐标单位都是点（1/72 英寸），左上角为原点。`page.text` 接收一行文字、左端和基线坐标、字号与颜色，返回宽度。`path` 填充矢量路径，`image` 复制 BGRA 像素，`clip` 和 `restore` 成对使用。`link` 仅接受 HTTP(S)。`doc.finish()` 生成 `PreparedPdf`，`bytes` 可直接保存。相同命令、像素和字形轮廓给出相同字节。系统字体回退可能随设备而变。

每个 Type 3 字体子集只嵌入用过的文字簇，ToUnicode 保留对应的 UTF-16 序列。文档写入标题、语言及显示标题偏好，不带标记结构。缺少轮廓或遇到彩色字形时返回 `MissingResource`。文档最多 256 页、每边 14,400 点、8,160 个不同的文字簇及度量组合、64 层裁剪、64 MiB 输出。

## 打印视图与分页

调用 `@widgets.pdf_page(doc, 宽, 高, shaper, (ui, scope, root) => { ... })`，按指定纸张大小构造一次离屏视图。默认浅色，可传 `palette~`。传与字形提供器相同宿主的排版器。视图支持文字及字体样式、圆角框、边框、裁剪和已就绪的像素表面。绘图表面按自身分辨率嵌入，普通文字和边框保持矢量。动画、异步加载和背景模糊等屏幕效果不在离屏视图中重放。应用也可用 `Page::box` 直接绘制圆角边框。坐标保留三位小数，跳过非有限坐标的绘图命令，非法纸张尺寸返回 `InvalidPage`。

长文用 `@widgets.paginate(doc, Markdown(source), shaper, width~, height~, margin~, header~, footer~)`。页眉和页脚回调接收页面、从 1 开始的页码和本次排版的总页数，请在页边距内绘制。段落和代码按行分页，等宽列的表格按整行分页并重复表头。大于整页的行从新页开始，在单元格的行间分页并重复表头。连表头和一行文字都放不下才报 `Limit`。链接沿用 HTTP(S) 约束，图片使用替代文字。

Web 仅对 PDF 提高轮廓采样密度（640 像素/em）。在装有测试字体的 Mac 上运行 `node tests/pdf_suite/trace.mjs`，可比较 Chromium 轮廓与 CoreText 原始曲线，检查拉丁字母、汉字和极细字形的双向距离。

## 系统打印

共享应用接收 `services/panels` 的 `Printer`。打印请求只接受 `doc.finish()` 返回的 `PreparedPdf`。先生成文档，在用户按下打印键时调用 `scope.on_cleanup((printer.call)(pdf, done))`。取消回调不会撤销已提交的打印作业。测试用 `fake_printer(p => 0)` 模拟系统接受请求，返回 -1 模拟取消。没有适配器时传 `@services.Op::absent()`。

macOS 入口用 [系统面板](system.md)的 `panels.printer()`，通过 PDFKit 将文档交给所属窗口的打印面板。Web 入口安装 `connectPanels`，调用 `platform/web_services/panels` 的 `printer()`。浏览器需要内置 PDF 查看器和用户手势。PDF 在隐藏框架中打开，稍后释放临时地址。浏览器可能拦截打印，也不会回报用户是否点了取消。`Submitted` 只表示已调用打印接口。

离屏排版把同一行的文字、字重与方向一起交给宿主，按返回的文字簇分配颜色、下划线与链接。场景中的等宽笔画用 PDF 曲线描边，变宽笔画用轮廓填充。图表的画布、`graphics.svg` 图标和数学公式使用每点 4 像素的表面，原有照片缓冲区保留原始像素。离屏宿主没有图片解码器和图标图集，请在构造页面前准备好像素或用 `graphics.svg`。图集图标、实时视频、着色器和背景特效不输出。缺少实际像素资源或字形时可能返回 `MissingResource`。

Web 打印时，离屏框架在发起下一次打印、两分钟超时或会话结束时释放，避免浏览器提前发送 `afterprint` 导致内容丢失。

Windows 入口同样用 `panels.printer()`。在单独的 STA 线程显示 PrintDlgEx，沿用设备设置生成打印票据。Direct2D 根据同一份 `PreparedPdf` 冻结的图元列表绘制每页，文字复用原始字形轮廓。显示列表上限 64 MiB，超出时返回 Invalid。此端口不接收外部 PDF，不会从文件重新解析图元。

# NativeBit Web 工作台 Safari 验收

用同一个 ZIP 检查 macOS 与 iPhone 或 iPad。记录对应的提交号、CI 运行链接和 ZIP 的 SHA-256。包内的 `SHA256SUMS` 用于检查文件是否完整。浏览器自动化只覆盖 Chromium 和 Playwright WebKit，正式版 Safari、系统输入法和 VoiceOver 需要逐台验证。

## 在 Mac 上打开

从仓库 `check` 工作流的 Artifacts 下载 `NativeBit-web-acceptance`，解开下载的外层归档。也可在安装好 Playwright 双引擎的源码目录运行 `python3 -B scripts/build_web_workbench.py --package`，产物在 `_build/dist/`。在包含内层 ZIP 的目录执行以下命令。解包目录应为空。

```sh
shasum -a 256 NativeBit-web-acceptance.zip
unzip NativeBit-web-acceptance.zip -d nativebit-web
cd nativebit-web
shasum -a 256 -c SHA256SUMS
python3 -m http.server 8000 --bind 127.0.0.1 --directory site
```

所有文件校验通过后，用正式版 Safari 打开 <http://127.0.0.1:8000/apps/web_workbench/index.html>。结束后在终端按 Ctrl+C。运行已打包的站点无需 MoonBit、Node 或 Playwright。

## 在 iPhone 或 iPad 上打开

将同一包的 `site/` 内容放在测试设备可访问的 HTTPS 测试站点，保留 `apps/` 和 `platform/` 的相对路径。用 Safari 打开该站点下的 `apps/web_workbench/index.html`。Mac 上的回环地址仅限本机使用。若启动失败，检查服务器是否将 `.wasm` 作为 `application/wasm`、`.mjs` 作为 JavaScript 返回。

## 每台设备各记录一次

1. 等待列表、编辑器和工具栏出现。检查多行中文排版、圆角、阴影及滚动时的裁剪。
2. 在多行编辑器输入拼音，保持候选窗打开，依次滚动列表和编辑器。记录候选窗是否跟随光标、拼音是否保留，以及选词后文字是否只插入一次。
3. 用 VoiceOver 定位“多行中文 IME 编辑器”并记录实际朗读。找到“主题”按钮并激活，核对朗读、焦点和界面颜色变化。确认一次激活只切换一次，编辑器原文未变。
4. 若使用硬件键盘且 DOM 焦点已在“主题”按钮上，分别轻按 Enter 和空格。每次应切换一次主题，焦点留在按钮上。读屏软件接管按键时，单独记录 VoiceOver 激活结果。
5. 用 VoiceOver 聚焦编辑器后直接输入英文和拼音。核对每个字只出现一次，朗读跟随输入，候选窗在光标处，焦点不离开编辑器。在 iPhone 上确认聚焦时页面不缩放，键盘不遮挡光标。Windows 上用 NVDA 在 Chrome 和 Firefox 中重复。
6. 在 iPhone、Android 和桌面 Chrome 中聚焦一个 PIN 或密码字段。核对读屏读作安全文本字段，手机弹出键盘，输入与退格有效。浏览器中已为该站点保存过密码时，核对字段不会自动填入，离开页面时也不提示保存。

读屏软件自己移动光标或选区（“设置选区”）目前不会传给应用，只有按键移动的光标有效。

| 记录项 | 本次观察 |
| --- | --- |
| 提交号、CI 运行、ZIP SHA-256 | |
| UTC 时间、机型、OS、Safari 版本 | |
| 视觉检查 | 未测 |
| 输入法、候选窗位置、会话与提交次数 | 未测 |
| VoiceOver 朗读与主题切换 | 未测 |
| 硬件键盘激活与焦点保持（如适用） | 未测 |
| 读屏聚焦后输入、朗读与光标位置 | 未测 |
| 结论与可复现步骤 | 未测 |

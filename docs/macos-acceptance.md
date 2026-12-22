# NativeBit macOS 输入法与 VoiceOver 验收

每台 Mac 单独记录。使用可信来源的 `NativeBit-macos-ax-acceptance.zip`。GitHub Actions 的同名产物需先解开外层归档。保留下载来源和 ZIP 摘要。示例仅供本地测试，未做 Developer ID 签名和公证。

## 运行

在 ZIP 所在目录使用新的解包路径。查看 `BUILD.txt`，确认提交、处理器架构与系统版本匹配。文件校验只能检查包内一致性。

```sh
shasum -a 256 NativeBit-macos-ax-acceptance.zip
unzip NativeBit-macos-ax-acceptance.zip -d nativebit-ax
cd nativebit-ax
shasum -a 256 -c SHA256SUMS
cat BUILD.txt
./NativeBit-AX --check
./NativeBit-AX
```

若系统限制运行下载的程序，请从相同提交的源码目录构建。安装 MoonBit 和 Xcode 后执行以下命令。

```sh
bash scripts/build_macos_host.sh
moon run --target native --release --deny-warn examples/ax_validation_mac -- --check
moon run --target native --release --deny-warn examples/ax_validation_mac
```

`--check` 在窗口内通过 AppKit 激活按钮，检查五个状态后自动退出。成功时打印 `MAC_AX_VALIDATION_PASS`。它检查应用提供的辅助功能树，无法确认读屏软件的实际输出。最后一条命令启动交互窗口。

## VoiceOver 人工检查

用 Cmd+F5 开启 VoiceOver。用 VO+方向键定位控件，VO+空格激活按钮，VO+Shift+H 可单独复述帮助。配合 Accessibility Inspector 检查属性。每次切换状态后重新定位两个输入框，分别记录实际朗读与手动复述的内容。

1. 初始状态下，“姓名”为单行 `AXTextField`，“备注”为多行 `AXTextArea`。检查标题、值和选区，确认没有错误提示。可用中文输入法修改内容，记录选词是否只提交一次。
2. 激活“显示错误”。姓名应提示“请填写完整姓名”，备注应提示“请补充联系方式”。检查各自的 `AXHelp`，确认 `AXLinkedUIElements` 只连接本字段和对应的错误节点，且可以反向定位。错误节点的 `AXRoleDescription` 为 `error message`。检查 `AXValue` 与选区未被提示污染。
3. 激活“清除”。两条错误、帮助和关联都应消失，输入内容保留。
4. 激活“仅标记无效”。两个控件的 `AXHelp` 均应为 `Invalid value`，没有独立错误节点。显示具体错误时该按钮禁用，需先清除。
5. 再次激活“清除”。确认默认提示消失，继续编辑正常。关闭窗口结束。

## 工作台中文输入法

在同一解包目录运行以下命令。第一条回放合成输入和滚动，第二条启动交互窗口。

```sh
./NativeBit-Workbench --script ime-scroll-retry
./NativeBit-Workbench
```

若从相同提交的源码构建，先运行上方的宿主构建命令，再用 `moon run --target native --release --deny-warn apps/workbench` 启动。

1. 切换到系统中文输入法，点击多行编辑器，输入拼音并保持候选窗打开。
2. 分别滚动列表和编辑器，保持插入点可见。记录拼音是否保留、候选窗是否仍跟随插入点。
3. 选词后核对最终文本、插入次数和光标位置。再输入一次拼音并取消，检查是否留下多余文字。

## 逐台记录

| 记录项 | 本次观察 |
| --- | --- |
| 提交号、CI 链接、ZIP SHA-256 | |
| UTC 时间、机型、macOS 版本、VoiceOver 设置 | |
| 中文输入法、选词与提交次数 | 未测 |
| 姓名单行，初始、报错、清除时的实际朗读和选区 | 未测 |
| 备注多行，初始、报错、清除时的实际朗读和选区 | 未测 |
| 双向关联、默认提示与再次清除 | 未测 |
| 工作台滚动时的候选窗、组字、提交和取消 | 未测 |
| 结论及异常复现步骤 | 未测 |

自动回放无法观察系统候选窗或 VoiceOver 实际朗读。请单独填写人工结果。

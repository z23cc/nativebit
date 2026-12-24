# 硬件端口

## MIDI

应用导入 [hardware](../packages/nativebit/hardware/pkg.generated.mbti)。桌面用 `platform/hardware.port(app, now_ms)`，浏览器接入 [connectHardware](../platform/web/hardware.mjs) 后用 `platform/web_hardware.port(now_ms)`。传入返回毫秒数的单调时钟。建立端口不会枚举设备或请求授权。

1. 由应用调用 `port.midi(scope)` 请求访问。仅在确实需要系统专用消息时传 `sysex=true`。浏览器可能询问权限。没有适配器时返回 `Unsupported`，拒绝授权为 `Error(Denied)`。
2. 在唤醒后的事件循环调用 `midi.step(emit)`。首次枚举和设备变化都发出 `Ports`，按方向与 id 匹配。macOS 用 CoreMIDI UID，Windows 用 WinMM 设备接口路径，缺少路径时以 `session:` 标明临时标识，Web 用 MIDIPort.id。
3. 每个会话用 `open(endpoint)` 打开一个端点，等 `Opened` 后调用 `send(bytes, at_ms=...)`。时间是同一时钟的绝对毫秒，省略或已过期时立即发送，最多提前一天。一次发一条完整消息，系统专用消息含首尾最多 65,536 字节。作用域结束或调用 `close()` 会撤销排队发送，向用过的通道发 All Notes Off。拔出时收到 `Error(Disconnected)`，重新访问后可再选设备。
4. `Message(ms, bytes)` 给出首字节所在包的到达时间。CoreMIDI 用主机时间，WinMM 用启动输入以来的整毫秒，Web 用事件时间戳。读取时用宿主测得的包龄换算，误差包括应用时钟、浏览器时间量化与读取开销。Windows 定时发送按整毫秒排队，系统调度可能延迟，未测硬件端到端精度。

每路队列最多 256 包。满时优先淘汰最旧的普通数据包，保护 Note Off 和速度为零的 Note On。只剩受保护的包时拒绝新普通包，新的释放消息可以替换最旧包。应用先收到 `Error(Overflow(n))` 再收到保留下来的数据。计数单位为宿主包，一个 CoreMIDI 包可能含多条消息，长消息也可能分包。共享的 `Decoder` 还原运行状态、穿插的实时消息和分片，超长的系统专用消息单独计一次溢出。

Linux 按需打开 ALSA 序列器，缺库或没有序列器时返回 `Unsupported`。端点 id 为当前会话的 client:port，重连可能变化。工作线程以单调时钟排程，读取事件时记录到达时间。未验证实体 MIDI 设备。

## 串口与 HID

调用 `port.devices(scope, Serial)` 或 `port.devices(scope, Hid)`，在主循环醒来后用 `devices.step(emit)` 处理事件。枚举只在调用时启动。浏览器返回已授权设备。要在安全上下文里显示选择器，请在点击回调中直接传入 `RequestSerialFromGesture` 或 `RequestHidFromGesture`，不要延迟到下一帧。缺少 API 时返回 `Unsupported`，取消或权限拒绝为 `Failed(Denied)`。

- `Found(items)` 中的 id 只用于本次枚举。用 `item.matches(vendor=..., product=..., page=..., usage=...)` 筛选，省略的字段不限。每次枚举只打开一个设备。不要持久化下标。
- 串口使用 `devices.open(item, serial=config)`，设置波特率、7 或 8 个数据位、1 或 2 个停止位、无校验或奇偶校验、硬件流控及可选的 DTR 和 RTS。开启硬件流控时不要手动指定 RTS。连接后用 `devices.write(Serial(bytes))` 发出 1 至 65,536 字节，`Input(bytes)` 是一批字节，按应用协议自行拼包。桌面独占打开，关闭时还原串口参数。
- HID 使用 `devices.open(item)`。为避免系统输入监控授权及读取系统输入，拒绝鼠标、指针、键盘和小键盘。先检查 `item.protected_input()`。调用 `write` 时传 `Output(id, bytes)`、`SetFeature(id, bytes)` 或 `GetFeature(id)`。收到 `Report(id, bytes)` 或 `Feature(id, bytes)`。报告号与数据分开，没有报告号用 0。写入前检查描述符长度，Windows 按 HIDP_CAPS 的固定报告长度减去首字节，较短的数据由应用补零。macOS 拒绝无法解析的描述符，包括全局 Push/Pop。
- 收到 `Connected` 再写。每次只允许一个在途写入或特征查询，收到 `Written` 或 `Feature` 后才能继续，否则返回 `Busy`。收到 `Failed(Overflow(n))` 表示丢了 n 个输入批次，请重新同步协议。断开时 `Failed(Disconnected)` 结束会话，包括还在等待的操作。调用 `close()` 或释放作用域会关闭连接并丢弃迟到的事件。

串口使用 macOS 的 termios、Windows 的 COM 和 Web Serial。Linux 的 termios 适配器支持常用波特率，枚举 ttyUSB 和 ttyACM 系列。HID 使用 IOKit、Windows HID 和 WebHID。Linux hidraw 还需按接口解析描述符并处理权限，当前返回 `Unsupported`。

# 硬件端口

## MIDI

应用导入 [hardware](../packages/nativebit/hardware/pkg.generated.mbti)。桌面用 `platform/hardware.port(app, now_ms)`，浏览器接入 [connectHardware](../platform/web/hardware.mjs) 后用 `platform/web_hardware.port(now_ms)`。传入返回毫秒数的单调时钟。建立端口不会枚举设备或请求授权。

1. 由应用调用 `port.midi(scope)` 请求访问。仅在确实需要系统专用消息时传 `sysex=true`。浏览器可能询问权限。没有适配器时返回 `Unsupported`，拒绝授权为 `Error(Denied)`。
2. 在唤醒后的事件循环调用 `midi.step(emit)`。首次枚举和设备变化都发出 `Ports`，按方向与 id 匹配。macOS 用 CoreMIDI UID，Windows 用 WinMM 设备接口路径，缺少路径时以 `session:` 标明临时标识，Web 用 MIDIPort.id。
3. 每个会话用 `open(endpoint)` 打开一个端点，等 `Opened` 后调用 `send(bytes, at_ms=...)`。时间是同一时钟的绝对毫秒，省略或已过期时立即发送，最多提前一天。一次发一条完整消息，系统专用消息含首尾最多 65,536 字节。作用域结束或调用 `close()` 会撤销排队发送，向用过的通道发 All Notes Off。拔出时收到 `Error(Disconnected)`，重新访问后可再选设备。
4. `Message(ms, bytes)` 给出首字节所在包的到达时间。CoreMIDI 用主机时间，WinMM 用启动输入以来的整毫秒，Web 用事件时间戳。读取时用宿主测得的包龄换算，误差包括应用时钟、浏览器时间量化与读取开销。Windows 定时发送按整毫秒排队，系统调度可能延迟，未测硬件端到端精度。

每路队列最多 256 包。满时优先淘汰最旧的普通数据包，保护 Note Off 和速度为零的 Note On。只剩受保护的包时拒绝新普通包，新的释放消息可以替换最旧包。应用先收到 `Error(Overflow(n))` 再收到保留下来的数据。计数单位为宿主包，一个 CoreMIDI 包可能含多条消息，长消息也可能分包。共享的 `Decoder` 还原运行状态、穿插的实时消息和分片，超长的系统专用消息单独计一次溢出。

Linux 尚无 ALSA 序列器适配器，返回 `Unsupported`。枚举、订阅、排程、取消与断连需要独立的事件循环和缓冲区管理。

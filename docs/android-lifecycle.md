# Android 16 窗口生命周期

A1 负责 Activity、Surface、几何、重绘与运行时的交接。A2 接入 Vulkan 交换链。A3 用 MoonBit SignalHost、Android StaticLayout 和 Vulkan 绘制示例窗口。沿用 [Android 16 双 GPU 验收](device-evidence.md#android-16)，模拟器和可控呈现端都不能代替 Mali 或 Adreno 真机。

## 所有权

进程只创建一条运行时线程。每个逻辑窗口有独立的运行时对象和调度状态。配置重建只传递逻辑窗口，不保留 Activity、View、旧 Surface 或旧输入快照。新 Activity 绑定后，旧 Activity 的暂停、销毁和帧完成都无权改变新绑定。最终关闭在串行运行时队列上执行一次。进程死亡不承诺恢复未保存的状态。

主线程接收系统回调、合并帧请求、控制输入许可。窗口从遮挡开始。恢复、Surface 可用、有效尺寸、密度和 Insets 齐备时，运行时依序收到 ViewportChanged、WindowExposed，再尝试完整提交。每次换面、可见性恢复或几何变更都重新授权。相同尺寸也必须重画。只有当前代呈现成功且完成通知返回主线程后才开放输入。

## 同步边界

[Surface 销毁回调](https://developer.android.com/reference/android/view/SurfaceHolder.Callback#surfaceDestroyed(android.view.SurfaceHolder)) 返回前必须结束对旧面的访问。主线程先撤销新访问资格，再排空当前访问并完成必要解绑。布局、帧编码、应用逻辑、GPU 完成等待都不得进入这个临界区。撤销不能等运行时队列里的任务。进入临界区的原生操作不能反向等待主线程。

暂停或撤销先关闭输入。运行时清理按取消接触、结束 IME、遮挡的顺序执行，控制消息不经过普通输入门槛。旧帧在访问 Surface 前和完成发布时分别复核授权。帧被拒绝时保留重绘需求，禁止靠排队成功开启输入。驱动阻塞仍是 A2 需要实测的风险，超时不能当作解绑已完成。

[异步重绘请求](https://developer.android.com/reference/android/view/SurfaceHolder.Callback2) 由主线程按帧归集。帧开始后新增的请求属于下一帧。成功、终止失败、替换及销毁均须恰好结算一次。先摘下待结算列表，再通知调用者，防止回调重入影响下一代。

## 设计评审后的约束

1. 每次绑定、每次 surfaceCreated 和每个有效视口都取得独立身份。Surface 对象可能复用。onDestroy 主动撤销本次绑定，迟到的 surfaceDestroyed 对本代清理幂等。新绑定接手前先排空旧绑定。只在 isChangingConfigurations 为真时保留窗口。
2. 尺寸、方向、密度或 Insets 更新只切换几何代，取消指针捕获并使旧命中无效。有效几何之间的切换不解绑 Surface、不结束 IME、不遮挡，未结算的重绘由新几何继续承担。监听当前显示器方向，覆盖[尺寸不变的半圈旋转](https://developer.android.com/codelabs/android-camera2-preview)。暂停、换面、销毁才完整撤销。几何或可见期切换都会改变传给 step_paced 的调度代号。
3. 运行时在 step 内同步调用提交端，提交端在同一把锁内检查代号并完成受限操作。主线程先标记代号失效，再取锁排空并直接解绑。只允许受信的平台代码访问面。运行时完成后，主线程再次检查身份。新窗口先进入遮挡，取消和遮挡之后无面也执行 step 以派发动作和清空队列。
4. 无法绘制时收到的系统重绘立即结算。可画时主动发曝光。Accepted 以真实同步提交为前提。Retry、Deferred 和仍欠整帧的 NoWork 保留请求并重新唤醒。Fatal 关闭输入并报告故障。空闲按运行时给出的等待时间唤醒。
5. 验证覆盖布局阻塞两秒时撤销、已进入访问区时销毁、进入前失效、Activity 交错与最终关闭、输入法改变几何、等大换面、分帧重绘和隐藏时继续派发。受控设备测试直接访问 Surface，避免 SurfaceHolder 自带的锁掩盖竞态。

## A2 Vulkan ownership after design review

1. A direct Canvas target still holds the Face lock during holder access. Vulkan gets a private
   [Surface](https://developer.android.com/reference/android/view/Surface#Surface(android.view.SurfaceControl))
   on a child SurfaceControl. Only the UI handles the parent, child size, visibility and detach.
   No Vulkan call may hold the Face lock. Removal submits a detach transaction before returning.
   It never waits for SurfaceFlinger or GPU completion.
2. Check the lease before acquire. Once acquired, finish submission and presentation on the
   private child even if revoked. Suppress stale acceptance and input. A geometry change can
   leave one old frame visible until the next full redraw. Track acquire completion separately
   so a failed submit can retire the entire chain without waiting on an unsent render fence.
3. Pause revokes input and drawing but keeps the child and its last image. Only removal,
   replacement or final detach retires the child. Queue release directly on the serial worker
   after in-flight work and before shutdown, even if the runtime failed.

Poll two frame slots before starting runtime work. Use FIFO, zero-timeout acquire, one render
semaphore per image and one acquire semaphore per slot. Recheck surface capabilities after
SUBOPTIMAL and on size or transform changes. Use the actual Vulkan transform for
[pre-rotation](https://developer.android.com/games/optimize/vulkan-prerotation).
If the compositor changes only the pre-rotation hint after the first frame, a successful
swapchain replacement requests a full repaint on the current lease. The logical size,
display rotation and format must still match. This preserves pending editor focus and
clicks. An out-of-date swapchain, surface loss or a real viewport change still blocks
stale input until the replacement frame is accepted.

Queue idle is restricted to Android retirement on the worker. This relies on the Android
queue release operation and has [no portable WSI guarantee](https://docs.vulkan.org/guide/latest/swapchain_semaphore_reuse.html).
Require separate physical Adreno and Mali runs for this path. The original probe cannot admit A2.

### Run the Vulkan probe

Build with `python3 -B scripts/build_android_host.py`. Install the same signed
`_build/android_host/NativeBitLifecycle.apk` on both phones. Use a test device with no
existing `dev.nativebit.lifecycle` package. Record the installed APK hash, API, page size,
GPU, commit and device family. Start the probe with
`adb shell am start -W -n dev.nativebit.lifecycle/.VulkanActivity`. Read
`adb logcat -b main -s NativeBitVk:I NativeBit:E` and send keys with
`adb shell input keyevent KEYCODE_L` while the probe has focus.

* P, L, U and V request portrait, landscape and their reverse orientations.
  Verify actual viewport rotations, final swapchain transforms and screen pixels. Read
  red and green above blue and yellow. Sample 15% from each edge. The parent SurfaceView does not
  contain the child pixels. A transform hint can lag the first resize.
* 1 and 2 hold the worker for 1.5 seconds after acquire or after submit. Press R during
  the hold. Run five of each. Expect detach before RETRY, release before the next
  successful frame, and SPACE to report input=true after repaint. Record detach and
  build times separately. F closes the window.
* 3 and 7 inject OUT_OF_DATE at acquire and after present. 4 injects SURFACE_LOST.
  Each must rebuild, expose and present again. 5 injects submit failure and 6 injects
  DEVICE_LOST after presentation. Press 9 then R to inject device loss during retirement.
  Start a fresh Activity for each terminal test. Verify visible failure,
  input=false, release and shutdown. Fault commands use a test build define.
* Uninstall the probe after testing. Keep both the A0.1 evidence check and the A2
  physical runs mandatory. This Activity draws a diagnostic pattern only. DrawShape,
  SignalHost, text and actual device loss remain outside this check.

## A3 UI and text

Build with the locked MoonBit runtime, JDK 21 and the Android toolchain above.
`python3 -B scripts/build_android_host.py` builds the MoonBit foreign library from
`experiments/android_host`, embeds both SPIR-V stages and checks the signed APK.
`UiActivity` is the launcher. The Canvas and Vulkan probes remain separate activities.
The counter accepts touch and the diagnostic keys. Page Up/Down remain available
for repeatable scroll checks. IME editing, clipboard and accessibility remain
outside this rendering check.

The APK and the native layout tests both load the daily bundle through RuntimeHost.
Its viewport-sized root gives the growing page a definite height. A plain auto-sized
root can collapse the scroll viewport to zero and make the whole content height
scrollable. Assert the root and viewport dimensions before checking scroll offsets.
The build also runs the shared Flex scroll checks and the fixed-seed layout baseline.

* The process worker initializes MoonBit once. Each retained window owns a SignalHost,
  SceneDriver and AndroidText cache. On resize the window converts safe insets from
  pixels to points once. A density or font-scale change advances the text epoch.
  Keep the last accepted epoch during a configuration change. On the next accepted
  frame retire obsolete shapes, including cached rasters. NeedReshape drops those IDs
  without individual release callbacks. A further configuration change discards any
  superseded epoch that never reached acceptance.
* Each step borrows a single JNI context. The MoonBit submit callback validates the
  packet and copies clipped quads and line rasters before entering Vulkan. After pipeline
  creation and upload, recheck the lease before acquiring an image. The Java
  callback synchronously submits the current frame. It never passes a pointer as a
  probe command. Unhandled NBEX features and invalid packets fail the frame.
* Vertex positions and scissors rotate into the swapchain by its actual preTransform.
  The fragment shader applies the inverse to gl_FragCoord.xy, in physical pixels.
  Both edge coverage and atlas indexing use that logical pixel center. Interpolating
  positions across a triangle made edge coverage depend on the rotation, even for
  integer rectangles. A pixel center is already offset by half a pixel.
* SignalHost receives Accepted, Retry or UnsupportedFeature. WindowHost keeps the
  actual presenter result, including Deferred, Rebuild and DeviceLost. A paced step
  uses the display interval in nanoseconds. Idle returns -1. A hidden mounted window
  drains work without drawing. Exposing it requests a full frame.
* StaticLayout measures UTF-16 paragraphs and provides line geometry. The cache key
  includes shape, line and density times zoom. Tintable coverage uses R8. Intrinsic
  color uses premultiplied BGRA8. Each polled frame slot owns its upload buffer.
  The shader converts encoded colors to linear light before premultiplied blending
  into an sRGB target. Ellipsis, custom spacing, app fonts, inline boxes, different
  run sizes and run colors are unsupported.

### GPU rotation check

Run the following on each physical Adreno and Mali device with ANDROID_SERIAL
set. The build emits a standalone test for each ABI using the same UiPipeline
and SPIR-V as the APK. Readback and synchronous queue waits stay in this test.

```sh
(
  set -eu
  abi=$(adb shell getprop ro.product.cpu.abi | tr -d '\r')
  probe="/data/local/tmp/nativebit-rotation-$$"
  trap 'adb shell rm -f "$probe"' EXIT
  adb push "_build/android_host/rotation_gpu-$abi" "$probe"
  adb shell "chmod 700 $probe && $probe"
)
```

The test draws a fixed scene to an sRGB image, copies its RGBA bytes to host
memory and maps each pixel back to logical order. Require zero differing pixels
in all nine comparisons against the unrotated output. Record the GPU name and
the matching APK and probe digests. Run the window checks separately to cover
WSI and composition.

### Device checks

Use a fresh install of the same signed APK on each physical Adreno and Mali device.
Record the commit, installed SHA-256, page size, API and Vulkan GPU. Start
`adb shell am start -W -n dev.nativebit.lifecycle/.UiActivity`. Filter the app PID
in logcat for NativeBitUi, NativeBitVk and NativeBit. Send the following key events
only while UiActivity has focus. Uninstall the test APK after the run.

1. Check AndroidText OK, then ACCEPTED with wait=-1. Check that the foreground has
   no periodic steps. SPACE increments the counter. T increments and refuses one
   submission. Expect RETRY then ACCEPTED on the same generation without a second key.
2. D increments and holds the worker for 900 ms after upload. Send R during
   the hold. Expect detach, "revoked before acquire", RETRY, release and a new
   accepted generation that shows the increment exactly once.
3. Capture P, L, U and V. Verify viewport rotations 0 through 3, the light heading,
   dark text on white, green leaf, accented Latin and text field. The 128/255 mint
   strip over the teal panel should read RGB (129, 182, 159) within three levels.
   Locate the checklist from the note panel bounds. The panels share a row when
   the inner width reaches 512 pt. Compare app pixels with matching safe insets and record
   the swapchain preTransform. Check the first accepted frame after rotation and
   again after R recreates the Surface. Compare the same orientation and safe
   area byte for byte. A matching repeat cannot erase a first-frame mismatch.
4. Go Home. Check for a hidden turn with wait=-1 and no periodic steps. Resume and
   check the counter. X injects UnsupportedFeature at the submit callback. Expect
   one visible terminal error and no retry loop. F closes the window once.
5. On a dedicated emulator, exercise a 280 by 640 point viewport at 200% font scale
   and rotate it. Verify both digits on each row stay together and all eight note
   characters remain above the navigation bar. At the same font scale, capture
   900 by 700, shrink to 200 by 320, drag and page to the end, then return to
   900 by 700. Compare the app pixels with the initial large viewport once the
   insets match. Restore the original emulator settings.
   The worker also checks epoch retirement and wrapped versus unwrapped space widths.

An emulator run exercises integration only. Each physical GPU must pass this path
in addition to A0.1 and A2 before admission.

## A4 触摸输入与手势仲裁

设计评审以 A3 的已提交画面为准。主线程如果直接判定滚动，就看不到
`SceneDriver.touch_axes` 声明的拖动方向。若同步向运行时查询，GPU 或布局
阻塞又会拖住主线程。因此 SurfaceView 只采样，逻辑窗口的串行运行时负责判定。

1. [MotionEvent](https://developer.android.com/reference/android/view/MotionEvent)
   的索引可以变。按 pointer ID 关联两指，复制历史和当前采样、单调时间、系统
   touch slop 与速度。坐标以 View 左上角为原点，传入场景时只除一次密度。
   Insets 已体现在布局中，Vulkan 预旋转不改变输入坐标。
2. 当前绑定和已接受的几何共同授权。失焦、重建交换链和撤销几何使
   排队中的旧样本失效，已经开始处理的手势在串行队列上取消。取消独立于
   GPU 是否有空闲帧。分屏窗口的新 DOWN 可先于焦点恢复，旧序列不能续接。
3. 主指按下时从已显示的场景取拖动轴。越过阈值时由较大的位移轴决定归属，
   相等取纵轴。保留轴继续拖动，其他方向先取消按压再滚动。滚动以按下点
   为锚，传入手指位移的反向增量。惯性由 Android 单独积分，首个点按只刹车，
   同一指继续移动仍可开始新滚动。阈值内的释放沿用按下位置，避免轻抖选字。
4. 第二指终止单指操作。双指用中点、距离比和逆时针角度增量。任一指离开
   即结束，第三指、系统取消或 ID 异常均取消。余指不继承按压。
5. 拖动节点与编辑框的按下回调延至确定拖动或点按后再分发，期间保留原始位置、
   时间与命中身份。旧目标消失时不把点击转给新节点。运行时最多排队 256 个
   样本，超限取消整段，避免只丢掉抬手。按派发顺序处理采样，抬手时间早于
   最后一个重采样点时沿用后者的时间。

### 设备核验

在两台真机上分别运行同一个签名 APK。记录摘要、设备 GPU、系统和页大小。
启动 UiActivity，等待当前代 ACCEPTED。观察 NativeBitUi 日志和应用区域截图。

* 在四个方向上点按计数按钮，每次只增加一次。按住后重建，释放旧按压不得计数。
* 竖屏按 B 把示例 Surface 缩到 200 × 280 dp。在按钮上快速向上滑动，确认
  CANCEL 先于 SCROLL_BEGIN，抬手后 SCROLL_END、FLING_BEGIN、FLING_END
  依次到达，页面移动且计数不变。再次按 B 恢复，等待画面空闲。
* 竖屏按 C、J、M，经 View 重放带两个不同 ID 且索引交换的 MotionEvent。
  C 为带取消标记的抬指，J 为第三指介入，两者均应撤销缩放。M 正常抬指后
  标题放大，计数不变。此重放不测触控硬件，另用两根手指做真实缩放。
* 模拟器只补充 16 KiB 页覆盖。没有 Mali 真机记录时不能通过 A4 正式准入。

## A5 单行输入与输入法

示例的三条任务和随手记使用普通单行 `TextBuffer`。一行内容允许视觉换行。
本阶段不向输入法提供密码明文，不承诺文档、多行、剪贴板或浮动选区工具栏。

1. 主线程的 [InputConnection](https://developer.android.com/reference/android/view/inputmethod/InputConnection)
   维护可立即查询的 UTF-16 副本。最外层批次结束时一次发布文本、选区和组合区。
   `setComposingRegion` 在已有文字上划出的范围留在副本中，重新选词时才替换。
   普通选区使用有序端点。合法偏移不能截断代理对。
2. 工作线程维护字段会话、同步代次和代内序号，同时检查编辑前的完整状态。
   `apply_ime_snapshot` 在两个运行时回合之间执行，经过输入过滤和历史管理。
   每个替换保留实际 UTF-16 范围，避免公共前缀或组合区掩盖用户改动。
   每次都读回实际模型。过滤修正后，只允许在同一字段的当前插入点续接普通输入。
   外部改动或无法续接的绝对范围使旧请求失效。同代中间确认不能覆盖更新的输入。
   没有提交渲染帧时仍要确认。
3. 失焦、暂停、换面和重绑关闭连接，已提交的编辑按队列顺序先于结束组合处理。
   键盘 Insets 只改变可用空间。底部取系统栏和键盘的较大值。
   示例页边距按窗口宽度计算。扣除安全区和页边距后，概览与任务栏按
   224 pt 和 280 pt 的首选宽度分栏，间隔 8 pt。可用宽度不足 512 pt 时上下排列。
   输入框先分配行宽，再测量换行高度。编辑可以推低后续行，不改变栏宽和分栏。
   编辑或视口变化后，把光标所在行滚动到外层可见区域一次。用户仍能手动滚走。
   光标坐标来自同一会话已接受的画面，换算到屏幕坐标时只乘一次密度。
4. 点击编辑框主动请求键盘。按返回键隐藏后，再点同一位置也可重开。
   仅收到模型更新不会主动弹键盘。输入过程中字母键用于编辑，避免触发示例快捷键。

### 设备验收

* 安装后核对 APK 摘要。启动 `UiActivity`，确认日志包含 `ImeConnection OK`。
  点随手记，在小窗口验证键盘上方能看到完整光标行。
* 调试包中按 F2，通过当前连接批量输入拼音、提交带 Emoji 的候选、按码点删除
  Emoji，再组合并结束第二个字。应收到五个连续的 `exact=true`，画面增加“中文”。
  此项验证连接与渲染链路，系统输入法的候选栏选词需要单独实测。
* 比较键盘打开、编辑、收起和重开时的随手记边界。窗口宽度不变时左右边界应一致。
  内容未换行且无需滚动时，上边界也应一致。输入长文本时检查换行和光标可见性。
* 通过返回键收起键盘并重开，确认字段会话未变。换到任务行后会话应改变。
  输入 frx 并删除末字，确认只在任务行中增加 fr。完成后键盘收起，窗口回到空闲。
* Adreno、Mali 真机分别记录上述结果。16 KiB 页模拟器是补充验证。

## A6 无障碍树和操作

Android 通过 `AccessibilityManager` 订阅当前窗口。工作线程在可见时发布
SignalHost 已接受画面的 NBAX v7 快照。每次订阅都会使旧快照失效，即使
应用空闲也会重新发布一次。隐藏、解绑或停用时释放订阅和界面上的树。
窗口失焦可以保留树。仅尺寸变化时，保留原有节点的无障碍焦点，替换快照后
使用已接受画面的祖先裁剪区域，再按密度换算并裁掉系统栏和键盘遮挡的区域。
完全被裁掉的控件不能接收触摸探索或点击。旧窗口和旧订阅的回调不再生效。

当前支持分组、标题、静态文本、按钮和单行输入框。无障碍焦点和悬停在
界面线程处理。点击按钮和聚焦输入框时，先提交未结束的 IME 批次，再按
当前订阅、输入代次和窗口许可排队。SignalHost 按原快照版本和节点身份
校验操作。只有窗口已获得焦点且编辑连接可用时才接收输入框操作。
点击输入框会对匹配的编辑会话请求键盘。操作入队后，工作线程通过
`try_ax_action` 获取执行结果。忙碌、过期和撤销的请求不补发。只有实际
执行成功且订阅仍有效的点击才从对应虚拟节点发出 `TYPE_VIEW_CLICKED`。
单纯移动焦点不会发点击事件。安全字段不向服务
提供文本和选区。日志只记录订阅状态、版本和节点数。

### 滚动、文本和选区

示例通过 `Window::new` 的 `scroll_view` 提供一个纵向视口。宿主将已接受的
滚动位置、上限与 NBAX 树一起提交，发布失败时保留上一次已确认的信息。
前进、后退、向上和向下只在相应方向还有可滚动像素时提供。操作在工作线程
核对订阅、版本与视口身份。翻页会先结束惯性，手指拖动时拒绝翻页。每次移动
可见高度的 90%，保留相邻两页的重叠部分。只有新树确认位置变化后，宿主才发
`TYPE_VIEW_SCROLLED`，位置、上限和带符号的位移均为物理像素。

可见、可用的普通输入框支持 `ACTION_SET_TEXT` 和 `ACTION_SET_SELECTION`。
替换整段文本时按原输入策略处理，空文本清空字段。选区使用 UTF-16 半开区间，
两端都要落在字素边界上。执行前先送出 IME 批次，核对发布版本、记录绑定及
当前文本。一次替换成功后，同一版本可以对原样写入的结果设置选区，但不能
依据旧文本再次替换。若提交组合串时会被过滤或截断，选区请求在修改前拒绝。
安全字段不提供这两个动作。

Android 返回的布尔值只表示动作已入队。服务应等目标虚拟节点的
`TYPE_VIEW_TEXT_CHANGED`、`TYPE_VIEW_TEXT_SELECTION_CHANGED` 或宿主的
滚动事件，再读取新状态。编辑和翻页都不发送点击回执。

### 输入法窗口与遮挡

同一次 WindowInsets 回调分别采集输入法可见性和底部占位。浮动键盘可能可见但
没有底部占位。布局和无障碍裁剪都取安全区与 IME 底部占位的较大值，避免重复
扣除导航栏。可用区域、密度和旋转均未改变时，只按顺序通知编辑器最新的
Insets，沿用渲染许可、手势和排队中的无障碍操作。切换到停靠模式后，若可用
区域缩小，先撤销旧命中并等待新帧，保留编辑会话。系统没有提供悬浮面板的
遮挡矩形时，宿主不猜测它的位置，也不保证面板不会遮住文字。

排查横屏时先看编辑焦点及虚拟节点点击回执，再看输入法窗口、应用收到的
Insets 和后续提交帧。系统记录一次显示请求完成，不能证明输入框仍有焦点，
也不能证明键盘停靠在窗口底部。

### 系统服务验收

按[开发指南](development.md)配置 JDK 21、`ANDROID_HOME` 和 Android 16
工具链，确保 `adb` 在 PATH 中。用没有同名包、没有启用无障碍服务的测试设备。
保持解锁、竖屏、默认字体，四个输入框都应可见。用自然方向为竖屏的手机，
确保三个方向都能弹出停靠式软键盘。浮动键盘不能作为底部避让的通过证据。
将 `ANDROID_SERIAL` 设为目标设备序列号，为每次验收指定新的报告路径。

```sh
python3 -B scripts/test_android_ax.py
python3 -B scripts/build_android_host.py
python3 -B scripts/android_ax.py --serial "$ANDROID_SERIAL" --output _build/android_host/ax.json
```

第一条命令在离线样例上验证判定规则。最后一条命令校验两个 APK 的签名和包名，
安装后比对设备上的 SHA-256。设备弹出安装提示时逐个确认。脚本先检查两次独立
订阅和空闲状态，再让独立测试进程通过 UiAutomation 操作前台示例。它不启用
TalkBack。竖屏完成后，脚本分别重启示例，用示例快捷键 L、V 请求 90° 和
270°，不改设备旋转设置。每轮等目标方向的初始帧提交后再执行同一套系统服务
操作。退出时卸载本次安装的包。三个方向全部通过后输出 `AX_SERVICE_OK`，报告只保留
包摘要、API、内存页大小、订阅版本和节点数、各方向键盘底部占位及结果。真机型号和 GPU
需在验收记录中另行注明，模拟器不能替代真机。

#### 追加悬浮模式和手动停靠验收

对支持竖屏停靠、横屏悬浮的输入法，在上面的验收命令中加上
`--with-floating`，并指定新的报告路径。先保留横屏悬浮模式，等脚本提示
`Switch the floating keyboard to docked now` 后，在输入法菜单中手动切换为
停靠模式，保持示例在前台。脚本等待最多 240 秒，检测同一进程、同一方向的
停靠占位和提交帧，随后从新实例执行两个方向的完整停靠验收。

两轮横屏悬浮操作单独使用 `AX_FLOATING_ACTIONS_OK`。部分输入法以弹窗呈现，
不会注册可见的 `TYPE_INPUT_METHOD` 窗口。测试进程通过 UiAutomation 读取
`dumpsys input_method` 的 `mInputShown` 和 `mIsInputViewShown` 两个标志，
不保存原始输出。每次都要确认输入法已显示、应用收到零底部占位且有后续提交帧，
并检查打开键盘前后字段位置不变、中文编辑、Emoji 选区及双向滚动。两个标志
缺失时不判通过。停靠模式仍要求 `TYPE_INPUT_METHOD` 和正占位，悬浮结果
不能抵扣停靠验收。报告额外记录 `floatingInsetsPx` 和 `transitionInsetPx`。

#### 单独排查

单独排查操作链路时，可在空白设备上手动执行以下命令。

```sh
adb install -R _build/android_host/NativeBitLifecycle.apk
adb install -R _build/android_host/NativeBitAxCheck.apk
adb shell am start -W -n dev.nativebit.lifecycle/.UiActivity
adb shell am instrument -w dev.nativebit.axcheck/.AxCheck
```

确认出现 `result=AX_SERVICE_OK` 和 `INSTRUMENTATION_CODE: -1`。用例从
计数为 0 的新实例开始，验证标题、按钮身份、一次点击、朗读和编辑焦点
分离，以及按钮和输入框各自发送的点击事件及其来源。另查 `NativeBitUi` 的 `editor session=` 和
其后同方向的视口以及该视口对应的 `ACCEPTED` 帧。要求 `imeVisible=true`，
`imeBottom` 超过安全区底部且留有可用高度。后续视口会使之前的帧证据失效。
手动检查键盘实际可见。
验收前后检查系统无障碍设置，保持原样。
应用空闲时，在没有常驻服务的设备上调用两次 `uiautomator dump`，每次
应只发布一个新版本，停用后回到空闲。不要归档含用户内容的原始树。

自动验收还会检查输入法窗口可见，在随手记中写入中文和 Emoji，选中完整的
Emoji 并拒绝拆分代理对，随后写入 180 个汉字使页面溢出，验证两次反向翻页
的事件来源和位移符号。手动运行命令时，结束后卸载本次安装的两个测试包。

还需在 Adreno 和 Mali 真机上用同一签名示例手动验证 TalkBack 朗读、
触摸探索、双击、键盘弹出、旋转、滚动及选区编辑。自动化不替代这项准入。
当前范围为单个纵向视口和普通单行编辑模型，尚未提供嵌套滚动容器的独立操作
和按粒度移动。

## 验证

按[开发指南](development.md)配置 JDK 21 和 Android 16 工具链，执行 `python3 scripts/build_android_host.py`。它会在 JVM 上运行可控时序测试，再生成单独的调试 APK。测试端用 Canvas 纯色帧验证真实 Surface 的交接，日志中的帧数属于逻辑窗口。

在一台已解锁、没有预装 `dev.nativebit.lifecycle` 的测试设备上执行以下命令。多设备时指定 ANDROID_SERIAL。

```sh
adb install _build/android_host/NativeBitLifecycle.apk
activity=dev.nativebit.lifecycle/.LifecycleActivity
adb shell am start -W -n "$activity"
adb shell input keyevent KEYCODE_S
# 在 layout_begin 之后两秒内触发同尺寸重建
adb shell input keyevent KEYCODE_R
# 新面有 ACCEPTED 之后再检查输入和关闭
adb shell input keyevent KEYCODE_SPACE
adb shell input keyevent KEYCODE_F
adb logcat -d -s NativeBitLifecycle:I
adb uninstall dev.nativebit.lifecycle
```

检查同一进程的日志。new_window 和 shutdown 各一次。旧代 retire 与 pause_ms 应在 layout_end 前，旧提交返回 RETRY。新面代号变化，窗口帧计数延续，输入检查返回 true。记录的 pause_ms 是整个暂停回调耗时，不能据此推断 Vulkan 呈现期间的撤销耗时。

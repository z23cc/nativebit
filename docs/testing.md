# 用 moon test 测自己的应用

`z23cc/nativebit/testkit` 让应用作者用 `moon test` 测应用：应用开在内存里，没有窗口，测试按屏幕阅读器看到的界面找控件、按键、输入，再读回界面。测试不看场景节点，读屏看不到的文字和角色，测试也找不到。

## 第一个测试

测试文件放在应用包里，`moon.pkg` 为测试引入 `@testkit`。视图就是平时写的 `(ui, sc, root)` 函数。

```moonbit
test "adds a todo" {
  let app = @testkit.open((ui, sc, root) => todo_view(ui, sc, root))
  app.type_into(Name("new-todo"), "Buy milk")
  app.press(Role(Button, "Add"))
  app.wait_for(Text("Buy milk"))
  assert_eq(app.count(Role(Row, "")), 1)
  app.close()
}
```

控件的测试名在构建视图时给出：`open` 的视图里写 `ui.driver.set_test_name(node, "new-todo")`，自己持有驱动的应用结构体里写 `driver.set_test_name(...)` 一样。名字属于节点本身，节点作用域销毁时条目随之消失，映射表第一次用时才建，宿主看不到它，应用不用它就不付任何代价。两个存活节点同名时，`Name` 会报 found 2。要按界面找控件，用 `Text("...")` 或 `Role(Button, "Add")`，`Role` 的标签为空表示任意标签；`Within(外层, 内层)` 在一个匹配里面找另一个。每一步都要求恰好一个匹配，找不到或找到多个就失败，失败信息会列出候选数和屏幕上的文字（截到约 2 KB）。已有宿主挂载的应用（如计数器、图片示例）用 `@testkit.App::from_driver(driver)` 接进来，步骤和读法相同。

## 步骤

| 步骤 | 做什么 |
| --- | --- |
| `press` / `press_right` | 在可见部分的中心按下并放开（右键为次按钮） |
| `hover` / `drag` / `wheel` | 移到上面、从一个匹配拖到另一个、在上面滚 `dy` 点 |
| `type_into` / `type_text` / `clear` | 按下聚焦后输入文本、向当前焦点输入、清空字段 |
| `key` | 按名字按键：`Enter`、`Tab`、`Escape`、`Backspace`、`Delete`、方向键、`Home`、`End`、`PageUp`、`PageDown`、`Space` 或单字符，可带 `shift`/`meta`/`ctrl`/`alt` |
| `focus` / `tab` | 给匹配焦点、走一个 Tab 停靠点（`shift` 反向） |
| `resize` / `set_dark` / `drop_files` | 改窗口大小、换深浅配色、向窗口投文件 |

每一步都走驱动的公开输入路径：被遮住或禁用的控件会让这一步失败。每一步之后帧会一直运行到应用安静，最多 100 帧。

读取：`texts()`、`text_of`、`value_of`、`enabled`、`checked`、`selected`、`expanded`、`focused`、`bounds`、`count`、`clipboard()`、`status_messages()`（状态节点宣布给读屏的文字）、`dialog_requests()` 与 `answer_dialog(paths)`。

## 应用写错了

副作用一直触发自己、布局停不下来，这类错误在窗口里往往看不出来。测试工具包会在出错的那次调用上停下测试，打印原因和改法：

```text
testkit: NB0101 An effect keeps triggering itself. It is stopped until something else changes what it reads.
  Cause: It writes a signal that it also reads, directly or through another effect or a memo, or it creates its own successor each time it runs.
  Fix: Derive the value with `memo` instead of writing it, read with `peek` what must not run the effect again, or write only when the value really differs.
  More: docs/faults.md#nb0101
```

下面的调用栈指到出错的那一行。全部编号见[错误码](faults.md)。

专门测错误的用例，把出错的步骤包起来。这个错误没有出现，或者出现了别的错误，测试都会失败：

```moonbit
app.expect_fault(EffectNeverEnds, () => app.press(Role(Button, "Go")))
```

## 时间

时钟是手动的，只按测试的说法走，任何机器上帧数都相同。`run_for(ms)` 以 16 毫秒一帧推进，定时器和动画按到期顺序运行；`skip(ms)` 一次跳过去再收尾。`wait_for` / `wait_gone` 边推进时钟边找，默认上限 2000 毫秒，从不用真实时间。

## 替身

文件对话框由测试包接管：应用问宿主要文件时记为 `dialog_requests()` 里的一行，测试用 `answer_dialog(["/path"])` 回答。链接和文件动作用 `@testkit.fake_links()`：把它的 `links()` 交给需要 `@links.Links` 的代码，再读 `opened()`。网络用 `@testkit.fake_http(路由)`：路由是 `(方法, 地址, 状态码, 正文)`，负状态码表示请求失败，没有路由的请求会被记下来，`assert_matched()` 会让测试为它失败。把它的 `port()` 交给需要 `@http.Port` 的代码，视图里用 `port.bind(work, sc)` 绑定（`work` 由 `@signal_work.FrameWork::install(ui.driver)` 得到），再用返回的发送函数发请求：

```moonbit
let http = @testkit.fake_http([("GET", "https://example.test/todos", 200, "[]")])
let app = @testkit.open((ui, sc, root) => todo_view(ui, sc, root, http.port()))
app.wait_for(Text("0 items"))
http.assert_matched()
```

## 工作量计数

`app.work()` 给出各机器相同的计数：已接受帧数、布局实际计算与复用的节点数、存活节点数、已暂存帧数。测试取两次读数的 `diff`，断言一次操作做了多少布局。不用毫秒做断言。

已有应用的示范在 [图片示例的测试](../examples/image_demo/app_test.mbt)，工具包自身的待办示范在 [testkit 的测试](../packages/nativebit/testkit/testkit_test.mbt)。

需要在真实浏览器里跑、比对截图或录制基线时，用 [UI 检查和回放](ui-testing.md) 的 `nativebit test-ui`；日常逻辑测试用本页的 `moon test`。

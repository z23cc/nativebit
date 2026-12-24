# 独立动画值

在已安装的 `WorkbenchExt` 上创建 `MotionValue`。一个数值可以同时驱动多个节点的绘制和变换，逐帧取样不触发响应式更新。[Turns 页](../apps/catalog/page_turns.mbt)用同一个值校正小票角度并减淡阴影。

```moonbit
if ext.motion_value(sc, 0) is Some(v) {
  v.bind(receipt, Rotate, gain=8, bias=-8) |> ignore
  v.bind(receipt, ShadowBlur, gain=-10, bias=12) |> ignore
  v.to(1, Timed(360, InOut)) |> ignore
}
```

属性值等于当前值 × `gain` + `bias`，默认系数为 1 和 0。`bind` 用于 `SpringProp` 的数值属性，颜色用 `bind_color`。同一属性只能绑定一个动画值或一个节点弹簧。节点和作用域须属于同一窗口。创建失败返回 `None`，绑定或启动失败返回 `false`，原动画继续。

- `read()` 返回当前位置和每秒速度。`stop()` 停在当前位置，`jump(x)` 立即设值，两者均清零速度。
- `to(x, Spring(config))` 接续当前速度。`to(x, Timed(ms, ease))` 从当前位置按新曲线起步，不继承速度。可选 `Linear`、`In`、`Out`、`InOut` 或 `Bezier(x1, y1, x2, y2)`，两个横坐标都在 0 到 1 之间。用 `delay_ms` 延后起步，等待时静止。
- 拖动时用 `jump`，松手后用 `coast(min=0, max=300, speed=120)` 滑行至减速停止或触边。起点必须在区间内。省略 `speed` 时沿用当前速度。

`to` 和 `coast` 可传 `done`。窗口接受终帧后报告 `Finished`，中途被替换、停止或跳转则报告 `Interrupted`。回调在下一次可见帧布局前执行一次。作用域销毁会取消回调和绑定。窗口隐藏时不请求动画帧，恢复后按经过的时间取样。开启减少动态效果后，下一帧直接到终点。

## 阶梯与帧率

`Timed(2000, Steps(6, JumpEnd))` 把两秒分成六段，每段末尾跳一次，段内速度为零。`JumpStart` 在每段开头跳，`JumpBoth` 在两端和分界点都跳，`JumpNone` 只在分界点跳。段数须为正，`JumpNone` 至少两段。关键帧和颜色插值也可用。穷举匹配 `Ease` 的代码须补上 `Steps`。

`to`、`frames` 和 `coast` 接受正整数 `max_fps`。例如 `v.to(360, Timed(2000, Linear), max_fps=12)`。两次取样间保持位置和速度，其他动画可以继续。窗口按最近的取样时间唤醒，定时和关键帧动画按原定时间收尾。省略时逐帧取样。见 [Turns 页的两根指针](../apps/catalog/page_turns.mbt)。

## 关键帧与颜色

```moonbit
if ext.motion_value(sc, 0) is Some(v) {
  v.bind_color(panel, Bg, [(0, idle, Linear), (1, alert, Out)]) |> ignore
  v.frames([(120, 1, Out), (400, 0, In)], plays=2) |> ignore
}
```

`frames` 从当前值起步。每项给出本轮开始后的毫秒数、目标值和到达它的缓动曲线。时间须为正且严格递增。可传 `delay_ms` 和 `done`。同时启动多个值即可并行，按序增加延迟即可错开。

`plays` 默认一轮，0 表示循环。设 `alternate=true` 后，每逢偶数轮沿原曲线倒放。减少动态效果时，有限次播放直接到最终值，循环回到起点并结束。

`bind_color` 的首列是动画值，至少给出两个递增的值。每段使用右端的曲线，在预乘透明度的线性颜色空间中插值，超出范围取端点颜色。支持 `Bg`、`BorderColor`、`TextColor`、`OutlineColor` 和 `ShadowColor`。可与数值属性共用动画值，见[席位已满的提示](../apps/catalog/page_feedback.mbt)。

## 布局动画

对需要移动或改变大小的行、面板调用一次 `ext.glide(node, Timed(280, InOut))`，也可传 `Spring(config)`。首次显示建立起点，此后新增节点淡入，已有节点从上一帧实际显示的位置和尺寸过渡。中途改变布局会从最近一次接受的画面接续。嵌套节点可各自设置，滚动立即生效。见[订单明细](../apps/catalog/page_disclosure.mbt)。

过渡只改变绘制。文字按最终宽度换行，随边界裁剪，点击、光标和读屏使用最终布局。窗口改变大小、开启减少动态效果或有原生视图时直接到位。虚拟列表和旋转子树跳过过渡。节点失效、跨窗口、未安装扩展、重复登记或曲线无效时返回 `false`。

## 退出

给 `show_in`、`for_each_in` 返回的根节点登记 `ext.exit(row, Timed(180, Out))`。移除时作用域立即销毁，节点不再接收输入、焦点或读屏访问。原父节点仍在时，保留最后显示的内容淡出，不重新排字。同一父节点下的唯一键在淡出期间重新出现，会从旧位置、尺寸和透明度接续，状态重新创建。

每个窗口最多同时保留 16 棵子树、共 128 个节点。超过上限、不可见或开启减少动态效果时直接移除。见[收起订单明细](../apps/catalog/page_disclosure.mbt)。

## 共享元素

在列表与详情的对应节点上都调用 `ext.glide(node, Timed(280, InOut), shared=1241UL)`。同一窗口、同一图层内，上一帧和当前帧各有一个可见节点使用相同的非零键，且节点不同，目标就从来源最后显示的位置和大小移入。仅绘制目标，文字不拉伸，中途返回会从当前画面接续。见[运单跟踪](../apps/catalog/page_disclosure.mbt)。

导航栈里被覆盖的页面不参与配对。弹窗内可以配对，不能跨窗层。来源或目标缺失、不可见或重复时，各自按普通布局动画和退出规则处理。

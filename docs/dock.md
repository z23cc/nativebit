# Dock and SplitView

The `z23cc/nativebit/dock` package provides a controlled two-pane `split_view`
and a `dock_view` for nested splits and tab groups. The package uses NativeBit
elements and pointer capture and builds without a native host library. The
example uses the macOS host.

## Run the macOS demo

From the repository root on macOS:

```sh
bash scripts/build_macos_host.sh
moon run examples/dock_demo --target native
```

The demo has three tab groups and both split orientations. Drag either divider
grip to resize. Drag a tab between tabs in the same group or into another group.
Dropping on the content area appends to that group. The destination strip marks
the insertion position. Escape cancels a drag. Releasing a tab outside a group
leaves its position unchanged.

Tab into a tab strip and use the arrow keys to change its selection. The arrow
buttons below a pane move its active tab one position left or right or append
it to the previous or next group in layout order. These buttons support
keyboard and accessibility activation. A focused splitter grip supports the
arrows along its axis, Home and End for its limits, and Return to make the panes
equal. The named minus and plus buttons on each divider resize in steps of five
percentage points. Enable NBAX v3 or later in the host for TabList, Tab and
TabPanel accessibility roles.

In the window toolbar, **Save layout** captures a JSON snapshot for the
current session and enables **Restore layout**. Move a tab or resize a pane,
then restore the saved layout.

To render the initial frame with no interactive window, use a fresh PNG path:

```sh
moon run examples/dock_demo --target native -- --nb-snapshot /tmp/nativebit-dock.png
```

## Integrate the controls

Construct a `DockLayout` with a tree of `DockNode::Split` and
`DockNode::Tabs` nodes. A horizontal split puts its first child on the left.
A vertical split puts its first child above the second. Supply stable,
nonempty IDs. Split and group IDs share one namespace. Tab IDs are globally
unique within a layout and use their own namespace. A tab group with tabs must
name one of them as active. An empty group has no active tab and remains a
drop target.

Store `DockState::new(layout)` in your app state. Lift the events produced by
`dock_view` into your app messages and pass them to `DockState::update`.
The view takes callbacks for tab labels and content, both keyed by tab ID,
and optionally a callback for group names. Give each dock instance its own
stable, nonzero element key. Supply the dock's actual untransformed rectangle
in logical window points, including its origin relative to the window.
For a window-filling dock, use the viewport pixel dimensions divided by
scale and account for any chrome above or beside it.
`DockState::content_bounds` returns an active tab's exact content rectangle
inside that dock. It returns `None` for inactive or missing tabs.

For a standalone pair of panes, pass the children, orientation, ratio and
bounds to `split_view` and keep the ratio in app state. The view calls the
supplied callback with the proposed ratio on keyboard, button and pointer
input. Split ratios range from 0.1 to 0.9. Reserve room for the controls and
content in each pane. Very narrow tab strips divide the available width
among tabs and clip long labels visually while keeping their full AX names.

The dock supports moving tabs among existing groups. The app supplies the
tree topology and content. To add or remove groups, construct a new layout
and initialize a fresh `DockState`.

## Persist the layout

`DockState::layout()` returns the persistent model.
`DockLayout::to_json()` emits a version-1 object with `version` and `root`.
A split node contains `kind: "split"`, `id`, `axis` (`"horizontal"` or
`"vertical"`), `ratio`, `first` and `second`. A group contains
`kind: "tabs"`, `id`, ordered `tabs` and `active` (a tab ID or null).
`DockLayout::from_json` validates node shape, IDs, active tabs and ratios.
Both construction and decoding accept at most 32 node levels including the
root. After restoring, call `DockState::new` with the decoded layout. The app
owns file I/O and resolves saved tab IDs to live content.

The pure model also supports selecting a tab, resizing a split and moving a
tab directly. `move_tab` takes a destination index after removing the
source tab. The moved tab becomes active in its destination. If the active
tab leaves its source group, its successor becomes active, or its predecessor
when it had no successor. Model operations return new layouts and leave the
original layout available to the caller.

## Verify

```sh
moon check dock --deny-warn --target all
moon test dock --deny-warn --target all
bash scripts/build_macos_host.sh
moon build examples/dock_demo --deny-warn --target native
```

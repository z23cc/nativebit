# Dock and SplitView

The `z23cc/nativebit/dock` package provides a controlled two-pane `split_view`
and a `dock_view` for nested splits and tab groups. The package uses NativeBit
elements and pointer capture and builds without a native host library.

## Choose a package

Use `z23cc/nativebit/dock/layout` for layout validation, transitions and JSON
persistence without a view runtime. Both frontends re-export its types.
With MoonBit 1.0.0-rc2, type re-exports require qualified constructors such
as `@dock.DockNode::Split`, `@dock.DockNode::Tabs` and
`@dock.SplitAxis::Horizontal`. Match errors with
`@dock.DockError::UnknownTab(_)`. Short forms such as `@dock.Split`
are only available from the defining package.

For Signal apps, import `z23cc/nativebit/dock/signal` with a distinct alias
such as `@dock_ui`. Pass a Signal holding `@dock_ui.DockState::new(layout)`,
a bounds reader and a tab label function to `@dock_ui.dock_view` after
the UI, scope, parent and key. Its content callback receives the active
tab's scope, panel and ID. Append content to the panel using that scope.
Reordering tabs preserves the content while the active ID stays the same.
The standalone `@dock_ui.split_view` returns handles for the two panes.

## Integrate the element controls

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
```

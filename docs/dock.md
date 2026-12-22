# Dock and SplitView

The Signal dock supports nested splits, resizable panes and tab groups.

## Choose a package

Use `z23cc/nativebit/dock/layout` for layout validation, transitions and JSON
persistence without a view runtime. The Signal package re-exports its types.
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

See [Studio](../apps/studio/) for a working dock and workspace persistence.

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
moon check packages/nativebit/dock/layout packages/nativebit/dock/signal --deny-warn --target all
moon test packages/nativebit/dock/layout packages/nativebit/dock/signal --deny-warn --target all
```

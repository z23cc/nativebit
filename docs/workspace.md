# Workspace snapshots

The portable `z23cc/nativebit/workspace` package combines a validated Dock layout
with a window's logical content width and height. A version 1 snapshot records Dock
split IDs and ratios, group IDs, ordered tab IDs and active selections. Each
dimension must be an integer from 1 to 16,384 points.

Use stable, application-assigned tab IDs. The current app reconstructs labels and
content from those IDs. A snapshot contains layout metadata and window dimensions.
The macOS host chooses the window origin.

For live extensions, install the initial contributions before calling
`host.bind_dock(state)` once on the window's graph. The host supplies the
complete list of available tabs. Each subsequent registration change applies
`DockLayout::reconcile_panels` to the current layout, preserving moves since
the last save. New IDs enter the first group. Removing the last tab leaves
an empty group. This uses the same rules as snapshot restore and does not
change the version 1 file format.

At startup, build a default snapshot containing every currently registered tab ID
in its default group. Restore removes IDs that are unavailable in the current app
and preserves saved splits, groups and surviving tab order. If a group's active tab
is gone, the first remaining tab becomes active. Newly registered tabs are appended
to the first saved group, in the order they appear in the default layout. An empty
first group selects the first newly added tab. Groups with zero tabs remain
valid docking targets.

## macOS store

Construct `@workspace_store.WorkspaceStore` with the absolute path to a file in
an application-owned directory. Create the directory before saving. Use one file
per workspace. The adapter bounds UTF-8 snapshots to 1 MiB. It syncs a temporary
file in the same directory and renames it over the destination. A successful
rename replaces the complete snapshot. Concurrent saves use the last successful
rename.

`store.load()` returns `None` for a missing file and raises a typed error for
read, size, encoding or validation failures. `store.restore(defaults)` reports
`Restored(snapshot)` or `Defaults(defaults, error)`, where `error` is optional.
Restore leaves the saved file available for inspection. Save only after the app
has captured the layout and dimensions it wants to keep.

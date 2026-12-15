# Workspace snapshots

The portable `z23cc/nativebit/workspace` package combines a validated Dock layout
with a window's logical content width and height. A version 1 snapshot records Dock
split IDs and ratios, group IDs, ordered tab IDs and active selections. Each
dimension must be an integer from 1 to 16,384 points.

Use stable, application-assigned tab IDs. The current app reconstructs labels and
content from those IDs. A snapshot contains layout metadata and window dimensions.
The macOS host chooses the window origin.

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

## Run the workspace demo

```sh
bash scripts/build_macos_host.sh
demo_dir="$(mktemp -d)"
moon run --target native examples/workspace_demo -- --workspace "$demo_dir/workspace.json"
```

Move a tab, resize the split or the window, and click **Save workspace** in the window toolbar. Close the
window and run the same command again to restore the saved layout and dimensions.

For a noninteractive native smoke check, run the following with a disposable path.
The check saves a modified layout and reloads it from disk.

```sh
moon run --target native examples/workspace_demo -- --workspace "$demo_dir/smoke.json" --smoke
```

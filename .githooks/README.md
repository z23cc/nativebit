# NativeBit pre-commit hook

The optional [pre-commit hook](pre-commit) runs this command from the checkout root.

```sh
moon check --deny-warn --fmt nativebit.mbt cmd/main engine element
```

It checks the listed paths in the working tree and stops the commit if the
command fails. For `base/`, application templates, desktop hosts and the Web,
use the [project test commands](../README.mbt.md#commands). The hook covers only the four paths above. Run `python3 -B scripts/nativebit.py release-check` separately for the [Web preview](../README.mbt.md#browser-preview). The [SDK checks](../README.mbt.md#local-source-sdk) cover packaging and locked builds.

## Enable it for this checkout

Check your existing hooks path first. Setting a new path replaces the local
setting for all Git hooks in this checkout.

```sh
git config --show-origin --get core.hooksPath
chmod +x .githooks/pre-commit
git config --local core.hooksPath .githooks
```

Run `./.githooks/pre-commit` to check it without creating a commit. To undo
the change, restore the previous local value or run
`git config --local --unset core.hooksPath` if there was none.

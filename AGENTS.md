# Project Agents.md Guide

This is a [MoonBit](https://docs.moonbitlang.com) project.

You can browse and install extra skills here:
<https://github.com/moonbitlang/skills>

## Project Structure

- MoonBit packages are organized per directory; each directory contains a
  `moon.pkg` file listing its dependencies. Each package has its files and
  blackbox test files (ending in `_test.mbt`) and whitebox test files (ending in
  `_wbtest.mbt`).

- In the toplevel directory, there is a `moon.mod` file listing module
  metadata. The root SDK module uses `source = "packages/nativebit"`.
  [Workspace layout](docs/architecture/workspace.md) explains the seven
  modules in `moon.work`. Run workspace commands from the repository root.
  After changing module boundaries, run `python3 -B scripts/check_package_boundaries.py`.

- The [documentation index](docs/README.md) covers the SDK, standalone
  templates, workbench and platform probes. `README.mbt.md` is the module
  readme and `README.md` links to it in the checkout.

- The [test commands](docs/development.md#commands) separate shared packages from
  host-specific suites. Both desktop hosts target `native` and require their
  own platform libraries when linking.

- The [SDK snapshot guide](docs/phase7.md#74-开发命令与-sdk-快照) describes
  `doctor`, `pin` and `--locked`. Packaged documentation is part of the SDK
  manifest. The [Web preview check](docs/development.md#browser-preview) runs from
  a source checkout.

## Coding convention

- MoonBit code is organized in block style, each block is separated by `///|`,
  the order of each block is irrelevant. In some refactorings, you can process
  block by block independently.

- Try to keep deprecated blocks in file called `deprecated.mbt` in each
  directory.

## Tooling

- `moon fmt` is used to format your code properly.

- `moon ide` provides project navigation helpers like `peek-def`, `outline`, and
  `find-references`. See $moonbit-agent-guide for details.

- `moon info` is used to update the generated interface of the package, each
  package has a generated interface file `.mbti`, it is a brief formal
  description of the package. If nothing in `.mbti` changes, this means your
  change does not bring the visible changes to the external package users, it is
  typically a safe refactoring.

- In the last step, run `moon info && moon fmt` to update the interface and
  format the code. Check the diffs of `.mbti` file to see if the changes are
  expected.

- Run `moon test` to check tests pass. MoonBit supports snapshot testing; when
  changes affect outputs, run `moon test --update` to refresh snapshots.

- Prefer `assert_eq` or `assert_true(pattern is Pattern(...))` for results that
  are stable or very unlikely to change. For snapshot tests that record
  structured debugging output, derive `Debug` and use `debug_inspect`, rather
  than deriving `Show` for debugging. For solid, well-defined results (e.g.
  scientific computations), prefer assertion tests. You can use
  `moon coverage analyze > uncovered.log` to see which parts of your code are
  not covered by tests.

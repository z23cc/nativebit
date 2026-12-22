#!/usr/bin/env bash
# Fetches the pinned QuickJS-NG release, builds `libnb_qjs.a` (trimmed engine
# + the hardened glue in `native/`) and compiles the TSX fixture with
# `tools/nb-tsx`.
#
# Nothing from upstream enters the repository: the tarball, its sources, the
# archive and the fixture output all live under `_build/quickjs/`, which is
# gitignored. Re-running is cheap: the download and the unpack are cached and
# verified again on every run.
#
# Outputs (under <repo>/_build/quickjs/):
#   libnb_qjs.a                  QuickJS-NG core + `native/nb_qjs.c`
#   fixture/app.bundle.js        nb-tsx output of `fixtures/TaskDeskSlice.tsx`
#   fixture/row_templates.ir.json
#
# Only executables and the native tests of `packages/runtime/quickjs` link the
# archive. No zero-JS artifact imports this package
# (`scripts/check_js_runtime_isolation.py`).
set -euo pipefail

QJS_TAG="v0.18.0"
QJS_COMMIT="d7215b0ad3fc2c562e8317fd9bca058fd4863804"
QJS_SHA256="28bcd89aa3683fd2a946537e5ce3f11cc46b5cbf3383c7561aaef3df5ff9f1dd"
# Verbatim from the pinned tag's `CMakeLists.txt` (`qjs_sources`). The CLIs,
# the REPL and the OS/std modules are never compiled.
QJS_SOURCES=(dtoa.c libregexp.c libunicode.c quickjs.c)
# The fixture is compiled against the same digest the tests configure.
FIXTURE_SHA256="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
OUT="${ROOT}/_build/quickjs"
SRC="${OUT}/src/quickjs-${QJS_TAG#v}"
TARBALL="${OUT}/quickjs-ng-${QJS_TAG}.tar.gz"

mkdir -p "${OUT}"

if [[ ! -f "${TARBALL}" ]]; then
  curl -sSL --fail --max-time 300 \
    -o "${TARBALL}.part" \
    "https://github.com/quickjs-ng/quickjs/archive/refs/tags/${QJS_TAG}.tar.gz"
  mv "${TARBALL}.part" "${TARBALL}"
fi

echo "${QJS_SHA256}  ${TARBALL}" | shasum -a 256 -c - >/dev/null
echo "quickjs-ng ${QJS_TAG} (${QJS_COMMIT}) sha256 verified"

if [[ ! -f "${SRC}/quickjs.h" ]]; then
  rm -rf "${SRC}"
  mkdir -p "${OUT}/src"
  tar -xzf "${TARBALL}" -C "${OUT}/src"
fi

# Upstream only builds `-Werror` clean under its own warning suppressions
# (`CMakeLists.txt`); the glue stays at `-Wall -Wextra -Werror`.
# -ffunction-sections/-fdata-sections let an executable's `-Wl,-dead_strip`
# keep only the reachable engine.
QJS_FLAGS=(-O2 -DNDEBUG -D_GNU_SOURCE -funsigned-char
           -ffunction-sections -fdata-sections
           -Wall -Wextra -Wno-implicit-fallthrough -Wno-sign-compare
           -Wno-missing-field-initializers -Wno-unused-parameter
           -Wno-unused-but-set-variable -Wno-unused-result -Wno-array-bounds)
GLUE_FLAGS=(-O2 -DNDEBUG -ffunction-sections -fdata-sections -Wall -Wextra -Werror)

OBJS=()
for src in "${QJS_SOURCES[@]}"; do
  obj="${OUT}/$(basename "${src}" .c).o"
  if [[ ! -f "${obj}" || "${SRC}/${src}" -nt "${obj}" ]]; then
    (cd "${SRC}" && /usr/bin/clang "${QJS_FLAGS[@]}" -I. -c "${src}" -o "${obj}")
  fi
  OBJS+=("${obj}")
done

MOON_INCLUDE="${MOON_HOME:-${HOME}/.moon}/include"
test -f "${MOON_INCLUDE}/moonbit.h" || { echo "moonbit.h not found under ${MOON_INCLUDE}" >&2; exit 1; }

/usr/bin/clang "${GLUE_FLAGS[@]}" -I"${SRC}" -I"${MOON_INCLUDE}" \
  -c "${SCRIPT_DIR}/native/nb_qjs.c" -o "${OUT}/nb_qjs.o"
OBJS+=("${OUT}/nb_qjs.o")

rm -f "${OUT}/libnb_qjs.a"
/usr/bin/libtool -static -D -o "${OUT}/libnb_qjs.a" "${OBJS[@]}"
printf 'built %d B  %s\n' "$(stat -f '%z' "${OUT}/libnb_qjs.a")" "${OUT}/libnb_qjs.a"
# moon does not track the archive as a link input: drop this package's linked
# test executables so the next `moon test` relinks against the new archive.
find "${ROOT}/_build" -path '*/test/z23cc/nativebit_runtime/quickjs/*' -name '*.exe' -prune -exec rm -rf {} +

if [[ "${1:-}" == "--no-fixture" ]]; then
  exit 0
fi

# The fixture project mirrors `tools/nb-tsx/verify.ts`: the unchanged TSX,
# the contract types and the module augmentation, type-checked by Bun first.
FIX_SRC="${OUT}/fixture_src"
FIX_OUT="${OUT}/fixture"
NB_TSX="${ROOT}/tools/nb-tsx"
rm -rf "${FIX_SRC}" "${FIX_OUT}"
mkdir -p "${FIX_SRC}"
cp "${SCRIPT_DIR}/fixtures/TaskDeskSlice.tsx" "${FIX_SRC}/"
cp "${NB_TSX}/runtime.d.ts" "${FIX_SRC}/runtime.d.ts"
cp "${NB_TSX}/fixtures/taskdesk.contract.ts" "${FIX_SRC}/contract.ts"
cat > "${FIX_SRC}/augment.d.ts" <<'EOF'
import type { Operations as Generated } from "./contract";
declare module "@nativebit/tsx" { interface Operations extends Generated {} }
EOF
cat > "${FIX_SRC}/tsconfig.json" <<'EOF'
{"compilerOptions":{"strict":true,"exactOptionalPropertyTypes":true,"noEmit":true,"types":[],
"lib":["ES2023"],"target":"ES2023","module":"ESNext","moduleResolution":"bundler",
"jsx":"react-jsx","jsxImportSource":"@nativebit/tsx"},"include":["*.ts","*.tsx"]}
EOF
bun run "${NB_TSX}/cli.ts" "${FIX_SRC}/TaskDeskSlice.tsx" -p "${FIX_SRC}/tsconfig.json" \
  --out-dir "${FIX_OUT}" --ir "${NB_TSX}/fixtures/taskdesk.ir.json" \
  --export TaskDeskSlice --contract-sha256 "${FIXTURE_SHA256}"
for f in app.bundle.js row_templates.ir.json; do
  printf 'fixture %d B  %s\n' "$(stat -f '%z' "${FIX_OUT}/${f}")" "${FIX_OUT}/${f}"
done

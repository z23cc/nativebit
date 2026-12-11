#!/usr/bin/env bash
# Reproducible macOS .app bundle packaging pipeline for NativeBit (`docs/phase3-spec.md` §2.2.3).
# Frozen order:
#   1. Build -fobjc-arc -Wall -Wextra -Werror -O2 static lib & release stripped MoonBit binary
#      (or merge real arm64+x86_64 binaries via lipo when --universal is supplied).
#   2. Copy binary into NativeBit.app/Contents/MacOS/NativeBit and run `/usr/bin/strip -S`
#      to strip embedded absolute build paths from libruntime.a(runtime-backtrace.o).
#   3. Write deterministic Info.plist, copy committed assets/NativeBit.icns, normalize modes & mtimes.
#   4. Sign with `codesign --force --sign - --timestamp=none`, then verify `codesign --verify --strict`,
#      `plutil -lint`, and `otool -L` (system libraries/frameworks only).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

OUT_DIR="${REPO_ROOT}/_build/dist"
APP_NAME="NativeBit"
BUNDLE_ID="cc.z23.nativebit"
APP_VERSION="0.3.2"
MIN_MACOS="14.0"
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-}"
PREBUILT_BIN=""
UNIVERSAL_PAIR=""
VERIFY_REPRODUCIBLE=0

usage() {
  cat <<EOF
Usage: $0 [options]
  --out-dir <dir>              Output directory for ${APP_NAME}.app (default: _build/dist)
  --source-date-epoch <epoch>  Deterministic Unix timestamp for mtimes (default: git HEAD commit time)
  --bin <path>                 Use prebuilt native binary instead of building workbench
  --universal <arm64>:<x86_64> Merge real arm64 and x86_64 binaries via /usr/bin/lipo
  --verify-reproducible        Build in two distinct absolute roots and verify byte-for-byte equality
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out-dir) OUT_DIR="$2"; shift 2 ;;
    --source-date-epoch) SOURCE_DATE_EPOCH="$2"; shift 2 ;;
    --bin) PREBUILT_BIN="$2"; shift 2 ;;
    --universal) UNIVERSAL_PAIR="$2"; shift 2 ;;
    --verify-reproducible) VERIFY_REPRODUCIBLE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ "${VERIFY_REPRODUCIBLE}" -eq 1 && ( -n "${UNIVERSAL_PAIR}" || -n "${PREBUILT_BIN}" ) ]]; then
  echo "FAIL: --verify-reproducible must build from source in two independent directories (cannot combine with --bin or --universal)" >&2
  exit 2
fi

if [[ -z "${SOURCE_DATE_EPOCH}" ]]; then
  SOURCE_DATE_EPOCH="$(git -C "${REPO_ROOT}" log -1 --format=%ct 2>/dev/null || echo 1700000000)"
fi

normalize_tree_mtimes() {
  local target="$1"
  local epoch="$2"
  python3 - "$target" "$epoch" <<'PY'
import os, sys
root = sys.argv[1]
epoch = int(sys.argv[2])
for dirpath, dirnames, filenames in os.walk(root, topdown=False):
    for fn in filenames:
        p = os.path.join(dirpath, fn)
        os.utime(p, (epoch, epoch))
    os.utime(dirpath, (epoch, epoch))
PY
}

build_native_in_root() {
  local root="$1"
  (
    cd "$root"
    export MACOSX_DEPLOYMENT_TARGET="${MIN_MACOS}"
    rm -rf _build/native/release
    mkdir -p _build/macos
    local flags=(-fobjc-arc -Wall -Wextra -Werror -O2 "-mmacosx-version-min=${MIN_MACOS}")
    /usr/bin/clang "${flags[@]}" -c platform/macos/native/nb_host_macos.m -o _build/macos/nb_host_macos.o
    /usr/bin/clang "${flags[@]}" -c platform/macos/native/nb_text_atlas.m -o _build/macos/nb_text_atlas.o
    /usr/bin/clang "${flags[@]}" -c platform/macos/native/nb_metal_renderer.m -o _build/macos/nb_metal_renderer.o
    /usr/bin/clang "${flags[@]}" -c platform/macos/native/nb_window_macos.m -o _build/macos/nb_window_macos.o
    rm -f _build/macos/libnb_host_macos.a
    /usr/bin/libtool -static -D -o _build/macos/libnb_host_macos.a \
      _build/macos/nb_host_macos.o \
      _build/macos/nb_text_atlas.o \
      _build/macos/nb_metal_renderer.o \
      _build/macos/nb_window_macos.o
    moon build --target native --release --strip examples/workbench >/dev/null
  )
}

verify_app_bundle() {
  local app_path="$1"
  local exe_path="${app_path}/Contents/MacOS/${APP_NAME}"
  local plist_path="${app_path}/Contents/Info.plist"

  /usr/bin/plutil -lint "${plist_path}" >/dev/null
  /usr/bin/codesign --verify --deep --strict "${app_path}"

  # Inspect EVERY architecture slice independently (handles both thin and universal fat Mach-O):
  # 1) Every dynamic library dependency MUST be a macOS system library or framework.
  # 2) Every slice's LC_BUILD_VERSION minos MUST be <= LSMinimumSystemVersion (MIN_MACOS).
  local archs
  archs="$(/usr/bin/lipo -archs "${exe_path}")"
  if [[ -z "${archs}" ]]; then
    echo "FAIL: could not determine Mach-O architectures for ${exe_path}" >&2
    exit 1
  fi
  for arch in ${archs}; do
    local bad_deps
    bad_deps="$(/usr/bin/otool -arch "${arch}" -L "${exe_path}" | tail -n +2 | awk '{print $1}' | grep -vE '^(/System/Library/|/usr/lib/)' || true)"
    if [[ -n "${bad_deps}" ]]; then
      echo "FAIL: non-system dynamic library dependencies detected in slice ${arch}:" >&2
      echo "${bad_deps}" >&2
      exit 1
    fi
    local vtool_out
    vtool_out="$(/usr/bin/vtool -arch "${arch}" -show-build "${exe_path}")"
    python3 - "${arch}" "${MIN_MACOS}" "${vtool_out}" <<'PY'
import re, sys
arch, want_s, out = sys.argv[1], sys.argv[2], sys.argv[3]
m = re.search(r"^\s*minos\s+(\d+(?:\.\d+)*)\s*$", out, re.MULTILINE)
if not m:
    sys.exit(f"FAIL: missing LC_BUILD_VERSION minos in slice {arch}")
def parse_ver(s):
    parts = [int(x) for x in s.split(".")]
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts[:3])
got = parse_ver(m.group(1))
want = parse_ver(want_s)
if got > want:
    sys.exit(f"FAIL: slice {arch} minos {m.group(1)} exceeds Info.plist LSMinimumSystemVersion {want_s}")
PY
  done
}

package_single() {
  local src_root="$1"
  local out_dir="$2"
  local bin_src="$3"
  local app_path="${out_dir}/${APP_NAME}.app"
  local contents="${app_path}/Contents"
  local macos_dir="${contents}/MacOS"
  local res_dir="${contents}/Resources"
  local exe_dst="${macos_dir}/${APP_NAME}"
  local icns_src="${src_root}/assets/NativeBit.icns"

  if [[ ! -f "${icns_src}" ]]; then
    echo "FAIL: missing committed icon asset: ${icns_src}" >&2
    exit 1
  fi

  rm -rf "${app_path}"
  mkdir -p "${macos_dir}" "${res_dir}"

  if [[ -n "${UNIVERSAL_PAIR}" ]]; then
    local arm_bin="${UNIVERSAL_PAIR%%:*}"
    local x64_bin="${UNIVERSAL_PAIR#*:}"
    if [[ ! -f "${arm_bin}" || ! -f "${x64_bin}" ]]; then
      echo "FAIL: --universal requires existing <arm64>:<x86_64> binaries" >&2
      exit 1
    fi
    local arm_arch x64_arch
    arm_arch="$(/usr/bin/lipo -archs "${arm_bin}")"
    x64_arch="$(/usr/bin/lipo -archs "${x64_bin}")"
    if [[ "${arm_arch}" != "arm64" || "${x64_arch}" != "x86_64" ]]; then
      echo "FAIL: --universal expects thin arm64 and x86_64 slices (got '${arm_arch}' and '${x64_arch}')" >&2
      exit 1
    fi
    /usr/bin/lipo -create -output "${exe_dst}" "${arm_bin}" "${x64_bin}"
  else
    cp "${bin_src}" "${exe_dst}"
  fi

  # Strip debug/local symbol paths (including libruntime.a absolute build paths) BEFORE signing.
  /usr/bin/strip -S "${exe_dst}"

  # Recompute LC_UUID deterministically from post-strip Mach-O content (excluding LC_CODE_SIGNATURE)
  # so arbitrary build roots produce an identical valid RFC 4122 UUID and signed binary.
  python3 - "${exe_dst}" <<'PY'
import hashlib, struct, sys

path = sys.argv[1]
buf = bytearray(open(path, "rb").read())

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
LC_UUID = 0x1B
LC_CODE_SIGNATURE = 0x1D

def normalize_slice(offset, size):
    magic = struct.unpack_from("<I", buf, offset)[0]
    if magic != MH_MAGIC_64:
        raise RuntimeError(f"Unsupported Mach-O magic 0x{magic:x} at offset {offset}")
    ncmds = struct.unpack_from("<I", buf, offset + 16)[0]
    cmd_off = offset + 32
    uuid_pos = None
    sig_range = None
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", buf, cmd_off)
        if cmd == LC_UUID and cmdsize >= 24:
            uuid_pos = cmd_off + 8
        elif cmd == LC_CODE_SIGNATURE and cmdsize >= 16:
            dataoff, datasize = struct.unpack_from("<II", buf, cmd_off + 8)
            sig_range = (offset + dataoff, offset + dataoff + datasize)
        cmd_off += cmdsize
    if uuid_pos is None:
        return
    # Zero UUID bytes and hash slice content excluding LC_CODE_SIGNATURE payload
    buf[uuid_pos:uuid_pos + 16] = b"\x00" * 16
    h = hashlib.sha256()
    end = offset + size
    if sig_range is not None and offset <= sig_range[0] <= sig_range[1] <= end:
        h.update(buf[offset:sig_range[0]])
        h.update(buf[sig_range[1]:end])
    else:
        h.update(buf[offset:end])
    digest = bytearray(h.digest()[:16])
    digest[6] = (digest[6] & 0x0F) | 0x50  # RFC 4122 version 5
    digest[8] = (digest[8] & 0x3F) | 0x80  # RFC 4122 variant
    buf[uuid_pos:uuid_pos + 16] = digest

top_be = struct.unpack_from(">I", buf, 0)[0]
if top_be == FAT_MAGIC:
    nfat = struct.unpack_from(">I", buf, 4)[0]
    for i in range(nfat):
        _, _, off, sz, _ = struct.unpack_from(">IIIII", buf, 8 + i * 20)
        normalize_slice(off, sz)
else:
    normalize_slice(0, len(buf))

with open(path, "wb") as f:
    f.write(buf)
PY

  cat > "${contents}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>${APP_NAME}</string>
  <key>CFBundleIconFile</key>
  <string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${APP_VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>${MIN_MACOS}</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

  cp "${icns_src}" "${res_dir}/${APP_NAME}.icns"

  # Normalize POSIX permissions & timestamps deterministically.
  chmod 0755 "${app_path}" "${contents}" "${macos_dir}" "${res_dir}" "${exe_dst}"
  chmod 0644 "${contents}/Info.plist" "${res_dir}/${APP_NAME}.icns"
  normalize_tree_mtimes "${app_path}" "${SOURCE_DATE_EPOCH}"

  # Ad-hoc signature with deterministic identifier and no network timestamp.
  /usr/bin/codesign --force --sign - --timestamp=none --identifier "${BUNDLE_ID}" "${app_path}" 2>/dev/null
  normalize_tree_mtimes "${app_path}" "${SOURCE_DATE_EPOCH}"

  verify_app_bundle "${app_path}"
}

emit_manifest() {
  local app_path="$1"
  python3 - "$app_path" <<'PY'
import hashlib, os, stat, sys
root = sys.argv[1]
rows = []
for dirpath, dirnames, filenames in os.walk(root):
    dirnames.sort()
    filenames.sort()
    rel_dir = os.path.relpath(dirpath, root)
    dmode = stat.S_IMODE(os.lstat(dirpath).st_mode)
    rows.append(f"D {dmode:04o} {rel_dir}")
    for fn in filenames:
        p = os.path.join(dirpath, fn)
        rel = os.path.relpath(p, root)
        st = os.lstat(p)
        mode = stat.S_IMODE(st.st_mode)
        h = hashlib.sha256(open(p, "rb").read()).hexdigest()
        rows.append(f"F {mode:04o} {st.st_size} {h} {rel}")
print("\n".join(rows))
PY
}

if [[ "${VERIFY_REPRODUCIBLE}" -eq 1 ]]; then
  TMP_PARENT="$(mktemp -d /tmp/nb-repro-XXXXXX)"
  trap 'rm -rf "${TMP_PARENT}"' EXIT
  ROOT_A="${TMP_PARENT}/dir_alpha_short"
  ROOT_B="${TMP_PARENT}/directory_beta_longer_absolute_path"
  OUT_A="${TMP_PARENT}/out_a"
  OUT_B="${TMP_PARENT}/out_b"
  mkdir -p "${ROOT_A}" "${ROOT_B}" "${OUT_A}" "${OUT_B}"

  # Copy tracked + working-tree source cleanly (excluding _build and .git) into two distinct absolute paths.
  rsync -a --exclude='.git' --exclude='_build' "${REPO_ROOT}/" "${ROOT_A}/"
  rsync -a --exclude='.git' --exclude='_build' "${REPO_ROOT}/" "${ROOT_B}/"

  build_native_in_root "${ROOT_A}"
  build_native_in_root "${ROOT_B}"

  package_single "${ROOT_A}" "${OUT_A}" "${ROOT_A}/_build/native/release/build/examples/workbench/workbench.exe"
  package_single "${ROOT_B}" "${OUT_B}" "${ROOT_B}/_build/native/release/build/examples/workbench/workbench.exe"

  MAN_A="${TMP_PARENT}/manifest_a.txt"
  MAN_B="${TMP_PARENT}/manifest_b.txt"
  emit_manifest "${OUT_A}/${APP_NAME}.app" > "${MAN_A}"
  emit_manifest "${OUT_B}/${APP_NAME}.app" > "${MAN_B}"

  if ! diff -u "${MAN_A}" "${MAN_B}"; then
    echo "FAIL: NativeBit.app manifests differ across two absolute build directories!" >&2
    exit 1
  fi
  echo "REPRODUCIBLE_APP_PASS (epoch=${SOURCE_DATE_EPOCH}):"
  cat "${MAN_A}"
  exit 0
fi

BIN_TO_USE="${PREBUILT_BIN}"
if [[ -z "${BIN_TO_USE}" && -z "${UNIVERSAL_PAIR}" ]]; then
  build_native_in_root "${REPO_ROOT}"
  BIN_TO_USE="${REPO_ROOT}/_build/native/release/build/examples/workbench/workbench.exe"
fi

mkdir -p "${OUT_DIR}"
package_single "${REPO_ROOT}" "${OUT_DIR}" "${BIN_TO_USE}"
echo "PACKAGED_APP_PASS: ${OUT_DIR}/${APP_NAME}.app"
emit_manifest "${OUT_DIR}/${APP_NAME}.app"

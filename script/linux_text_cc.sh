#!/bin/sh
# Compile Linux text FFI files with distro pkg-config discovery.
# Required by f4ah6o/gpui@0.10.9 native stubs (`script/linux_text_cc.sh`).
set -u
set -f

compiler=${GPUI_LINUX_TEXT_CC-${CC-cc}}
discovery=${PKG_CONFIG-pkg-config}

if [ -z "$compiler" ]; then
  printf '%s\n' "GPUI_LINUX_TEXT_CC must name a compiler" >&2
  exit 2
fi

if [ "$(uname -s)" = "Darwin" ]; then
  script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
  stub_src="$script_dir/darwin_linux_gpui_stubs.c"
  stub_macro=""
  for arg in "$@"; do
    case "$arg" in
      */x11/backend.c) stub_macro="-DGPUI_DARWIN_STUB_X11" ;;
      */headless_egl/backend.c) stub_macro="-DGPUI_DARWIN_STUB_HEADLESS_EGL" ;;
      */platform/linux_text/linux_text.c) stub_macro="-DGPUI_DARWIN_STUB_LINUX_TEXT" ;;
    esac
  done
  if [ -n "$stub_macro" ]; then
    set -- "$stub_macro" "$@"
    # Replace the Linux C source path with the Darwin stub source path.
    for arg in "$@"; do
      case "$arg" in
        */x11/backend.c|*/headless_egl/backend.c|*/platform/linux_text/linux_text.c)
          set -- "$@" "$stub_src"
          ;;
        *)
          set -- "$@" "$arg"
          ;;
      esac
      shift
    done
  fi
  if [ -f "$compiler" ]; then
    exec "$compiler" "$@"
  else
    exec $compiler "$@"
  fi
fi

discovery_missing() {
  printf '%s\n' "Linux text measurement requires pkg-config metadata for pangoft2 and fontconfig. Install the development packages first." >&2
  exit 2
}

if [ -z "$discovery" ]; then
  discovery_missing
fi

command_exists() {
  if [ -f "$1" ]; then
    return 0
  fi
  command -v "${1%% *}" >/dev/null 2>&1
}

run_discovery() {
  if [ -f "$discovery" ]; then
    "$discovery" "$@"
  else
    $discovery "$@"
  fi
}

command_exists "$discovery" || discovery_missing

version_stderr=$(run_discovery --atleast-version=1.50 pangoft2 2>&1 >/dev/null)
version_status=$?
if [ "$version_status" -ne 0 ]; then
  printf '%s\n' "Linux grayscale text requires PangoFT2 1.50 or newer (for shaped glyph color metadata)." >&2
  if [ -n "$version_stderr" ]; then
    printf '%s\n' "$version_stderr" >&2
  fi
  exit 2
fi

cflags=$(run_discovery --cflags pangoft2 fontconfig)
cflags_status=$?
if [ "$cflags_status" -ne 0 ]; then
  printf '%s\n' "Linux text measurement requires pkg-config metadata for pangoft2 and fontconfig. Install the development packages first." >&2
  run_discovery --cflags pangoft2 fontconfig >/dev/null
  exit 2
fi
libs=$(run_discovery --libs pangoft2 fontconfig)

# GPUI's pinned X11 backend subscribes to LeaveWindowMask but does not expose
# LeaveNotify. Inject our adapter only into that backend's translation unit;
# do not interpose Xlib globally or rewrite dependency sources. Both registry
# and locked sibling-workspace paths are supported.
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
for arg in "$@"; do
  case "$arg" in
    */.mooncakes/f4ah6o/gpui/x11/backend.c|.mooncakes/f4ah6o/gpui/x11/backend.c|*/gpui.mbt/x11/backend.c)
      set -- -include "$script_dir/x11_pointer_leave.h" "$@"
      break
      ;;
  esac
done

main() {
  set -- $cflags ${CPPFLAGS:-} "$@" ${CFLAGS:-} ${LDFLAGS:-} $libs
  if [ -f "$compiler" ]; then
    exec "$compiler" "$@"
  else
    exec $compiler "$@"
  fi
}

main "$@"

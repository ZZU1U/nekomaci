#!/usr/bin/env bash
# Add one widget without replacing Übersicht's widget directory.
# No application restart, existing-file deletion, or other-widget migration.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_WIDGETS="$SCRIPT_DIR/uebersicht-widgets"
WIDGETS_DIR="$HOME/Library/Application Support/Übersicht/widgets"
DRY_RUN=false
while [ "$#" -gt 0 ]; do
  case "$1" in
    --widgets-dir) [ "$#" -gt 1 ] || { echo 'Missing path after --widgets-dir' >&2; exit 1; }; WIDGETS_DIR="$2"; shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    --help) printf 'Usage: ./install.sh [--widgets-dir PATH] [--dry-run]\nAdds Nekomaci only. Existing files are never replaced.\n'; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done
case "/$WIDGETS_DIR/" in
  */../*) echo 'Use a widget path without .. components.' >&2; exit 1 ;;
esac

if [ ! -d "$REPO_WIDGETS" ]; then
  echo "error: $REPO_WIDGETS not found" >&2
  exit 1
fi
# The old installer linked the entire widgets root here. Keep it working,
# and crucially do not create a recursive nekomaci -> parent symlink inside it.
if [ -d "$WIDGETS_DIR" ] && [ "$(cd "$WIDGETS_DIR" && pwd -P)" = "$REPO_WIDGETS" ]; then
  echo 'Legacy root link already points here. Compatible; nothing changed.'
  echo 'In Übersicht, choose Refresh All Widgets to load the new clock.'
  exit 0
fi

# Refuse any destination inside the source tree, including not-yet-created
# directories beneath it. Otherwise the new link would point to its own ancestor.
ancestor="$WIDGETS_DIR"
while [ ! -d "$ancestor" ]; do
  parent_dir="$(dirname "$ancestor")"
  [ "$parent_dir" != "$ancestor" ] || { echo 'Cannot resolve widgets directory.' >&2; exit 1; }
  ancestor="$parent_dir"
done
ancestor="$(cd "$ancestor" && pwd -P)"
case "$ancestor/" in
  "$REPO_WIDGETS/"*) echo 'Refusing a recursive installation inside the source widget folder.' >&2; exit 1 ;;
esac

TARGET="$WIDGETS_DIR/nekomaci"
if [ -e "$TARGET" ] || [ -L "$TARGET" ]; then
  if [ -d "$TARGET" ] && [ "$(cd "$TARGET" && pwd -P)" = "$REPO_WIDGETS" ]; then
    echo 'Nekomaci is already installed. Nothing changed.'
    exit 0
  fi
  echo "Refusing to replace existing path: $TARGET" >&2
  echo 'Choose another --widgets-dir or resolve that conflict yourself.' >&2
  exit 1
fi
if $DRY_RUN; then
  printf 'Would create widget link:\n  %s\n  -> %s\n' "$TARGET" "$REPO_WIDGETS"
  exit 0
fi
mkdir -p "$WIDGETS_DIR"
ln -s "$REPO_WIDGETS" "$TARGET"
printf 'Nekomaci installed:\n  %s\nOpen Übersicht (or choose Refresh All Widgets).\n' "$TARGET"

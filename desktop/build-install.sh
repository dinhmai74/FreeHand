#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$script_dir"

platform=$(uname -s)
arch=$(uname -m)

case "$platform" in
    Darwin)
        case "$arch" in
            arm64) built_app="dist/mac-arm64/Freehand.app" ;;
            x86_64) built_app="dist/mac/Freehand.app" ;;
            *)
                echo "Unsupported macOS architecture: $arch" >&2
                exit 1
                ;;
        esac
        ;;
    Linux)
        case "$arch" in
            x86_64) built_app="dist/linux-unpacked" ;;
            aarch64 | arm64) built_app="dist/linux-arm64-unpacked" ;;
            *)
                echo "Unsupported Linux architecture: $arch" >&2
                exit 1
                ;;
        esac
        ;;
    *)
        echo "This script supports macOS and Linux only." >&2
        exit 1
        ;;
esac

if [ ! -d node_modules ]; then
    npm ci
fi

npm run app

case "$platform" in
    Darwin)
        if [ ! -d "$built_app" ]; then
            echo "Build output not found: $built_app" >&2
            exit 1
        fi
        if osascript -e 'tell application "Freehand" to quit' >/dev/null 2>&1; then
            sleep 1
        fi
        rm -rf /Applications/Freehand.app
        cp -R "$built_app" /Applications/Freehand.app
        xattr -cr /Applications/Freehand.app
        echo "Installed /Applications/Freehand.app. Open it with Spotlight."
        ;;
    Linux)
        data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
        install_dir="$data_home/freehand-desktop"
        applications_dir="$data_home/applications"
        icons_dir="$data_home/icons/hicolor/1024x1024/apps"
        if [ ! -x "$built_app/freehand-desktop" ]; then
            echo "Build output not found: $built_app/freehand-desktop" >&2
            exit 1
        fi
        mkdir -p "$applications_dir" "$icons_dir"
        rm -rf "$install_dir"
        cp -R "$built_app" "$install_dir"
        cp build/icon.png "$icons_dir/freehand-desktop.png"
        cat > "$applications_dir/freehand-desktop.desktop" <<DESKTOP
[Desktop Entry]
Name=Freehand
Comment=Local-first AI workbench
Exec="$install_dir/freehand-desktop"
Icon=freehand-desktop
Terminal=false
Type=Application
Categories=Development;
StartupWMClass=Freehand
DESKTOP
        if command -v update-desktop-database >/dev/null 2>&1; then
            update-desktop-database "$applications_dir"
        fi
        if command -v gtk-update-icon-cache >/dev/null 2>&1; then
            gtk-update-icon-cache -f -t "$data_home/icons/hicolor" >/dev/null 2>&1 || true
        fi
        echo "Installed Freehand for the current user. Open it from your application launcher."
        ;;
esac

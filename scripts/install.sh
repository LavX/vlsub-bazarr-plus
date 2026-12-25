#!/bin/bash
set -euo pipefail

echo "================================================"
echo "VLSub Bazarr+ Installer"
echo "================================================"
echo

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Download source: raw file on the fork's default branch.
# Works before any GitHub release is published.
RAW_SOURCE_URL="${VLSUB_BAZARR_PLUS_URL:-https://raw.githubusercontent.com/LavX/vlsub-bazarr-plus/main/vlsubcom.lua}"
EXPECTED_SHA256="${VLSUB_BAZARR_PLUS_SHA256:-}"

# Paths to install into, populated by detect_platform / detect_linux_targets.
# Format: "label|absolute_path"
TARGETS=()
TEMP_FILE=""

cleanup() {
    if [ -n "${TEMP_FILE:-}" ] && [ -f "$TEMP_FILE" ]; then
        rm -f "$TEMP_FILE"
    fi
}
trap cleanup EXIT

# Validate download URL scheme before making any network call
validate_source_url() {
    case "$RAW_SOURCE_URL" in
        https://*)
            ;;
        *)
            printf "%bError: Download URL must use https:// (got: %s)%b\n" "$RED" "$RAW_SOURCE_URL" "$NC"
            exit 1
            ;;
    esac
}

# Check if curl is available
if ! command -v curl &> /dev/null; then
    printf "%bError: curl is required but not installed.%b\n" "$RED" "$NC"
    echo "Please install curl and try again."
    echo ""
    echo "Install curl:"
    echo "  macOS: brew install curl (or use built-in)"
    echo "  Ubuntu/Debian: sudo apt install curl"
    echo "  Fedora: sudo dnf install curl"
    echo "  Arch: sudo pacman -S curl"
    exit 1
fi

# Detect each VLC flavor installed on Linux and queue the matching extensions dir.
# Covers native packages, Flatpak (org.videolan.VLC), and Snap (vlc).
detect_linux_targets() {
    local found_any=0

    if command -v vlc &> /dev/null; then
        TARGETS+=("Native (vlc on PATH)|$HOME/.local/share/vlc/lua/extensions")
        found_any=1
    fi

    if command -v flatpak &> /dev/null \
       && flatpak list --app --columns=application 2>/dev/null \
          | grep -qix "org.videolan.VLC"; then
        TARGETS+=("Flatpak (org.videolan.VLC)|$HOME/.var/app/org.videolan.VLC/data/vlc/lua/extensions")
        found_any=1
    fi

    if command -v snap &> /dev/null \
       && snap list 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "vlc"; then
        TARGETS+=("Snap (vlc)|$HOME/snap/vlc/current/.local/share/vlc/lua/extensions")
        found_any=1
    fi

    if [ "$found_any" -eq 0 ]; then
        printf "%bWarning: No VLC install detected (vlc/flatpak/snap all absent).%b\n" "$YELLOW" "$NC"
        echo "Falling back to the standard per-user dir; VLC will pick it up if you"
        echo "install it later via your distro's package manager."
        TARGETS+=("Native (fallback)|$HOME/.local/share/vlc/lua/extensions")
    fi
}

# Detect platform and set installation target(s).
detect_platform() {
    case "${OSTYPE:-}" in
        darwin*)
            PLATFORM="macOS"
            TARGETS+=("macOS|$HOME/Library/Application Support/org.videolan.vlc/lua/extensions")
            ;;
        linux-gnu*|linux-musl*)
            PLATFORM="Linux"
            detect_linux_targets
            ;;
        msys|cygwin|win*)
            PLATFORM="Windows"
            if [ -n "${APPDATA:-}" ]; then
                TARGETS+=("Windows|$APPDATA/vlc/lua/extensions")
            else
                printf "%bError: Cannot detect VLC extensions directory on Windows.%b\n" "$RED" "$NC"
                echo "Please install manually by copying vlsubcom.lua to:"
                printf '%s\n' "%APPDATA%\\vlc\\lua\\extensions\\"
                exit 1
            fi
            ;;
        *)
            printf "%bError: Unsupported platform: %s%b\n" "$RED" "${OSTYPE:-unknown}" "$NC"
            echo "Supported platforms: macOS, Linux, Windows (Git Bash/WSL)"
            echo ""
            echo "For manual installation, copy vlsubcom.lua to your VLC extensions directory:"
            printf '%s\n' "  Windows:       %APPDATA%\\vlc\\lua\\extensions\\"
            echo "  macOS:         ~/Library/Application Support/org.videolan.vlc/lua/extensions/"
            echo "  Linux native:  ~/.local/share/vlc/lua/extensions/"
            echo "  Linux flatpak: ~/.var/app/org.videolan.VLC/data/vlc/lua/extensions/"
            echo "  Linux snap:    ~/snap/vlc/current/.local/share/vlc/lua/extensions/"
            exit 1
            ;;
    esac
}

# Summarize detected targets before doing anything destructive.
print_targets() {
    printf "%bVLC install target(s):%b\n" "$BLUE" "$NC"
    local t
    for t in "${TARGETS[@]}"; do
        local label="${t%%|*}"
        local path="${t#*|}"
        printf "  - %s\n    %s\n" "$label" "$path"
    done
}

# Check if VLC is reachable for the given platform (informational).
check_vlc() {
    echo "Checking for VLC installation..."
    case "$PLATFORM" in
        "macOS")
            if [ -d "/Applications/VLC.app" ] || command -v vlc &> /dev/null; then
                printf "%b[OK] VLC found%b\n" "$GREEN" "$NC"
            else
                printf "%b[WARNING] VLC not found.%b\n" "$YELLOW" "$NC"
                echo "Download VLC: https://www.videolan.org/vlc/download-macosx.html"
                read -p "Continue installation anyway? (y/N): " -n 1 -r < /dev/tty || REPLY=""
                echo
                if [[ ! ${REPLY:-} =~ ^[Yy]$ ]]; then
                    exit 1
                fi
            fi
            ;;
        "Linux")
            # detect_linux_targets already printed a warning if nothing was found.
            printf "%b[OK] Proceeding with %d target(s)%b\n" "$GREEN" "${#TARGETS[@]}" "$NC"
            ;;
        "Windows")
            echo "Please ensure VLC is installed from https://www.videolan.org/"
            ;;
    esac
}

# Compute SHA-256 hex digest of a file using sha256sum or shasum.
compute_sha256() {
    local file="$1"
    if command -v sha256sum &> /dev/null; then
        sha256sum "$file" | awk '{print $1}'
    elif command -v shasum &> /dev/null; then
        shasum -a 256 "$file" | awk '{print $1}'
    else
        return 1
    fi
}

# Download the extension once into a temp file, verify integrity, then fan it out.
download_to_temp() {
    validate_source_url
    TEMP_FILE="$(mktemp)"
    chmod 600 "$TEMP_FILE"
    echo "Downloading VLSub Bazarr+..."
    printf "%bFrom: %s%b\n" "$BLUE" "$RAW_SOURCE_URL" "$NC"

    if curl --proto '=https' --proto-redir '=https' --tlsv1.2 \
        -L -f --max-redirs 5 --connect-timeout 15 --max-time 60 \
        -o "$TEMP_FILE" "$RAW_SOURCE_URL" --progress-bar; then
        printf "%b[OK] Download successful%b\n" "$GREEN" "$NC"
    else
        printf "%b[ERROR] Download failed%b\n" "$RED" "$NC"
        echo "Please check your internet connection and try again."
        echo "Or download manually from: https://github.com/LavX/vlsub-bazarr-plus"
        exit 1
    fi

    # Basic payload sanity check to avoid overwriting VLC extensions with HTML error pages
    if [ ! -s "$TEMP_FILE" ] || ! grep -q "function descriptor()" "$TEMP_FILE"; then
        printf "%b[ERROR] Downloaded file does not appear to be a valid VLSub Lua extension.%b\n" "$RED" "$NC"
        exit 1
    fi

    # Optional SHA-256 verification when VLSUB_BAZARR_PLUS_SHA256 is provided
    if [ -n "$EXPECTED_SHA256" ]; then
        local actual_sha256
        if ! actual_sha256="$(compute_sha256 "$TEMP_FILE")"; then
            printf "%b[ERROR] VLSUB_BAZARR_PLUS_SHA256 was set but neither sha256sum nor shasum is installed.%b\n" "$RED" "$NC"
            exit 1
        fi
        local expected_lower actual_lower
        expected_lower="$(printf '%s' "$EXPECTED_SHA256" | tr '[:upper:]' '[:lower:]')"
        actual_lower="$(printf '%s' "$actual_sha256" | tr '[:upper:]' '[:lower:]')"
        if [ "$actual_lower" != "$expected_lower" ]; then
            printf "%b[ERROR] SHA-256 checksum mismatch.%b\n" "$RED" "$NC"
            printf "  Expected: %s\n" "$expected_lower"
            printf "  Actual:   %s\n" "$actual_lower"
            exit 1
        fi
        printf "%b[OK] SHA-256 checksum verified%b\n" "$GREEN" "$NC"
    fi
}

# Install the downloaded temp file into every target dir, with per-target backup.
install_to_targets() {
    local t
    for t in "${TARGETS[@]}"; do
        local label="${t%%|*}"
        local dir="${t#*|}"
        local dest="$dir/vlsubcom.lua"

        echo
        printf "%b-> %s%b\n" "$BLUE" "$label" "$NC"
        printf "  dir: %s\n" "$dir"

        if [ ! -d "$dir" ]; then
            mkdir -p "$dir"
            printf "  %b[OK] Directory created%b\n" "$GREEN" "$NC"
        fi

        if [ -f "$dest" ]; then
            local timestamp
            timestamp="$(date +%Y%m%d_%H%M%S)"
            local backup="$dest.backup.$timestamp"
            cp "$dest" "$backup"
            printf "  %b[OK] Backup: %s%b\n" "$GREEN" "$(basename "$backup")" "$NC"
        fi

        cp "$TEMP_FILE" "$dest"
        if [ "$PLATFORM" != "Windows" ]; then
            chmod 644 "$dest"
        fi
        printf "  %b[OK] Installed%b\n" "$GREEN" "$NC"
    done
}

# Show completion message
show_completion() {
    echo
    echo "================================================"
    printf "%bInstallation Complete!%b\n" "$GREEN" "$NC"
    echo "================================================"
    echo
    printf "%bInstalled to:%b\n" "$BLUE" "$NC"
    local t
    for t in "${TARGETS[@]}"; do
        local label="${t%%|*}"
        local dir="${t#*|}"
        printf "  %b%s%b\n    %s/vlsubcom.lua\n" "$YELLOW" "$label" "$NC" "$dir"
    done
    echo
    printf "%bNext steps:%b\n" "$YELLOW" "$NC"
    printf "1. %bRestart VLC Media Player%b\n" "$BLUE" "$NC"
    printf "   - Native:  run %bvlc%b\n" "$YELLOW" "$NC"
    printf "   - Flatpak: run %bflatpak run org.videolan.VLC%b\n" "$YELLOW" "$NC"
    printf "   - Snap:    run %bsnap run vlc%b\n" "$YELLOW" "$NC"
    printf "2. %bGo to View -> VLSub Bazarr+%b\n" "$BLUE" "$NC"
    printf "3. %bOpen Config and set Bazarr+ Base URL + API Key%b\n" "$BLUE" "$NC"
    printf "   %b(Base URL example: https://your-bazarr-host:6767)%b\n" "$GREEN" "$NC"
    echo
    printf "%bSupport & Documentation:%b\n" "$YELLOW" "$NC"
    printf "- %bIssues:%b https://github.com/LavX/vlsub-bazarr-plus/issues\n" "$BLUE" "$NC"
    printf "- %bRepo:%b   https://github.com/LavX/vlsub-bazarr-plus\n" "$BLUE" "$NC"
    echo
    printf "%bTo uninstall:%b delete vlsubcom.lua from any path above\n" "$BLUE" "$NC"
    echo
}

# Main installation process
main() {
    printf "%bPlatform detection...%b\n" "$BLUE" "$NC"
    detect_platform
    printf "%bPlatform: %s%b\n" "$GREEN" "$PLATFORM" "$NC"
    echo

    print_targets
    echo

    check_vlc
    echo

    download_to_temp
    install_to_targets

    show_completion
}

main "$@"

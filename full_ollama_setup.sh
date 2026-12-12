#!/data/data/com.termux/files/usr/bin/bash

DISTRO_NAME="debian"

check_termux_architecture() {
    local arch prefix=${TERMUX__PREFIX:-${PREFIX:-}}
    if [[ "$prefix" != /* || "$prefix" == / || ! -x "$prefix/bin/dpkg" ]]; then
        echo 'Error: Termux package tools not found in the Termux prefix. Run this in Termux outside Debian.' >&2
        return 1
    fi
    arch=$("$prefix/bin/dpkg" --print-architecture) || {
        echo "Error: Could not determine the Termux package architecture." >&2
        return 1
    }
    case "$arch" in
        aarch64|arm64)
            if [[ ${1:-} == report ]]; then
                printf 'Supported Termux package architecture: %s\n' "$arch"
            fi
            ;;
        *)
            printf 'Error: This setup requires 64-bit ARM Termux (found %s).\n' "$arch" >&2
            return 1
            ;;
    esac
}

# Function: Install proot-distro if missing
install_proot_distro() {
    local status
    echo "Checking if proot-distro is installed..."
    if command -v proot-distro >/dev/null 2>&1; then
        echo "proot-distro is already installed."
        return 0
    fi

    if ! command -v pkg >/dev/null 2>&1; then
        echo 'Error: proot-distro is missing and Termux pkg is unavailable.' >&2
        return 1
    fi

    echo "Installing proot-distro..."
    pkg update -y || {
        status=$?
        echo 'Error: Could not refresh Termux package lists. Check the connection or repository and try again.' >&2
        return "$status"
    }
    pkg install -y proot-distro || {
        status=$?
        echo 'Error: Could not install proot-distro through Termux pkg.' >&2
        return "$status"
    }
    if ! command -v proot-distro >/dev/null 2>&1; then
        echo 'Error: proot-distro is still not on PATH after installation.' >&2
        return 1
    fi
}

# PRoot-Distro 4 lists available aliases; current releases can list installed names.
install_debian() {
    local help installed status
    local prefix=${TERMUX__PREFIX:-${PREFIX:-}}
    echo "Checking if Debian is installed..."
    if [[ -n "$prefix" && -d "$prefix/var/lib/proot-distro/installed-rootfs/$DISTRO_NAME" ]]; then
        echo "Debian is already installed."
        return 0
    fi

    if help=$(proot-distro list --help 2>&1); then
        if [[ "$help" == *--quiet* ]]; then
            installed=$(proot-distro list --quiet) || {
                status=$?
                echo "Error: Could not list installed PRoot-Distro containers." >&2
                return "$status"
            }
            if grep -Fxq -- "$DISTRO_NAME" <<< "$installed"; then
                echo "Debian is already installed."
                return 0
            fi
        elif [[ "$help" != *--verbose* || -z "$prefix" ]]; then
            echo "Error: Could not determine whether Debian is installed." >&2
            return 1
        fi
    else
        status=$?
        printf '%s\n' "$help" >&2
        echo "Error: Could not inspect PRoot-Distro list options." >&2
        return "$status"
    fi

    echo "Debian not found. Installing Debian..."
    proot-distro install "$DISTRO_NAME" || {
        status=$?
        echo "Error: Failed to install Debian proot-distro." >&2
        return "$status"
    }
}

# Function: Setup Ollama + TinyLlama inside Debian
setup_inside_debian() {
    echo "Starting Debian to prepare Ollama..."

    # All setup commands run inside the guest; keep Termux's temp directory out of it.
    local guest_script
    # A quoted delimiter leaves all expansions for Bash inside Debian.
    IFS= read -r -d '' guest_script <<'DEBIAN_SETUP' || :
echo 'Checking Debian architecture...'
ARCH=$(dpkg --print-architecture) || exit 1
if [[ "$ARCH" != "arm64" ]]; then
    echo 'Error: This setup requires an arm64 Debian guest.' >&2
    exit 1
fi

if type -P ollama >/dev/null 2>&1; then
    echo 'Using Ollama already installed on PATH.'
else
    if [[ "$2" != yes ]]; then
        echo 'Ollama is missing. Install it yourself or review https://ollama.com/install.sh and rerun with --allow-upstream-installer.' >&2
        exit 1
    fi
    echo 'Refreshing Debian package lists...'
    apt-get update --error-on=any || {
        status=$?
        echo 'Error: Could not refresh Debian package lists.' >&2
        exit "$status"
    }

    echo 'Installing curl...'
    apt-get install -y curl || {
        status=$?
        echo 'Error: Could not install curl in Debian.' >&2
        exit "$status"
    }

    echo 'Installing Ollama via official script...'
    (
        installer=$(mktemp "${TMPDIR:-/tmp}/tinyllama-ollama.XXXXXXXX") || exit 1
        trap 'rm -f -- "$installer"' EXIT
        curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 90 \
            --output "$installer" https://ollama.com/install.sh || exit $?
        if [[ ! -s "$installer" ]]; then
            echo 'Error: The Ollama installer download was empty.' >&2
            exit 1
        fi
        if [[ -n $3 ]]; then
            checksum=$(sha256sum < "$installer") || {
                echo 'Error: Could not compute the Ollama installer SHA-256.' >&2
                exit 1
            }
            if [[ ${checksum%% *} != "$3" ]]; then
                echo 'Error: Ollama installer SHA-256 does not match; nothing was executed.' >&2
                exit 1
            fi
        fi
        sh "$installer"
    ) || {
        status=$?
        echo 'Error: The Ollama installer did not complete.' >&2
        exit "$status"
    }
    if ! type -P ollama >/dev/null 2>&1; then
        echo 'Error: The installer did not leave an Ollama executable on PATH.' >&2
        exit 1
    fi
fi

if [[ "$1" == install-only ]]; then
    echo 'Ollama is available. Server startup and the TinyLlama download were skipped.'
    exit 0
fi

# Keep both the setup client and any new server on the same local endpoint.
export OLLAMA_HOST=127.0.0.1:11434
ollama_ready() {
    local_models=$(timeout --kill-after=1s 2s ollama list 2>/dev/null)
}

if ! ollama_ready; then
    echo 'Starting a temporary Ollama service...'
    server_log=$(mktemp "${TMPDIR:-/tmp}/tinyllama-server.XXXXXXXX") || exit 1
    server_pid=
    owned_server_running() {
        local pid
        for pid in $(jobs -p); do
            if [[ "$pid" == "$server_pid" ]]; then return 0; fi
        done
        return 1
    }
    cleanup_server() {
        local status=$? step
        if [[ -n "$server_pid" ]]; then
            if owned_server_running; then
                kill -TERM -- "$server_pid" 2>/dev/null || true
                for step in 1 2 3; do
                    owned_server_running || break
                    sleep 1
                done
                if owned_server_running; then
                    kill -KILL -- "$server_pid" 2>/dev/null || true
                fi
            fi
            wait "$server_pid" 2>/dev/null || true
        fi
        if ((status != 0)) && [[ -s "$server_log" ]]; then
            echo 'Recent output from the setup server:' >&2
            tail -n 20 -- "$server_log" >&2
        fi
        rm -f -- "$server_log"
        return "$status"
    }
    trap cleanup_server EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    ollama serve > "$server_log" 2>&1 &
    server_pid=$!
    ready=false
    for ((attempt=1; attempt<=12; attempt++)); do
        if ollama_ready; then
            ready=true
            break
        fi
        if ((attempt < 12)); then sleep 1; fi
    done
    if [[ "$ready" != true ]]; then
        echo 'Error: Ollama did not become ready on 127.0.0.1:11434; no model was downloaded.' >&2
        exit 1
    fi
fi

model_present=false
while read -r model_name _; do
    if [[ "$model_name" == tinyllama:latest ]]; then
        model_present=true
        break
    fi
done <<< "$local_models"

if [[ "$model_present" == true ]]; then
    echo 'TinyLlama is already available locally; skipping the download.'
else
    echo 'Pulling TinyLlama model...'
    ollama pull tinyllama || {
        status=$?
        echo 'Error: Failed to pull TinyLlama model.' >&2
        exit "$status"
    }
fi

echo '✅ TinyLlama is installed inside Debian and ready to use!'
echo 'You can now run inference using:'
echo '   ollama run tinyllama'
DEBIAN_SETUP
    proot-distro login "$DISTRO_NAME" -- bash -c "$guest_script" tinyllama-setup "$1" "$2" "$3"
}

check_host() {
    check_termux_architecture report || return "$?"

    if command -v proot-distro >/dev/null 2>&1; then
        echo 'PRoot-Distro is available on PATH.'
    elif command -v pkg >/dev/null 2>&1; then
        echo 'PRoot-Distro is not installed; full setup can install it with pkg.'
    else
        echo 'Error: Neither proot-distro nor the Termux pkg command was found.' >&2
        return 1
    fi
    echo 'Host check only: Debian, Ollama, and model availability were not checked.'
}

usage() {
    printf '%s\n' \
        'Usage: bash full_ollama_setup.sh [-h|--help|--check] or [--install-only] [--allow-upstream-installer] [--installer-sha256=HEX]' \
        '' \
        'Without arguments, set up Debian, Ollama, and TinyLlama in 64-bit ARM Termux.' \
        'Setup may install packages and download the model using the internet.' \
        'An existing Ollama executable and cached TinyLlama model are reused.' \
        '  -h, --help  Show these instructions without doing any setup.' \
        '      --check Check host prerequisites without installing or downloading anything.' \
        '      --install-only Prepare Debian and Ollama but do not start a server or download TinyLlama.' \
        '      --allow-upstream-installer Allow downloading and running the upstream script if Ollama is missing.' \
        '      --installer-sha256=HEX Require a previously trusted 64-digit SHA-256 before running that script.'
}

# MAIN SCRIPT
setup_mode=full
allow_upstream_installer=no
installer_sha256=
if (( $# == 1 )) && [[ "$1" == -h || "$1" == --help ]]; then
    usage
    exit 0
elif (( $# == 1 )) && [[ "$1" == --check ]]; then
    check_host
    exit "$?"
fi

for option in "$@"; do
    case "$option" in
        --install-only)
            if [[ "$setup_mode" == full ]]; then setup_mode=install-only; continue; fi
            ;;
        --allow-upstream-installer)
            if [[ "$allow_upstream_installer" == no ]]; then allow_upstream_installer=yes; continue; fi
            ;;
        --installer-sha256=*)
            proposed_sha=${option#*=}
            if [[ -n "$installer_sha256" || ! "$proposed_sha" =~ ^[0-9a-fA-F]{64}$ ]]; then
                echo 'Error: Specify exactly one 64-digit hexadecimal installer SHA-256.' >&2
                exit 2
            fi
            installer_sha256=${proposed_sha,,}
            continue
            ;;
    esac
    echo 'Error: Unexpected setup arguments.' >&2
    usage >&2
    exit 2
done
if [[ -n "$installer_sha256" && "$allow_upstream_installer" != yes ]]; then
    echo 'Error: --installer-sha256 requires --allow-upstream-installer.' >&2
    exit 2
fi

echo "=== TinyLlama setup ($setup_mode) ==="

check_termux_architecture || exit "$?"
install_proot_distro || exit "$?"
install_debian || exit "$?"
setup_inside_debian "$setup_mode" "$allow_upstream_installer" "$installer_sha256" || {
    status=$?
    printf 'Error: Debian setup did not complete (exit %s).\n' "$status" >&2
    exit "$status"
}

if [[ "$setup_mode" == install-only ]]; then
    echo "Debian and Ollama are ready. Run setup without --install-only when you want to prepare TinyLlama."
    exit 0
fi

echo "=== ✅ ALL DONE! ==="
echo "TinyLlama is installed and ready to run inside Debian."
echo "To use it, follow these steps:"
echo "1️⃣ Start Debian:   proot-distro login debian"
echo "2️⃣ Start Ollama if it is not already running: ollama serve"
echo "3️⃣ In another Debian session: ollama run tinyllama"

#!/data/data/com.termux/files/usr/bin/bash

DISTRO_NAME="debian"

check_termux_architecture() {
    local arch
    arch=$(dpkg --print-architecture) || {
        echo "Error: Could not determine the Termux package architecture." >&2
        return 1
    }
    case "$arch" in
        aarch64|arm64) ;;
        *)
            printf 'Error: This setup requires 64-bit ARM Termux (found %s).\n' "$arch" >&2
            return 1
            ;;
    esac
}

# Function: Install proot-distro if missing
install_proot_distro() {
    echo "Checking if proot-distro is installed..."
    if ! command -v proot-distro >/dev/null 2>&1; then
        echo "Installing proot-distro..."
        pkg update -y && pkg install -y proot-distro
        if [ $? -ne 0 ]; then
            echo "Error: Failed to install proot-distro."
            exit 1
        fi
    else
        echo "proot-distro is already installed."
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
    echo "Starting Debian to install Ollama and TinyLlama..."

    # All setup commands run inside the guest; keep Termux's temp directory out of it.
    proot-distro login "$DISTRO_NAME" -- bash -c "
        echo 'Checking Debian architecture...'
        ARCH=\$(dpkg --print-architecture) || exit 1
        if [[ \"\$ARCH\" != \"arm64\" ]]; then
            echo 'Error: This setup requires an arm64 Debian guest.' >&2
            exit 1
        fi

        if type -P ollama >/dev/null 2>&1; then
            echo 'Using Ollama already installed on PATH.'
        else
            echo 'Refreshing Debian package lists...'
            apt-get update --error-on=any || {
                status=\$?
                echo 'Error: Could not refresh Debian package lists.' >&2
                exit \"\$status\"
            }

            echo 'Installing curl...'
            apt-get install -y curl || {
                status=\$?
                echo 'Error: Could not install curl in Debian.' >&2
                exit \"\$status\"
            }

            echo 'Installing Ollama via official script...'
            (
                installer=\$(mktemp \"\${TMPDIR:-/tmp}/tinyllama-ollama.XXXXXXXX\") || exit 1
                trap 'rm -f -- \"\$installer\"' EXIT
                curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 90 \
                    --output \"\$installer\" https://ollama.com/install.sh || exit \$?
                if [[ ! -s \"\$installer\" ]]; then
                    echo 'Error: The Ollama installer download was empty.' >&2
                    exit 1
                fi
                sh \"\$installer\"
            ) || {
                status=\$?
                echo 'Error: The Ollama installer did not complete.' >&2
                exit \"\$status\"
            }
            if ! type -P ollama >/dev/null 2>&1; then
                echo 'Error: The installer did not leave an Ollama executable on PATH.' >&2
                exit 1
            fi
        fi

        # Keep both the setup client and any new server on the same local endpoint.
        export OLLAMA_HOST=127.0.0.1:11434
        ollama_ready() {
            timeout --kill-after=1s 2s ollama list >/dev/null 2>&1
        }

        if ! ollama_ready; then
            echo 'Starting Ollama service...'
            nohup ollama serve > /dev/null 2>&1 &
            ready=false
            for ((attempt=1; attempt<=12; attempt++)); do
                if ollama_ready; then
                    ready=true
                    break
                fi
                if ((attempt < 12)); then sleep 1; fi
            done
            if [[ \"\$ready\" != true ]]; then
                echo 'Error: Ollama did not become ready on 127.0.0.1:11434; no model was downloaded.' >&2
                exit 1
            fi
        fi

        echo 'Pulling TinyLlama model...'
        ollama pull tinyllama

        if [ \$? -ne 0 ]; then
            echo 'Error: Failed to pull TinyLlama model.'
            exit 1
        fi

        echo '✅ TinyLlama is installed inside Debian and ready to use!'
        echo 'You can now run inference using:'
        echo '   ollama run tinyllama'
    "
}

# MAIN SCRIPT
echo "=== FULL AUTOMATED INSTALL: proot-distro + Debian + Ollama + TinyLlama ==="

check_termux_architecture || exit "$?"
install_proot_distro
install_debian || exit "$?"
setup_inside_debian || {
    status=$?
    printf 'Error: Debian setup did not complete (exit %s).\n' "$status" >&2
    exit "$status"
}

echo "=== ✅ ALL DONE! ==="
echo "TinyLlama is installed and ready to run inside Debian."
echo "To use it, follow these steps:"
echo "1️⃣ Start Debian:   proot-distro login debian"
echo "2️⃣ Run inference:  ollama run tinyllama"

# TinyLlama on Android with Termux

Run a small text model locally through Ollama in an arm64 Debian guest. This is the setup from [my TinyLlama-on-Termux experiment](https://medium.com/@ysathyasai/my-phone-was-melting-oh-wait-its-just-tiny-llama-running-in-termux-22b632e88efd), updated with a repeatable install and offline smoke checks.

## Before you start

- Use 64-bit ARM Termux with its APT-based package manager. `dpkg --print-architecture` should report `aarch64` in Termux; Debian uses `arm64`.
- You need internet for the first setup and space for Debian, Ollama and the model. Ollama lists [`tinyllama:latest`](https://ollama.com/library/tinyllama/tags) at about **638 MB** at the time of writing. That is the model download, not the total disk or RAM requirement. Prefer Wi‑Fi for the first setup.
- Android shared-storage permission is not needed for this text-only workflow. The script uses the Termux and Debian files already accessible to their own processes.

## 1. Review and run the setup

From **Termux**, with Git and Bash installed, check out this tested revision. Downloading and reviewing the script is separate from running it:

```bash
git clone --no-checkout https://github.com/ysathyasai/Tinyllama.git
cd Tinyllama
git switch --detach 4d4276c427a226dae1f86189890752046478a502
bash -n full_ollama_setup.sh
cat full_ollama_setup.sh
```

Run a read-only host check first. It does not open Debian, start Ollama, or download anything:

```bash
bash full_ollama_setup.sh --check
```

Choose the setup that matches what you already have:

| Situation | Command |
| --- | --- |
| Ollama is already installed in Debian | `bash full_ollama_setup.sh` |
| Ollama is missing and you reviewed and approve the [upstream installer](https://ollama.com/install.sh) | `bash full_ollama_setup.sh --allow-upstream-installer` |
| Prepare Debian and Ollama now, defer the model download until later | `bash full_ollama_setup.sh --install-only` (add `--allow-upstream-installer` only if Ollama is missing and you approve it) |

If you already have Ollama, the normal setup command is:

```bash
bash full_ollama_setup.sh
```

Setup can install PRoot-Distro and Debian before it discovers whether Ollama is available in the guest. If you don’t want the wrapper to run the upstream script, install Ollama separately using [Ollama’s Linux installation guidance](https://docs.ollama.com/linux) and then use the first command. The installer can still use internet in install-only mode; that flag skips the wrapper’s server startup and model pull.

If you have a previously trusted SHA-256 digest of the reviewed installer, add `--installer-sha256=HEX` together with `--allow-upstream-installer`, replacing `HEX` with the 64-digit digest. A mismatch stops execution. The checked-out Git commit pins this repository’s wrapper, and the optional digest pins only the upstream script. Neither pins the packages or model tag it may fetch. A digest generated from the same untrusted download is not independent verification.

## 2. Run the cached model

If there isn’t already a local Ollama server, start one in a **Debian** session and leave it running:

```bash
proot-distro login debian
OLLAMA_HOST=127.0.0.1:11434 ollama serve
```

In a second Termux session, enter the same Debian guest. Check for `tinyllama:latest` in the local list before running it:

```bash
proot-distro login debian
export OLLAMA_HOST=127.0.0.1:11434
ollama list
ollama run tinyllama
```

After the model is cached, local text inference does not require internet. Exit the model with `/bye`; stop a foreground server you started with Ctrl+C in its own terminal. Setup stops its own temporary server when it finishes and leaves an already-running one alone.

### If setup stops

- **Termux prefix or architecture error:** run the wrapper from Termux, not from inside Debian. Run `bash full_ollama_setup.sh --check` for the host-side result.
- **Cannot connect to Ollama:** look at the server terminal and confirm both sessions use `127.0.0.1:11434`. Don’t open a second server if one is already running.
- **Server responds but `tinyllama:latest` is missing:** finish setup online without `--install-only` before trying offline inference.
- **Installer checksum mismatch:** stop and recheck the reviewed artifact or use a separately installed Ollama. Don’t remove the check just to continue.

## Verify changes without a model or phone

```bash
bash tests/setup-smoke.sh
```

The [Bash fixture tests](tests/setup-smoke.sh) use fake package, network, PRoot-Distro and Ollama commands. They cover installer control flow; they do not prove installation or performance on a physical Android device.

[MIT license](LICENSE)

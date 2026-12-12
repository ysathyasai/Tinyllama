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
git switch --detach 2901057fc604e7ce5412e4f7b2fe9ead2eee063d
bash -n full_ollama_setup.sh
cat full_ollama_setup.sh
```

If you’re comfortable with the changes it makes, run:

```bash
bash full_ollama_setup.sh
```

The script installs PRoot-Distro and Debian if needed. If Ollama is missing, it downloads and runs the [upstream Ollama installer](https://docs.ollama.com/linux#install) inside Debian. The Git commit above pins this repository’s wrapper, not the upstream installer or the model tag. Setup reuses an existing Ollama binary and skips the model download when the exact local tag is present.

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

After the model is cached, local text inference does not require internet. If the list command cannot connect, check the server terminal. If the list works but the model is missing, finish the online setup before attempting offline inference. Exit the model with `/bye`; stop a foreground server you started with Ctrl+C in its own terminal. Setup stops its own temporary server when it finishes and leaves an already-running one alone.

## Verify changes without a model or phone

```bash
bash tests/setup-smoke.sh
```

The [Bash fixture tests](tests/setup-smoke.sh) use fake package, network, PRoot-Distro and Ollama commands. They cover installer control flow; they do not prove installation or performance on a physical Android device.

[MIT license](LICENSE)

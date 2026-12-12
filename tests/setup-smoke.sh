#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
script=${1:-"$root/full_ollama_setup.sh"}
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/bin" "$work/home" "$work/prefix/bin" "$work/fixture-local/bin" "$work/staging"
bash -n "$script"

cat >"$work/bin/proot-distro" <<'FAKE'
#!/usr/bin/env bash
case "$1:${2:-}" in
  list:--help)
    if [[ $TINY_TEST_DISTRO == legacy* ]]; then
      printf '%s\n' 'Options: --verbose'
    else
      printf '%s\n' 'Options: -q, --quiet'
    fi
    ;;
  list:--quiet)
    case $TINY_TEST_DISTRO in
      modern-installed|check-login|host-wrong|guest-*) printf '%s\n' ubuntu debian ;;
      modern-missing) printf '%s\n' debian-test ;;
      list-failure) exit 23 ;;
      *) exit 97 ;;
    esac
    ;;
  list:) printf '%s\n' 'Debian (stable) < debian >' ;;
  install:debian) printf '%s\n' "install:debian" >>"$TINY_TEST_TRACE" ;;
  login:debian)
    printf '%s\n' "login:debian" >>"$TINY_TEST_TRACE"
    if [[ $TINY_TEST_DISTRO == check-login ]]; then
      [[ $# -eq 10 && $2 == debian && $3 == -- && $4 == bash && $5 == -c && -n $6 && $7 == tinyllama-setup && $8 == full && $9 == no && -z ${10} ]] || exit 98
      # Validate the string as shell source without executing its commands.
      bash -n -c "$6" || exit 99
    fi
    if [[ $TINY_TEST_DISTRO == guest-* ]]; then
      guest_path="${TINY_TEST_TRACE%/*}/bin"
      if [[ $TINY_TEST_DISTRO == guest-existing || $TINY_TEST_DISTRO == guest-delayed || $TINY_TEST_DISTRO == guest-never || $TINY_TEST_DISTRO == guest-cached || $TINY_TEST_DISTRO == guest-other-tag ]]; then
        guest_path="${TINY_TEST_TRACE%/*}/fixture-local/bin:$guest_path"
      fi
      guest_tmp="$TMPDIR"
      if [[ $TINY_TEST_DISTRO == guest-literal-tmp ]]; then
        guest_tmp="${TINY_TEST_TRACE%/*}/literal space and "'$dollar'
      fi
      TMPDIR="$guest_tmp" TINY_TEST_IN_GUEST=1 PATH="$guest_path" /usr/bin/bash -c "$6" "${@:7}"
      exit $?
    fi
    exit "$TINY_TEST_LOGIN_STATUS"
    ;;
  *) exit 97 ;;
esac
FAKE
cat >"$work/bin/dpkg" <<'FAKE'
#!/usr/bin/env bash
[[ $# -eq 1 && $1 == --print-architecture ]] || exit 97
if [[ ${TINY_TEST_IN_GUEST:-0} == 1 ]]; then
  if [[ $TINY_TEST_DISTRO == guest-wrong ]]; then
    printf '%s\n' armhf
  else
    printf '%s\n' arm64
  fi
elif [[ $TINY_TEST_DISTRO == host-wrong ]]; then
  printf '%s\n' arm
else
  printf '%s\n' aarch64
fi
FAKE
ln -s "$work/bin/dpkg" "$work/prefix/bin/dpkg"
cat >"$work/bin/uname" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' armv7l
FAKE
cat >"$work/bin/apt" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' 'unexpected-package-command' >>"$TINY_TEST_TRACE"
exit 97
FAKE
cat >"$work/bin/apt-get" <<'FAKE'
#!/usr/bin/env bash
printf 'apt-get:%s\n' "$*" >>"$TINY_TEST_TRACE"
case "$*" in
  'update --error-on=any')
    if [[ $TINY_TEST_DISTRO == guest-update-fails ]]; then exit 41; fi
    ;;
  'install -y curl')
    if [[ $TINY_TEST_DISTRO == guest-install-fails ]]; then exit 42; fi
    ;;
  *) exit 97 ;;
esac
FAKE
cp "$work/bin/apt" "$work/bin/pkg"
for command in bash mktemp rm sha256sum tail; do
  ln -s "/usr/bin/$command" "$work/bin/$command"
done
cat >"$work/bin/curl" <<'FAKE'
#!/usr/bin/env bash
if [[ "$*" == '-fsSL https://ollama.com/install.sh' ]]; then
  printf '%s\n' 'partial fixture via old pipeline'
  if [[ $TINY_TEST_DISTRO == guest-download-fails ]]; then exit 43; fi
  exit 0
fi
[[ $# -eq 13 && "$1 $2 $3 $4 $5 $6 $7 $8 $9 ${10} ${11}" == '-q -fsSL --proto =https --proto-redir =https --connect-timeout 15 --max-time 90 --output' ]] || exit 97
[[ ${12} == "$TMPDIR"/tinyllama-ollama.* && ${13} == https://ollama.com/install.sh ]] || exit 98
if [[ $TINY_TEST_DISTRO != guest-empty-download ]]; then
  printf '%s\n' 'synthetic placeholder, not a script' >"${12}"
fi
if [[ $TINY_TEST_DISTRO == guest-download-fails ]]; then exit 43; fi
FAKE
cat >"$work/bin/sh" <<'FAKE'
#!/usr/bin/env bash
if [[ $# -eq 0 ]]; then
  while IFS= read -r line; do :; done
  printf '%s\n' 'installer:pipeline' >>"$TINY_TEST_TRACE"
else
  [[ $# -eq 1 && $1 == "$TMPDIR"/tinyllama-ollama.* && -s $1 ]] || exit 97
  [[ $(/usr/bin/stat -c %a -- "$1") == 600 ]] || exit 98
  printf '%s\n' 'installer:fixture' >>"$TINY_TEST_TRACE"
fi
if [[ $TINY_TEST_DISTRO == guest-installer-fails ]]; then exit 44; fi
FAKE
# No command in the fixture downloads, runs an installer, starts a model or mutates packages.
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$work/bin/nohup"
printf '%s\n' '#!/usr/bin/env bash' 'exec /usr/bin/sleep 0.01' >"$work/bin/sleep"
cat >"$work/bin/timeout" <<'FAKE'
#!/usr/bin/env bash
[[ "$*" == '--kill-after=1s 2s ollama list' && ${OLLAMA_HOST:-} == 127.0.0.1:11434 ]] || exit 97
count_file="${TINY_TEST_TRACE%/*}/poll-count"
count=0
if [[ -f $count_file ]]; then IFS= read -r count <"$count_file"; fi
count=$((count+1))
printf '%s\n' "$count" >"$count_file"
printf 'ready-check:%s\n' "$count" >>"$TINY_TEST_TRACE"
case $TINY_TEST_DISTRO in
  guest-existing) exit 0 ;;
  guest-cached)
    printf '%s\n' 'NAME ID SIZE MODIFIED' 'tinyllama:latest fake 638 MB now' 'other:latest fake 1 MB now'
    ;;
  guest-other-tag)
    printf '%s\n' 'NAME ID SIZE MODIFIED' 'tinyllama:custom fake 1 MB now' 'other-tinyllama:latest fake 1 MB now'
    ;;
  guest-delayed) [[ $count -eq 3 ]] ;;
  guest-never) exit 124 ;;
  *) exit 97 ;;
esac
FAKE
cat >"$work/fixture-local/bin/ollama" <<'FAKE'
#!/usr/bin/env bash
if [[ "$*" == 'serve' ]]; then
  marker="${TINY_TEST_TRACE%/*}"
  trap 'printf "stopped\n" >"$marker/server-stop"; exit 0' TERM
  printf 'started\n' >"$marker/server-start"
  printf 'synthetic server diagnostic\n' >&2
  for ((tick=0; tick<1000; tick++)); do /usr/bin/sleep 0.01; done
  exit 97
fi
printf 'ollama:%s\n' "$*" >>"$TINY_TEST_TRACE"
[[ "$*" == 'pull tinyllama' ]]
FAKE
find "$work/bin" "$work/fixture-local/bin" -type f -exec chmod +x {} +

run_setup() {
  local guest=$1 login_status=$2 expected=$3 expected_trace=$4 actual=0
  shift 4
  case "$guest" in
    guest-update-fails|guest-install-fails|guest-download-fails|guest-installer-fails|guest-missing-binary|guest-empty-download|guest-literal-tmp|guest-pinned-good|guest-pinned-wrong)
      set -- "$@" --allow-upstream-installer
      ;;
  esac
  : >"$work/trace"
  rm -f -- "$work/poll-count" "$work/server-start" "$work/server-stop"
  env -i HOME="$work/home" TMPDIR="$work/staging" PREFIX="$work/prefix" PATH="$work/bin:/usr/bin:/bin" \
    OLLAMA_HOST=192.0.2.50:9999 TINY_TEST_DISTRO="$guest" TINY_TEST_TRACE="$work/trace" TINY_TEST_LOGIN_STATUS="$login_status" \
    bash "$script" "$@" >"$work/output" 2>&1 || actual=$?
  test "$actual" -eq "$expected" && test "$(cat "$work/trace")" = "$expected_trace" &&
    test -z "$(find "$work/staging" -mindepth 1 -print -quit)"
}

check() {
  local n=$1 name=$2
  shift 2
  if "$@"; then
    printf 'ok %s - %s\n' "$n" "$name"
  else
    printf 'not ok %s - %s\n' "$n" "$name"
    cat "$work/output" "$work/trace"
    exit 1
  fi
}

setup_failed() {
  run_setup modern-installed 17 17 login:debian &&
    ! grep -q 'ALL DONE' "$work/output" &&
    grep -q 'Debian setup did not complete' "$work/output"
}

setup_succeeded() {
  run_setup modern-installed 0 0 login:debian && grep -q 'ALL DONE' "$work/output"
}

list_failed() {
  run_setup list-failure 0 23 "" &&
    grep -q 'Could not list installed PRoot-Distro containers' "$work/output" &&
    ! grep -q 'ALL DONE' "$work/output"
}

printf '%s\n' '1..45'
check 1 'Debian setup failure propagates without claiming success' setup_failed
check 2 'Successful setup retains the completion instructions' setup_succeeded
check 3 'Modern lookup installs Debian when only a different alias exists' run_setup modern-missing 0 0 $'install:debian\nlogin:debian'
check 4 'Legacy Debian catalog entry does not count as installed' run_setup legacy-missing 0 0 $'install:debian\nlogin:debian'
mkdir -p "$work/prefix/var/lib/proot-distro/installed-rootfs/debian"
check 5 'Existing legacy Debian rootfs is reused' run_setup legacy-installed 0 0 login:debian
rmdir "$work/prefix/var/lib/proot-distro/installed-rootfs/debian"
check 6 'Failed modern listing stops before install or login' list_failed
check 7 'Guest commands start after a clean PRoot-Distro login separator' run_setup check-login 0 0 login:debian
check 8 'Unsupported Termux package architecture stops before setup' run_setup host-wrong 0 1 ""
grep -Fq 'requires 64-bit ARM Termux (found arm)' "$work/output"
check 9 'Unsupported Debian architecture stops before apt' run_setup guest-wrong 0 1 login:debian
grep -Fq 'requires an arm64 Debian guest' "$work/output"
check 10 'Failed apt-get update stops before dependency install' run_setup guest-update-fails 0 41 $'login:debian\napt-get:update --error-on=any'
grep -Fq 'Could not refresh Debian package lists' "$work/output"
check 11 'Failed curl dependency install stops before the Ollama installer' run_setup guest-install-fails 0 42 $'login:debian\napt-get:update --error-on=any\napt-get:install -y curl'
grep -Fq 'Could not install curl in Debian' "$work/output"
check 12 'Existing Ollama on PATH skips apt and the installer' run_setup guest-existing 0 0 $'login:debian\nready-check:1\nollama:pull tinyllama'
check 13 'Failed installer download is not masked by the shell' run_setup guest-download-fails 0 43 $'login:debian\napt-get:update --error-on=any\napt-get:install -y curl'
check 14 'Failed Ollama installer propagates its exit code' run_setup guest-installer-fails 0 44 $'login:debian\napt-get:update --error-on=any\napt-get:install -y curl\ninstaller:fixture'
check 15 'Missing Ollama on PATH after installation stops setup' run_setup guest-missing-binary 0 1 $'login:debian\napt-get:update --error-on=any\napt-get:install -y curl\ninstaller:fixture'
grep -Fq 'did not leave an Ollama executable on PATH' "$work/output"
check 16 'An empty installer download does not execute a shell' run_setup guest-empty-download 0 1 $'login:debian\napt-get:update --error-on=any\napt-get:install -y curl'
grep -Fq 'installer download was empty' "$work/output"
check 17 'Slow local Ollama must be ready before model pull' run_setup guest-delayed 0 0 $'login:debian\nready-check:1\nready-check:2\nready-check:3\nollama:pull tinyllama'
never_ready() {
  local trace='login:debian' i
  for ((i=1; i<=13; i++)); do trace+=$'\n'"ready-check:$i"; done
  run_setup guest-never 0 1 "$trace" &&
    grep -Fq 'did not become ready on 127.0.0.1:11434' "$work/output" &&
    grep -Fq 'synthetic server diagnostic' "$work/output" &&
    test "$(cat "$work/server-stop")" = stopped
}
check 18 'Timed-out readiness stops without downloading a model' never_ready
owned_server_cleanup() {
  run_setup guest-delayed 0 0 $'login:debian\nready-check:1\nready-check:2\nready-check:3\nollama:pull tinyllama' &&
    test "$(cat "$work/server-start")" = started &&
    test "$(cat "$work/server-stop")" = stopped &&
    grep -Fq 'ollama serve' "$work/output"
}
existing_server_unchanged() {
  run_setup guest-existing 0 0 $'login:debian\nready-check:1\nollama:pull tinyllama' &&
    test ! -e "$work/server-start" && test ! -e "$work/server-stop"
}
check 19 'Setup stops only the Ollama server it starts' owned_server_cleanup
check 20 'An existing ready Ollama server is left untouched' existing_server_unchanged
check 21 'Cached TinyLlama skips the model download' run_setup guest-cached 0 0 $'login:debian\nready-check:1'
grep -Fq 'already available locally; skipping the download' "$work/output"
check 22 'A different model or tag does not satisfy the TinyLlama check' run_setup guest-other-tag 0 0 $'login:debian\nready-check:1\nollama:pull tinyllama'
quickstart_is_reviewable() {
  local docs="$root/README.md"
  grep -Eq '^git switch --detach [a-f0-9]{40}$' "$docs" &&
    grep -Fxq 'bash -n full_ollama_setup.sh' "$docs" &&
    grep -Fxq 'cat full_ollama_setup.sh' "$docs" &&
    grep -Fxq 'bash full_ollama_setup.sh' "$docs" &&
    grep -Fq 'Android shared-storage permission is not needed' "$docs" &&
    grep -Fxq 'OLLAMA_HOST=127.0.0.1:11434 ollama serve' "$docs" &&
    ! grep -Eq 'curl[^|]*[|][[:space:]]*(bash|sh)' "$docs"
}
check 23 'Quickstart uses a reviewable revision and local-only runtime commands' quickstart_is_reviewable
mkdir "$work/inert"
cat >"$work/inert/blocked" <<'FAKE'
#!/usr/bin/bash
echo 'unexpected external command' >>"$TINY_TEST_TRACE"
exit 90
FAKE
chmod +x "$work/inert/blocked"
for command in dpkg pkg proot-distro curl sh apt-get ollama; do
  ln -s blocked "$work/inert/$command"
done
run_cli() {
  local expected=$1 actual=0
  shift
  : >"$work/trace"
  env -i HOME="$work/home" PATH="$work/inert" TINY_TEST_TRACE="$work/trace" \
    /usr/bin/bash "$script" "$@" >"$work/output" 2>&1 || actual=$?
  [[ $actual -eq $expected && ! -s "$work/trace" ]] &&
    grep -Fq 'Usage: bash full_ollama_setup.sh' "$work/output"
}
help_is_read_only() {
  run_cli 0 --help && run_cli 0 -h
}
invalid_args_do_not_install() {
  run_cli 2 --not-an-option &&
    grep -Fq 'Unexpected setup arguments' "$work/output" &&
    run_cli 2 --help unexpected
}
check 24 'Help exits without checking or modifying the environment' help_is_read_only
check 25 'Unexpected arguments cannot trigger installation' invalid_args_do_not_install
for case_name in present bootstrap missing; do
  mkdir -p "$work/check-$case_name/bin"
  cat >"$work/check-$case_name/dpkg" <<'FAKE'
#!/usr/bin/bash
[[ "$*" == '--print-architecture' ]] || exit 90
printf '%s\n' aarch64
FAKE
  chmod +x "$work/check-$case_name/dpkg"
  ln -s ../dpkg "$work/check-$case_name/bin/dpkg"
done
ln -s "$work/inert/blocked" "$work/check-present/proot-distro"
ln -s "$work/inert/blocked" "$work/check-bootstrap/pkg"
run_host_check() {
  local fixture=$1 expected=$2 clue=$3 actual=0
  : >"$work/trace"
  env -i HOME="$work/home" TERMUX__PREFIX="$work/check-$fixture" PATH="$work/check-$fixture" TINY_TEST_TRACE="$work/trace" \
    /usr/bin/bash "$script" --check >"$work/output" 2>&1 || actual=$?
  [[ $actual -eq $expected && ! -s "$work/trace" ]] &&
    grep -Fq 'Supported Termux package architecture: aarch64' "$work/output" &&
    grep -Fq "$clue" "$work/output"
}
check 26 'Host check reports existing PRoot-Distro without running it' run_host_check present 0 'available on PATH'
check 27 'Host check identifies when pkg can install missing PRoot-Distro' run_host_check bootstrap 0 'full setup can install it with pkg'
check 28 'Host check fails if neither setup prerequisite is available' run_host_check missing 1 'Neither proot-distro nor the Termux pkg command was found'
install_only_never_starts_server() {
  run_setup guest-existing 0 0 login:debian --install-only &&
    grep -Fq 'Server startup and the TinyLlama download were skipped' "$work/output" &&
    ! grep -Fq 'TinyLlama is installed' "$work/output" &&
    test ! -e "$work/server-start" && test ! -e "$work/server-stop"
}
check 29 'Install-only never starts the service or pulls the model' install_only_never_starts_server
check 30 'Install-only still stops on an Ollama installer failure' run_setup guest-installer-fails 0 44 $'login:debian\napt-get:update --error-on=any\napt-get:install -y curl\ninstaller:fixture' --install-only
unapproved_installer_stays_off() {
  run_setup guest-unapproved 0 1 login:debian &&
    grep -Fq 'review https://ollama.com/install.sh and rerun with --allow-upstream-installer' "$work/output"
}
check 31 'Missing Ollama does not run an unapproved upstream installer' unapproved_installer_stays_off
check 32 'Existing Ollama does not require upstream approval' run_setup guest-cached 0 0 $'login:debian\nready-check:1'
check_duplicate_approval() {
  run_cli 2 --allow-upstream-installer --allow-upstream-installer &&
    run_cli 2 --check --allow-upstream-installer
}
check 33 'Duplicate approval or approval with a check cannot trigger setup' check_duplicate_approval
run_outside_termux() {
  local prefix=$1 actual=0
  : >"$work/trace"
  env -i HOME="$work/home" PREFIX="$prefix" PATH="$work/inert" TINY_TEST_TRACE="$work/trace" \
    /usr/bin/bash "$script" >"$work/output" 2>&1 || actual=$?
  [[ $actual -eq 1 && ! -s "$work/trace" ]] &&
    grep -Fq 'Run this in Termux outside Debian.' "$work/output"
}
check 34 'Default setup rejects Linux without a Termux prefix before any command' run_outside_termux ""
check 35 'Default setup does not fall back to a foreign dpkg on PATH' run_outside_termux "$work/home"
mkdir "$work/bootstrap-bin" "$work/missing-bin"
cat >"$work/bootstrap-bin/pkg" <<'FAKE'
#!/usr/bin/bash
printf 'pkg:%s\n' "$*" >>"$TINY_TEST_TRACE"
case "$*" in
  'update -y') [[ $TINY_TEST_PKG_CASE != update ]] || exit 51 ;;
  'install -y proot-distro') [[ $TINY_TEST_PKG_CASE != install ]] || exit 52 ;;
  *) exit 97 ;;
esac
FAKE
chmod +x "$work/bootstrap-bin/pkg"
run_bootstrap() {
  local fixture=$1 expected=$2 clue=$3 expected_trace=$4 actual=0 bin="$work/bootstrap-bin"
  if [[ $fixture == missing ]]; then bin="$work/missing-bin"; fi
  : >"$work/trace"
  env -i HOME="$work/home" PREFIX="$work/check-present" PATH="$bin" TINY_TEST_PKG_CASE="$fixture" \
    TINY_TEST_TRACE="$work/trace" /usr/bin/bash "$script" >"$work/output" 2>&1 || actual=$?
  [[ $actual -eq $expected && $(cat "$work/trace") == "$expected_trace" ]] &&
    grep -Fq "$clue" "$work/output" && ! grep -Fq 'Checking if Debian is installed' "$work/output"
}
check 36 'Missing Termux pkg is reported before trying to bootstrap' run_bootstrap missing 1 'Termux pkg is unavailable' ""
check 37 'Termux package refresh failure stops before installing PRoot-Distro' run_bootstrap update 51 'Could not refresh Termux package lists' 'pkg:update -y'
check 38 'Termux package install failure preserves status without opening Debian' run_bootstrap install 52 'Could not install proot-distro' $'pkg:update -y\npkg:install -y proot-distro'
check 39 'Successful pkg without a PRoot-Distro binary stops setup' run_bootstrap missing-binary 1 'still not on PATH' $'pkg:update -y\npkg:install -y proot-distro'
guest_env_is_not_expanded_by_host() {
  local guest_tmp="$work/literal space and "'$dollar'
  mkdir "$guest_tmp"
  run_setup guest-literal-tmp 0 1 $'login:debian\napt-get:update --error-on=any\napt-get:install -y curl\ninstaller:fixture' &&
    grep -Fq 'did not leave an Ollama executable on PATH' "$work/output" &&
    test -z "$(find "$guest_tmp" -mindepth 1 -print -quit)"
}
guest_source_is_literal() {
  grep -Fq "guest_script <<'DEBIAN_SETUP'" "$script" &&
    grep -Fxq 'ARCH=$(dpkg --print-architecture) || exit 1' "$script" &&
    grep -Fq 'bash -c "$guest_script" tinyllama-setup "$1" "$2" "$3"' "$script"
}
check 40 'Guest staging uses its own temporary path with spaces and dollar signs' guest_env_is_not_expanded_by_host
check 41 'The Debian guest program is collected as literal shell source' guest_source_is_literal
fixture_sha=$(printf '%s\n' 'synthetic placeholder, not a script' | sha256sum)
fixture_sha=${fixture_sha%% *}
verify_matched_installer() {
  run_setup guest-pinned-good 0 1 $'login:debian\napt-get:update --error-on=any\napt-get:install -y curl\ninstaller:fixture' \
    "--installer-sha256=${fixture_sha^^}" &&
    grep -Fq 'did not leave an Ollama executable on PATH' "$work/output"
}
verify_mismatched_installer() {
  run_setup guest-pinned-wrong 0 1 $'login:debian\napt-get:update --error-on=any\napt-get:install -y curl' \
    "--installer-sha256=$(printf '%064d' 0)" &&
    grep -Fq 'installer SHA-256 does not match' "$work/output"
}
validate_installer_hash_args() {
  local actual=0 option
  for option in '--installer-sha256=fake' "--installer-sha256=$fixture_sha"; do
    : >"$work/trace"
    actual=0
    env -i HOME="$work/home" PATH="$work/inert" TINY_TEST_TRACE="$work/trace" \
      /usr/bin/bash "$script" "$option" >"$work/output" 2>&1 || actual=$?
    [[ $actual -eq 2 && ! -s "$work/trace" ]] && grep -Fq 'Error:' "$work/output" || return 1
  done
}
check 42 'A matching explicitly approved installer SHA-256 permits execution' verify_matched_installer
check 43 'An installer SHA-256 mismatch prevents execution and cleans up' verify_mismatched_installer
check 44 'Malformed or unapproved installer digests fail before setup' validate_installer_hash_args
documented_options_match_help() {
  local docs="$root/README.md" help flag
  help=$(bash "$script" --help) || return 1
  grep -Fxq 'git switch --detach 4d4276c427a226dae1f86189890752046478a502' "$docs" || return 1
  for flag in --check --install-only --allow-upstream-installer --installer-sha256=HEX; do
    grep -Fq -- "$flag" "$docs" && grep -Fq -- "$flag" <<<"$help" || return 1
  done
  grep -Fq 'Neither pins the packages or model tag' "$docs"
}
check 45 'The tested quickstart documents current options and the installer trust boundary' documented_options_match_help

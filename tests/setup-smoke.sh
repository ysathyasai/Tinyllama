#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
script=${1:-"$root/full_ollama_setup.sh"}
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/bin" "$work/home" "$work/prefix"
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
      modern-installed|check-login) printf '%s\n' ubuntu debian ;;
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
      [[ $# -eq 6 && $2 == debian && $3 == -- && $4 == bash && $5 == -c && -n $6 ]] || exit 98
      # Validate the string as shell source without executing its commands.
      bash -n -c "$6" || exit 99
    fi
    exit "$TINY_TEST_LOGIN_STATUS"
    ;;
  *) exit 97 ;;
esac
FAKE
chmod +x "$work/bin/proot-distro"

run_setup() {
  local guest=$1 login_status=$2 expected=$3 expected_trace=$4 actual=0
  : >"$work/trace"
  env -i HOME="$work/home" PREFIX="$work/prefix" PATH="$work/bin:/usr/bin:/bin" \
    TINY_TEST_DISTRO="$guest" TINY_TEST_TRACE="$work/trace" TINY_TEST_LOGIN_STATUS="$login_status" \
    bash "$script" >"$work/output" 2>&1 || actual=$?
  test "$actual" -eq "$expected" && test "$(cat "$work/trace")" = "$expected_trace"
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

printf '%s\n' '1..7'
check 1 'Debian setup failure propagates without claiming success' setup_failed
check 2 'Successful setup retains the completion instructions' setup_succeeded
check 3 'Modern lookup installs Debian when only a different alias exists' run_setup modern-missing 0 0 $'install:debian\nlogin:debian'
check 4 'Legacy Debian catalog entry does not count as installed' run_setup legacy-missing 0 0 $'install:debian\nlogin:debian'
mkdir -p "$work/prefix/var/lib/proot-distro/installed-rootfs/debian"
check 5 'Existing legacy Debian rootfs is reused' run_setup legacy-installed 0 0 login:debian
rmdir "$work/prefix/var/lib/proot-distro/installed-rootfs/debian"
check 6 'Failed modern listing stops before install or login' list_failed
check 7 'Guest commands start after a clean PRoot-Distro login separator' run_setup check-login 0 0 login:debian

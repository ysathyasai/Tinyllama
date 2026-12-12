#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
script=${1:-"$root/full_ollama_setup.sh"}
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/bin" "$work/home"
bash -n "$script"

cat >"$work/bin/proot-distro" <<'FAKE'
#!/usr/bin/env bash
case "$1" in
  list) printf '%s\n' 'Debian (stable) < debian >' ;;
  login)
    printf '%s\n' "login:$2" >>"$TINY_TEST_TRACE"
    exit "$TINY_TEST_LOGIN_STATUS"
    ;;
  *) exit 97 ;;
esac
FAKE
chmod +x "$work/bin/proot-distro"

run_setup() {
  local expected=$1 actual=0
  : >"$work/trace"
  env -i HOME="$work/home" PATH="$work/bin:/usr/bin:/bin" \
    TINY_TEST_TRACE="$work/trace" TINY_TEST_LOGIN_STATUS="$expected" \
    bash "$script" >"$work/output" 2>&1 || actual=$?
  test "$actual" -eq "$expected" && test "$(cat "$work/trace")" = "login:debian"
}

printf '%s\n' '1..2'
if ! run_setup 17 || grep -q 'ALL DONE' "$work/output" || ! grep -q 'Debian setup did not complete' "$work/output"; then
  printf '%s\n' 'not ok 1 - Debian setup failure propagates without claiming success'
  cat "$work/output"
  exit 1
fi
printf '%s\n' 'ok 1 - Debian setup failure propagates without claiming success'
if ! run_setup 0 || ! grep -q 'ALL DONE' "$work/output"; then
  printf '%s\n' 'not ok 2 - Successful setup retains the completion instructions'
  cat "$work/output"
  exit 1
fi
printf '%s\n' 'ok 2 - Successful setup retains the completion instructions'

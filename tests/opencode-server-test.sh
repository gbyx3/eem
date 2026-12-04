#!/usr/bin/env bash

set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
unset OC_HOST OC_PORT OPENCODE_PASSWORD
source "$ROOT/env-manager.sh" <<< 'E'
test_dir=$(mktemp -d) || exit 1
trap '_em_oc_active && kill "$_EM_OC_PID" 2>/dev/null || :; rm -rf -- "$test_dir"' EXIT
export TMPDIR=$test_dir
export PATH=$test_dir:$PATH

check() {
  if ! "$@"; then
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
  fi
}

reject() {
  if "$@" >/dev/null 2>&1; then
    printf 'FAIL: expected rejection from %s\n' "$1" >&2
    exit 1
  fi
}

wait_for_stub() {
  local attempt count
  for ((attempt=0; attempt<50; attempt++)); do
    if [[ -f $test_dir/started ]]; then
      count=$(grep -c '^stub event$' "$test_dir/started")
      [[ $count == "$1" ]] && return 0
    fi
    sleep 0.1
  done
  return 1
}

# All commands that could inspect the host or launch OpenCode are stubs.
cat > "$test_dir/ip" <<'STUB'
#!/usr/bin/env bash
if [[ ${TEST_IP_SOURCE-} == interface ]]; then
  printf '1: tailscale0    inet 192.0.2.10/32 scope global\n'
else
  exit 1
fi
STUB
cat > "$test_dir/tailscale" <<'STUB'
#!/usr/bin/env bash
if [[ ${TEST_IP_SOURCE-} == cli ]]; then
  printf '192.0.2.11\n'
else
  exit 1
fi
STUB
cat > "$test_dir/ss" <<'STUB'
#!/usr/bin/env bash
case ${TEST_LISTEN_MODE-} in
  busy) printf 'LISTEN 0 128 *:12345 *:*\n' ;;
  unavailable) exit 2 ;;
  tracked)
    if kill -0 "$TEST_LISTEN_PID" 2>/dev/null; then
      printf 'LISTEN 0 128 *:12345 *:* users:(("stub",pid=%s,fd=1))\n' "$TEST_LISTEN_PID"
    fi
    ;;
esac
STUB
cat > "$test_dir/opencode" <<'STUB'
#!/usr/bin/env bash
[[ $* == 'serve --hostname 127.0.0.1 --port 12345' && -n ${OPENCODE_PASSWORD-} ]] || exit 1
printf '%s\n' 'stub event' >> "$TMPDIR/started"
printf 'raw process output must not be logged\n'
exec sleep 30
STUB
chmod +x "$test_dir"/{ip,tailscale,ss,opencode} || exit 1

check test "$(TEST_IP_SOURCE=interface _em_oc_default_host)" = 192.0.2.10
check test "$(TEST_IP_SOURCE=cli _em_oc_default_host)" = 192.0.2.11
check test "$(_em_oc_default_host)" = 0.0.0.0
reject _em_oc_run start
reject _em_oc_ipv4 256.0.0.1
reject _em_oc_valid_port 65536
reject _em_oc_valid_port 0123

# Drive the actual submenu using a generated dummy value, never a stored secret.
dummy="test-only-$RANDOM"
env_manager > "$test_dir/menu" <<EOF
6
1
127.0.0.1
12345
$dummy

b
e
EOF
check test "$OC_HOST" = 127.0.0.1
check test "$OC_PORT" = 12345
check test "$OPENCODE_PASSWORD" = "$dummy"
check grep -q 'OPENCODE_PASSWORD=\*\*\*\*\*\*\*\*' <<< "$(_em_list)"
reject grep -Fq -- "$dummy" "$test_dir/menu"

export TEST_LISTEN_MODE=busy
reject _em_oc_run start
export TEST_LISTEN_MODE=unavailable
reject _em_oc_run start
unset TEST_LISTEN_MODE
check _em_oc_run start
first_pid=$_EM_OC_PID
check _em_oc_active
check wait_for_stub 1
reject _em_oc_run start
export TEST_LISTEN_MODE=busy
reject _em_oc_run restart
check _em_oc_active
check test "$_EM_OC_PID" = "$first_pid"
export TEST_LISTEN_MODE=tracked TEST_LISTEN_PID=$first_pid
check _em_oc_run restart
check _em_oc_active
check wait_for_stub 2
reject kill -0 "$first_pid"
for log in "$test_dir"/eem-opencode.*; do
  check test "$(stat -c '%a' "$log" 2>/dev/null || stat -f '%Lp' "$log")" = 600
  reject grep -Eq 'raw process output|test-only-' "$log"
done
printf 'OpenCode server tests passed.\n'

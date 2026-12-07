#!/usr/bin/env bash

set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
unset OC_HOST OC_PORT OPENCODE_PASSWORD
source "$ROOT/env-manager.sh" <<< 'E'
test_dir=$(mktemp -d) || exit 1
trap '_em_oc_active && kill -KILL "$_EM_OC_PID" 2>/dev/null || :;
      [[ -z ${other_pid-} ]] || kill "$other_pid" 2>/dev/null || :;
      rm -rf -- "$test_dir"' EXIT
export TMPDIR=$test_dir
export PATH=$test_dir:$PATH

check() {
  if ! "$@"; then
    printf 'FAIL at line %s: %s\n' "${BASH_LINENO[0]}" "$1" >&2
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
printf '%s\n' "$PWD" "${REX_ENVIRONMENT-}" "$PATH" > "$TMPDIR/server-context"
printf '%s\n' 'stub event' >> "$TMPDIR/started"
printf 'raw process output must not be logged\n'
if [[ ${TEST_IGNORE_TERM-} == yes ]]; then
  trap '' TERM
  printf 'signals ready\n' > "$TMPDIR/signals"
fi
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

_em_oc_screen > "$test_dir/lamp"
check grep -Fxq '[Not configured]' "$test_dir/lamp"
reject grep -Fq -- $'\033[' "$test_dir/lamp"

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
NO_COLOR= _em_oc_screen > "$test_dir/lamp"
check grep -Fxq '[Stopped] 127.0.0.1:12345' "$test_dir/lamp"
reject grep -Fq -- "$dummy" "$test_dir/lamp"

export TEST_LISTEN_MODE=busy
reject _em_oc_run start
export TEST_LISTEN_MODE=unavailable
reject _em_oc_run start
unset TEST_LISTEN_MODE
check _em_oc_run start
first_pid=$_EM_OC_PID
check _em_oc_active
check wait_for_stub 1
_em_oc_screen > "$test_dir/lamp"
check grep -Fxq '[Running] 127.0.0.1:12345' "$test_dir/lamp"
reject grep -Fq -- "$dummy" "$test_dir/lamp"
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
second_pid=$_EM_OC_PID
second_log=$_EM_OC_LOG
env_manager > "$test_dir/stop" <<'EOF'
6
4

b
e
EOF
reject kill -0 "$second_pid"
check test -z "${_EM_OC_PID-}"
check grep -Fq "Stopped child PID $second_pid" "$second_log"
check grep -Fq '[Stopped] 127.0.0.1:12345' "$test_dir/stop"
reject _em_oc_stop

# Test the renderer with a simulated colour-capable terminal.
(
  _EM_UI_ACTIVE=1
  _em_oc_use_colour() { [[ ! -v NO_COLOR ]]; }
  unset NO_COLOR
  _em_oc_screen > "$test_dir/lamp"
  check grep -Fq -- $'\033[31m●\033[0m Stopped' "$test_dir/lamp"
  unset OPENCODE_PASSWORD
  _em_oc_screen > "$test_dir/lamp"
  check grep -Fq -- $'\033[33m●\033[0m Not configured' "$test_dir/lamp"
  _em_oc_active() { return 0; }
  _EM_OC_HOST=127.0.0.1 _EM_OC_PORT=12345
  _em_oc_screen > "$test_dir/lamp"
  check grep -Fq -- $'\033[32m●\033[0m Running 127.0.0.1:12345' "$test_dir/lamp"
  NO_COLOR= _em_oc_screen > "$test_dir/lamp"
  check grep -Fq -- '[Running] 127.0.0.1:12345' "$test_dir/lamp"
  reject grep -Fq -- $'\033[32m' "$test_dir/lamp"
) || exit 1

unset TEST_LISTEN_MODE TEST_LISTEN_PID
export TEST_IGNORE_TERM=yes
check _em_oc_run start
check wait_for_stub 3
killed_pid=$_EM_OC_PID
killed_log=$_EM_OC_LOG
for ((attempt=0; attempt<50; attempt++)); do
  [[ -f $test_dir/signals ]] && break
  sleep 0.1
done
check test -f "$test_dir/signals"
sleep 30 </dev/null >/dev/null 2>&1 &
other_pid=$!
check _em_oc_stop > "$test_dir/stop"
check kill -0 "$other_pid"
kill "$other_pid"
wait "$other_pid" 2>/dev/null || :
unset other_pid
reject kill -0 "$killed_pid"
check test -z "${_EM_OC_PID-}"
check grep -Fq 'sending SIGKILL' "$test_dir/stop"
check grep -Fq "Sending SIGKILL to child PID $killed_pid" "$killed_log"

for log in "$test_dir"/eem-opencode.*; do
  check test "$(stat -c '%a' "$log" 2>/dev/null || stat -f '%Lp' "$log")" = 600
  reject grep -Eq 'raw process output|test-only-' "$log"
done

cp -- "$test_dir/opencode" "$test_dir/original-stub"
# Interactive startup files can shadow `type`. Simulate a wrapper that works
# at the prompt but refuses to run in a command substitution.
cat > "$test_dir/probe.bash" <<'PROBE'
export PATH="$TMPDIR:$PROBE_PATH:"
type() { [[ $BASH_SUBSHELL == 0 ]] && builtin type "$@"; }
type -P opencode >/dev/null || exit 1
[[ $(builtin type -P opencode) == "$TMPDIR/opencode" ]] || exit 1
OC_HOST=127.0.0.1 OC_PORT=12345 OPENCODE_PASSWORD="test-only-$RANDOM"
source "$PROBE_SOURCE" <<'MENU'
6
2

b
e
MENU
[[ ${_EM_OC_PID-} =~ ^[0-9]+$ ]] || exit 1
wait "$_EM_OC_PID"
exit
PROBE
sed 's/^exec sleep 30$/exit 0/' "$test_dir/opencode" > "$test_dir/immediate"
cp -- "$test_dir/immediate" "$test_dir/opencode"
check env -i HOME="$test_dir" TMPDIR="$test_dir" TERM=dumb PATH="$PATH" \
  PROBE_PATH="$PATH" PROBE_SOURCE="$ROOT/env-manager.sh" \
  "$BASH" --noprofile --rcfile "$test_dir/probe.bash" -i </dev/null > "$test_dir/probe-output" 2>&1
check wait_for_stub 4
check grep -Fq 'OpenCode child PID:' "$test_dir/probe-output"
cp -- "$test_dir/original-stub" "$test_dir/opencode"

unset TEST_IGNORE_TERM
mkdir -- "$test_dir/project with spaces" || exit 1
original_pwd=$PWD
original_path=$PATH
HOME=$test_dir env_manager > "$test_dir/context-menu" <<'EOF'
6
5
Development Label
~/project with spaces

b
e
EOF
check test "$REX_ENVIRONMENT" = 'Development Label'
check test "$OPENCODE_PATH" = '~/project with spaces'
check grep -Fxq 'REX_ENVIRONMENT: Development Label' "$test_dir/context-menu"
check grep -Fxq 'PATH (working directory): ~/project with spaces' "$test_dir/context-menu"
reject grep -Fq -- "$dummy" "$test_dir/context-menu"
OPENCODE_PATH="$test_dir/missing" _em_oc_run start > "$test_dir/context-error" 2>&1 && exit 1
check grep -Fq 'working directory does not exist or cannot be entered' "$test_dir/context-error"
HOME=$test_dir _em_oc_run start || exit 1
check wait_for_stub 5
mapfile -t context < "$test_dir/server-context"
check test "${context[0]}" = "$test_dir/project with spaces"
check test "${context[1]}" = 'Development Label'
check test "${context[2]}" = "$original_path"
check test "$PWD" = "$original_pwd"
check test "$PATH" = "$original_path"
previous=$_EM_OC_PID
OPENCODE_PATH="$test_dir/missing" _em_oc_run restart > "$test_dir/context-error" 2>&1 && exit 1
check _em_oc_active
check test "$_EM_OC_PID" = "$previous"
check _em_oc_stop
printf 'OpenCode server tests passed.\n'

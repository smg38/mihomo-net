#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TEST_ROOT="$(mktemp -d)"
trap 'rm -rf "$TEST_ROOT"' EXIT

mkdir -p "$TEST_ROOT/project/cmd" "$TEST_ROOT/project/deploy/lib" \
    "$TEST_ROOT/project/build/instances" "$TEST_ROOT/project/build/D" \
    "$TEST_ROOT/project/build/D2" "$TEST_ROOT/project/build/D3" "$TEST_ROOT/home"
cp "$PROJECT_ROOT/cmd/connect.sh" "$TEST_ROOT/project/cmd/connect.sh"
cp "$PROJECT_ROOT/deploy/lib/env.sh" "$TEST_ROOT/project/deploy/lib/env.sh"

for entry in "D:2222" "D2:2244" "D3:2233"; do
    instance="${entry%%:*}"
    port="${entry#*:}"
    printf 'TUNNEL_C_HOST=127.0.0.1\nTUNNEL_C_USER=test\nTUNNEL_C_PORT=22\nTUNNEL_REMOTE_PORT=%s\n' \
        "$port" > "$TEST_ROOT/project/build/$instance/D-config"
done
printf 'INFO="Тест 1"\nTUNNEL_REMOTE_PORT=2244\n' \
    > "$TEST_ROOT/project/build/instances/D2.env"
printf 'INFO="Тест 2"\nTUNNEL_REMOTE_PORT=2233\n' \
    > "$TEST_ROOT/project/build/instances/D3.env"

export HOME="$TEST_ROOT/home"
export CONNECT_MARKER="$TEST_ROOT/target-called"
export SSH_CALLS_FILE="$TEST_ROOT/ssh-calls"
ssh() {
    printf '%s\n' "$*" >> "$SSH_CALLS_FILE"
    if [[ "$*" == *"ss -H -ltn"* ]]; then
        if [[ -n "${MOCK_SSH_FAILURE:-}" ]]; then
            echo "ssh: simulated connection timeout" >&2
            return 255
        fi
        if [[ "$*" == *"sport = :"* ]]; then
            [[ "$*" == *"sport = :${MOCK_MISSING:-}"* && -n "${MOCK_MISSING:-}" ]] && return 0
            printf 'LISTEN\n'
            return 0
        fi
        for port in 2222 2244 2233; do
            [[ "$port" == "${MOCK_MISSING:-}" ]] && continue
            printf 'LISTEN 0 128 0.0.0.0:%s 0.0.0.0:*\n' "$port"
        done
        return 0
    fi
    : > "$CONNECT_MARKER"
    if [[ -n "${MOCK_MISSING:-}" && "$*" == *"-p $MOCK_MISSING"* ]]; then
        echo "ssh: simulated tunnel connection refused" >&2
        return 255
    fi
    return 0
}
export -f ssh

: > "$SSH_CALLS_FILE"
MOCK_MISSING=2244
export MOCK_MISSING
if output=$("$TEST_ROOT/project/cmd/connect.sh" check 2>&1); then
    echo "check should fail when an instance port is absent" >&2
    exit 1
fi
[[ "$output" == *"D        2222"* && "$output" == *"РАБОТАЕТ"* ]]
[[ "$output" == *"D2       2244"* && "$output" == *"НЕТ"* && "$output" == *"Тест 1"* ]]
[[ "$output" == *"D3       2233"* && "$output" == *"РАБОТАЕТ"* && "$output" == *"Тест 2"* ]]
d2_line=$(printf '%s\n' "$output" | grep '^D2')
d3_line=$(printf '%s\n' "$output" | grep '^D3')
export LC_ALL=C.UTF-8
[[ "${d2_line:35}" == "Тест 1" ]]
[[ "${d3_line:35}" == "Тест 2" ]]
[[ $(wc -l < "$SSH_CALLS_FILE") -eq 1 ]]

MOCK_MISSING=""
export MOCK_MISSING
: > "$SSH_CALLS_FILE"
"$TEST_ROOT/project/cmd/connect.sh" --check >/dev/null
[[ $(wc -l < "$SSH_CALLS_FILE") -eq 1 ]]

MOCK_SSH_FAILURE=1
export MOCK_SSH_FAILURE
: > "$SSH_CALLS_FILE"
if output=$("$TEST_ROOT/project/cmd/connect.sh" --check 2>&1); then
    echo "check should fail when its SSH probe fails" >&2
    exit 1
fi
[[ "$output" == *"D3       2233"* && "$output" == *"ОШИБКА SSH"* ]]
[[ "$output" == *"ssh: simulated connection timeout"* ]]
[[ $(wc -l < "$SSH_CALLS_FILE") -eq 1 ]]
unset MOCK_SSH_FAILURE

MOCK_MISSING=2244
export MOCK_MISSING
: > "$SSH_CALLS_FILE"
if output=$("$TEST_ROOT/project/cmd/connect.sh" D2 true 2>&1); then
    echo "connect should fail when its tunnel port is absent" >&2
    exit 1
fi
[[ "$output" == *"порт 2244 на сервере C"* && ! -e "$CONNECT_MARKER" ]]
[[ $(wc -l < "$SSH_CALLS_FILE") -eq 1 ]]

MOCK_MISSING=""
export MOCK_MISSING
: > "$SSH_CALLS_FILE"
"$TEST_ROOT/project/cmd/connect.sh" D2 true >/dev/null
[[ -e "$CONNECT_MARKER" && $(wc -l < "$SSH_CALLS_FILE") -eq 2 ]]

echo "connect check tests passed"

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
ssh() {
    if [[ "$*" == *"ss -H -ltn"* ]]; then
        [[ -n "${MOCK_MISSING:-}" && "$*" == *"sport = :$MOCK_MISSING"* ]] && return 0
        printf 'LISTEN\n'
        return 0
    fi
    : > "$CONNECT_MARKER"
}
export -f ssh

MOCK_MISSING=2244
export MOCK_MISSING
if output=$("$TEST_ROOT/project/cmd/connect.sh" check 2>&1); then
    echo "check should fail when an instance port is absent" >&2
    exit 1
fi
[[ "$output" == *"D        2222"* && "$output" == *"РАБОТАЕТ"* ]]
[[ "$output" == *"D2       2244"* && "$output" == *"НЕТ"* && "$output" == *"Тест 1"* ]]
[[ "$output" == *"D3       2233"* && "$output" == *"РАБОТАЕТ"* && "$output" == *"Тест 2"* ]]

MOCK_MISSING=""
export MOCK_MISSING
"$TEST_ROOT/project/cmd/connect.sh" --check >/dev/null

MOCK_MISSING=2244
export MOCK_MISSING
if output=$("$TEST_ROOT/project/cmd/connect.sh" D2 true 2>&1); then
    echo "connect should fail when its tunnel port is absent" >&2
    exit 1
fi
[[ "$output" == *"порт 2244 на сервере C"* && ! -e "$CONNECT_MARKER" ]]

echo "connect check tests passed"

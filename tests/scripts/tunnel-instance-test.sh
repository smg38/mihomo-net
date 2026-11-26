#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
source "$PROJECT_ROOT/scripts/build-servers.sh"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
INSTANCE_DIR="$tmp_dir"
TUNNEL_KEY=/root/.ssh/id_ed25519_tunnel

printf 'IP_D=192.0.2.2\n' > "$INSTANCE_DIR/D2.env"
resolved_key="$(resolve_tunnel_key_path D2)"
[[ "$resolved_key" == /root/.ssh/id_ed25519_tunnel_D2 ]]

cat > "$tmp_dir/tunnel.env" <<EOF
TUNNEL_KEY=$resolved_key
TUNNEL_C_PORT=22
TUNNEL_REMOTE_PORT=2244
TUNNEL_C_USER=root
TUNNEL_C_HOST=192.0.2.3
EOF
"$PROJECT_ROOT/scripts/templater.sh" -e "$tmp_dir/tunnel.env" \
    -o "$tmp_dir/tunnel.service" "$PROJECT_ROOT/template/tunnel.service.j3"
grep -Fq 'ExecStart=/usr/bin/ssh -i /root/.ssh/id_ed25519_tunnel_D2 ' "$tmp_dir/tunnel.service"

printf 'TUNNEL_KEY=/custom/tunnel-key\n' >> "$INSTANCE_DIR/D2.env"
TUNNEL_KEY=/custom/tunnel-key
[[ "$(resolve_tunnel_key_path D2)" == /custom/tunnel-key ]]

TUNNEL_KEY=/root/.ssh/id_ed25519_tunnel
[[ "$(resolve_tunnel_key_path D)" == /root/.ssh/id_ed25519_tunnel ]]

REMOTE_USER=root
IP_D=192.0.2.118
IP_C=192.0.2.3
TUNNEL_C_HOST="$IP_C"
TUNNEL_C_USER=root
TUNNEL_REMOTE_PORT=2233
DIRECT_UP=true
C_UP=false

mock_ssh() {
    local target="$1"
    shift
    case "$target" in
        root@192.0.2.118) [[ "$DIRECT_UP" == true ]] || return 255 ;;
        root@192.0.2.3) [[ "$C_UP" == true ]] || return 255 ;;
        *) return 255 ;;
    esac
    if [[ "${1-}" == *"export PATH="* ]]; then
        printf 'user=root\nsudo=no\nsystemctl=yes\nsha256sum=yes\ninstall=yes\nnginx=no\n'
        return 0
    fi
    [[ "${1-}" == ss\ * ]] && return 1
    return 0
}

SSH=(mock_ssh)
_v_errors=0
validate_connectivity D >/dev/null 2>&1
[[ "$_v_errors" == 0 ]] || { echo "direct D access should not require C SSH" >&2; exit 1; }

DIRECT_UP=false
C_UP=true
_v_errors=0
validate_connectivity D >/dev/null 2>&1
[[ "$_v_errors" == 0 ]] || { echo "C route should remain available when D is not direct" >&2; exit 1; }

DIRECT_UP=false
C_UP=false
_v_errors=0
if validate_connectivity D >/dev/null 2>&1; then
    echo "validation should fail when neither direct D nor C is reachable" >&2
    exit 1
fi

echo "tunnel instance tests passed"

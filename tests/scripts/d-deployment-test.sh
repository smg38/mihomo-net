#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
source "$PROJECT_ROOT/scripts/build-servers.sh"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

BUILD_DIR="$tmp_dir/build"
D_BUILD_DIR="$BUILD_DIR/D3"
mkdir -p "$BUILD_DIR/C" "$D_BUILD_DIR"
printf 'geosite\n' > "$BUILD_DIR/C/GeoSite.dat"
printf 'geoip\n' > "$BUILD_DIR/C/geoip.metadb"
printf '1.1.1.0/24\n' > "$BUILD_DIR/C/cn_cidr.txt"
printf 'not a CIDR list\n' > "$D_BUILD_DIR/ru_cidr.txt"
RU_CIDR_URL=https://invalid.example/ru.txt

CURL_URLS=()
curl() {
    local output="" url=""
    while (($#)); do
        case "$1" in
            -o) output="$2"; shift 2 ;;
            *) url="$1"; shift ;;
        esac
    done
    CURL_URLS+=("$url")
    if [[ "$url" == "$RU_CIDR_URL" ]]; then
        printf '<html>not a CIDR list</html>\n' > "$output"
        return 0
    fi
    [[ "$url" == "https://raw.githubusercontent.com/ipverse/rir-ip/master/country/ru/ipv4-aggregated.txt" ]] \
        || return 22
    printf '# Russia\n2.56.24.0/22\n5.1.41.0/24\n' > "$output"
}

ensure_geodata_d >/dev/null
[[ "${CURL_URLS[0]}" == "$RU_CIDR_URL" ]]
[[ "${CURL_URLS[1]}" == "https://raw.githubusercontent.com/ipverse/rir-ip/master/country/ru/ipv4-aggregated.txt" ]]
cidr_file_has_entries "$D_BUILD_DIR/ru_cidr.txt"
grep -q '^2\.56\.24\.0/22$' "$D_BUILD_DIR/ru_cidr.txt"

TUNNEL_KEY_LOCAL="$tmp_dir/tunnel.key"
printf 'ssh-ed25519 AAAA test-key\n' > "$TUNNEL_KEY_LOCAL.pub"
TUNNEL_REMOTE_PORT=2233
TUNNEL_C_USER=root
TUNNEL_C_HOST=192.0.2.3
IP_C="$TUNNEL_C_HOST"
REMOTE_USER=root
_remote_prefix() { printf ''; }
sleep() { :; }

SSH_CALLS=0
# The function is called indirectly through the SSH command array.
# shellcheck disable=SC2317
mock_ssh() {
    SSH_CALLS=$((SSH_CALLS + 1))
    [[ "$1" == "root@192.0.2.3" ]]
    [[ "$2" == *"authorized_keys"* ]]
    [[ "$SSH_CALLS" -ge 3 ]]
}
SSH=(mock_ssh)
authorize_tunnel_key_on_c >/dev/null
[[ "$SSH_CALLS" -eq 3 ]]

SSH_CALLS=0
# shellcheck disable=SC2317
mock_ssh() {
    SSH_CALLS=$((SSH_CALLS + 1))
    return 255
}
if authorize_tunnel_key_on_c >/dev/null 2>&1; then
    echo "tunnel key authorization should fail when C remains unreachable" >&2
    exit 1
fi
[[ "$SSH_CALLS" -eq 3 ]]

echo "D deployment tests passed"

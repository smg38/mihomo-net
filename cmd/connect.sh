#!/bin/bash
# =============================================================================
# подключение к удаленному серверу через SSH-туннель (через C)
# =============================================================================
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_ROOT/deploy/lib/env.sh"

valid_port() {
    [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

check_tunnel_port() {
    local host="$1" user="$2" ssh_port="$3" remote_port="$4" listener
    listener=$(ssh -p "$ssh_port" \
        -o BatchMode=yes -o ConnectTimeout=10 \
        -o StrictHostKeyChecking=accept-new \
        "$user@$host" \
        "ss -H -ltn 'sport = :$remote_port'" 2>/dev/null) || return 2
    [[ -n "$listener" ]]
}

check_all_tunnels() {
    local -a instance_ids=(D)
    local instance_file instance_id config_file info remote_port tunnel_host tunnel_user tunnel_port
    local INFO TUNNEL_REMOTE_PORT TUNNEL_C_HOST TUNNEL_C_USER TUNNEL_C_PORT
    local status check_status errors=0

    for instance_file in "$PROJECT_ROOT"/build/instances/*.env; do
        [[ -f "$instance_file" && "$instance_file" != *.keys.env ]] || continue
        instance_id="${instance_file##*/}"
        instance_id="${instance_id%.env}"
        [[ "$instance_id" =~ ^[A-Za-z0-9][A-Za-z0-9_]*$ && "$instance_id" != D ]] || continue
        instance_ids+=("$instance_id")
    done

    printf '%-8s %-8s %-16s %s\n' "Инстанс" "Порт" "Статус" "INFO"
    printf '%-8s %-8s %-16s %s\n' "--------" "--------" "----------------" "----"

    for instance_id in "${instance_ids[@]}"; do
        INFO=""
        TUNNEL_REMOTE_PORT=""
        TUNNEL_C_HOST=""
        TUNNEL_C_USER=""
        TUNNEL_C_PORT=""
        instance_file="$PROJECT_ROOT/build/instances/$instance_id.env"
        if [[ -f "$instance_file" ]]; then
            if ! load_env_file "$instance_file"; then
                printf '%-8s %-8s %-16s %s\n' "$instance_id" "-" "ОШИБКА" "не удалось прочитать INFO/порт"
                errors=$((errors + 1))
                continue
            fi
        fi
        info="${INFO:-$instance_id}"
        remote_port="${TUNNEL_REMOTE_PORT:-}"

        tunnel_host=""
        tunnel_user="root"
        tunnel_port="22"
        config_file="$PROJECT_ROOT/build/$instance_id/D-config"
        if [[ -f "$config_file" ]] && load_env_file "$config_file"; then
            tunnel_host="${TUNNEL_C_HOST:-}"
            tunnel_user="${TUNNEL_C_USER:-root}"
            tunnel_port="${TUNNEL_C_PORT:-22}"
            remote_port="${TUNNEL_REMOTE_PORT:-$remote_port}"
        else
            printf '%-8s %-8s %-16s %s\n' "$instance_id" "${remote_port:--}" "НЕТ КОНФИГА" "$info"
            errors=$((errors + 1))
            continue
        fi

        if ! valid_port "$remote_port"; then
            status="ОШИБКА ПОРТА"
            errors=$((errors + 1))
        elif [[ -z "$tunnel_host" ]]; then
            status="ОШИБКА КОНФИГА"
            errors=$((errors + 1))
        elif check_tunnel_port "$tunnel_host" "$tunnel_user" "$tunnel_port" "$remote_port"; then
            status="РАБОТАЕТ"
        else
            check_status=$?
            if (( check_status == 1 )); then
                status="НЕТ"
                errors=$((errors + 1))
            else
                status="ОШИБКА SSH"
                errors=$((errors + 1))
            fi
        fi

        printf '%-8s %-8s %-16s %s\n' "$instance_id" "${remote_port:--}" "$status" "$info"
    done

    (( errors == 0 ))
}

if [[ "${1:-}" == check || "${1:-}" == --check ]]; then
    [[ $# -eq 1 ]] || { echo "Режим check не принимает дополнительных аргументов" >&2; exit 2; }
    check_all_tunnels
    exit $?
fi

#  в первом параметре указываем имя экземпляра (D, D2, ...)
INSTANCE_ID="${1:-D2}"
[[ "$INSTANCE_ID" =~ ^[A-Za-z0-9][A-Za-z0-9_]*$ ]] || {
    echo "Недопустимый ID экземпляра: $INSTANCE_ID" >&2
    exit 1
}
#  в остальных параметрах указываем команду для выполнения на удаленном сервере
REMOTE_CMD=("${@:2}")
if ((${#REMOTE_CMD[@]} == 0)); then
    REMOTE_CMD=(bash -l)
fi
#  загружаем параметры экземпляра из build/instances/<INSTANCE_ID>.env
INSTANCE_ENV="$PROJECT_ROOT/build/${INSTANCE_ID}/D-config"
load_env_file "$INSTANCE_ENV" || { echo "Не удалось загрузить $INSTANCE_ENV"; exit 1; }

 tunnel_host="${TUNNEL_C_HOST:?TUNNEL_C_HOST не задан в $INSTANCE_ENV}"
 tunnel_user="${TUNNEL_C_USER:-root}"
 tunnel_port="${TUNNEL_C_PORT:-22}"
 remote_port="${TUNNEL_REMOTE_PORT:-2222}"
 jump_user="${JUMP_D_USER:-root}"
 if ! valid_port "$remote_port"; then
     echo "Недопустимый порт туннеля для $INSTANCE_ID: $remote_port" >&2
     exit 1
 fi

 if check_tunnel_port "$tunnel_host" "$tunnel_user" "$tunnel_port" "$remote_port"; then
     :
 else
     check_status=$?
     if (( check_status == 1 )); then
         echo "SSH-туннель для $INSTANCE_ID не работает: порт $remote_port на сервере C ($tunnel_host) не слушает." >&2
         echo "Проверьте состояние туннеля на сервере $INSTANCE_ID и параметр TUNNEL_REMOTE_PORT." >&2
         exit 1
     fi
     echo "Не удалось проверить SSH-туннель для $INSTANCE_ID на сервере C ($tunnel_host)." >&2
     echo "Проверьте SSH-доступ к серверу C и наличие команды ss." >&2
     exit 1
 fi

 ssh_dir="${HOME:-/root}/.ssh"
 known_hosts_file="$ssh_dir/known_hosts_mihomo_${INSTANCE_ID}"
 terminal_type="${TERM:-}"
 [[ -n "$terminal_type" && "$terminal_type" != dumb ]] || terminal_type=xterm-256color
 mkdir -p "$ssh_dir"
 chmod 700 "$ssh_dir"

 proxy="ssh -p $tunnel_port -o BatchMode=yes -o StrictHostKeyChecking=accept-new $tunnel_user@$tunnel_host -W %h:%p"
 ssh_via_c=(ssh -tt -o BatchMode=yes -o ConnectTimeout=10 \
     -o StrictHostKeyChecking=accept-new \
     -o "UserKnownHostsFile=$known_hosts_file" \
     -o "HostKeyAlias=mihomo-$INSTANCE_ID" \
     -o "ProxyCommand=$proxy" -p "$remote_port")
 target_D="${jump_user}@localhost"
SSH_D=("${ssh_via_c[@]}")

echo "Подключение к удаленному серверу $INSTANCE_ID через SSH-туннель (через C)"
#echo "может занять некоторое время, особенно если это первый раз,"
#echo "когда вы подключаетесь к этому серверу."
echo "Пожалуйста, подождите, пока соединение устанавливается..."
TERM="$terminal_type" "${SSH_D[@]}" "$target_D" "${REMOTE_CMD[@]}"
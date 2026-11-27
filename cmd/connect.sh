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
        "ss -H -ltn 'sport = :$remote_port'") || return 2
    [[ -n "$listener" ]]
}

check_all_tunnels() {
    local -a instance_ids=(D) probe_ids=()
    local -A infos=() ports=() statuses=() listening_ports=()
    local instance_file instance_id config_file info remote_port tunnel_host tunnel_user tunnel_port
    local INFO TUNNEL_REMOTE_PORT TUNNEL_C_HOST TUNNEL_C_USER TUNNEL_C_PORT
    local status errors=0 probe_host="" probe_user="" probe_port="" listeners

    display_width() {
        local LC_ALL=C.UTF-8
        local text="$1" i
        local width=0

        for (( i=0; i<${#text}; i++)); do
            (( width++ ))
        done
        printf '%d' "$width"
    }

    pad_field() {
        local LC_ALL=C.UTF-8
        local text="$1" width="$2" padding
        padding=$(( width - $(display_width "$text") ))
        printf '%s' "$text"
        if (( padding > 0)); then
            printf '%*s' "$padding" ""
        fi
    }

    print_table_row() {
        local LC_ALL=C.UTF-8
        pad_field "$1" 8
        printf ' '
        pad_field "$2" 8
        printf ' '
        pad_field "$3" 16
        printf ' %s\n' "$4"
    }

    for instance_file in "$PROJECT_ROOT"/build/instances/*.env; do
        [[ -f "$instance_file" && "$instance_file" != *.keys.env ]] || continue
        instance_id="${instance_file##*/}"
        instance_id="${instance_id%.env}"
        [[ "$instance_id" =~ ^[A-Za-z0-9][A-Za-z0-9_]*$ && "$instance_id" != D ]] || continue
        instance_ids+=("$instance_id")
    done

    print_table_row "Инстанс" "Порт" "Статус" "INFO"
    print_table_row "--------" "--------" "----------------" "----"

    for instance_id in "${instance_ids[@]}"; do
        INFO=""
        TUNNEL_REMOTE_PORT=""
        TUNNEL_C_HOST=""
        TUNNEL_C_USER=""
        TUNNEL_C_PORT=""
        instance_file="$PROJECT_ROOT/build/instances/$instance_id.env"
        if [[ -f "$instance_file" ]]; then
            if ! load_env_file "$instance_file"; then
                infos["$instance_id"]="не удалось прочитать INFO/порт"
                ports["$instance_id"]="-"
                statuses["$instance_id"]="ОШИБКА"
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
            infos["$instance_id"]="$info"
            ports["$instance_id"]="${remote_port:--}"
            statuses["$instance_id"]="НЕТ КОНФИГА"
            errors=$((errors + 1))
            continue
        fi

        if ! valid_port "$remote_port"; then
            status="ОШИБКА ПОРТА"
            errors=$((errors + 1))
        elif [[ -z "$tunnel_host" ]]; then
            status="ОШИБКА КОНФИГА"
            errors=$((errors + 1))
        elif [[ -z "$probe_host" ]]; then
            probe_host="$tunnel_host"
            probe_user="$tunnel_user"
            probe_port="$tunnel_port"
            probe_ids+=("$instance_id")
            ports["$instance_id"]="$remote_port"
            infos["$instance_id"]="$info"
            continue
        elif [[ "$tunnel_host" != "$probe_host" || "$tunnel_user" != "$probe_user" || "$tunnel_port" != "$probe_port" ]]; then
            status="ОШИБКА C"
            errors=$((errors + 1))
        else
            probe_ids+=("$instance_id")
            ports["$instance_id"]="$remote_port"
            infos["$instance_id"]="$info"
            continue
        fi

        ports["$instance_id"]="${remote_port:--}"
        infos["$instance_id"]="$info"
        statuses["$instance_id"]="$status"
    done

    if ((${#probe_ids[@]} > 0)); then
        if listeners=$(ssh -p "$probe_port" \
            -o BatchMode=yes -o ConnectTimeout=10 \
            -o StrictHostKeyChecking=accept-new \
            "$probe_user@$probe_host" "ss -H -ltn"); then
            while read -r _ _ _ local_address _; do
                [[ -n "$local_address" ]] || continue
                listening_ports["${local_address##*:}"]=1
            done <<< "$listeners"

            for instance_id in "${probe_ids[@]}"; do
                remote_port="${ports[$instance_id]}"
                if [[ -n "${listening_ports[$remote_port]:-}" ]]; then
                    statuses["$instance_id"]="РАБОТАЕТ"
                else
                    statuses["$instance_id"]="НЕТ"
                    errors=$((errors + 1))
                fi
            done
        else
            for instance_id in "${probe_ids[@]}"; do
                statuses["$instance_id"]="ОШИБКА SSH"
                errors=$((errors + 1))
            done
        fi
    fi

    for instance_id in "${instance_ids[@]}"; do
        print_table_row "$instance_id" "${ports[$instance_id]:--}" \
            "${statuses[$instance_id]:-ОШИБКА}" "${infos[$instance_id]:-$instance_id}"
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
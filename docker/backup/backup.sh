#!/usr/bin/env bash
set -euo pipefail
umask 027

backups=/var/dentalflow/backups
control=/var/dentalflow/backup-control
database=dentalFlow
mysql=(mysql --protocol=TCP -h db -u dentalflow_backup --default-character-set=utf8mb4 --batch --skip-column-names "$database")
dump=(mysqldump --protocol=TCP -h db -u dentalflow_backup --default-character-set=utf8mb4 --single-transaction --quick --compact
    --no-create-info --skip-triggers --skip-add-locks --skip-disable-keys --skip-no-autocommit --set-gtid-purged=OFF
    --no-tablespaces --hex-blob "$database")

mkdir -p "$backups" "$control"
chgrp 10001 "$backups" "$control"
chmod 2750 "$backups"
chmod 2770 "$control"

schema_version() {
    "${mysql[@]}" -e 'SELECT version FROM flyway_schema_history WHERE success AND version IS NOT NULL ORDER BY installed_rank DESC LIMIT 1'
}

data_tables() {
    "${mysql[@]}" -e "SELECT TABLE_NAME FROM information_schema.tables WHERE TABLE_SCHEMA = DATABASE()
        AND TABLE_TYPE = 'BASE TABLE' AND TABLE_NAME NOT IN ('flyway_schema_history', 'refresh_token', 'sistema_requisicao')
        ORDER BY TABLE_NAME"
}

backup() {
    local kind=$1 version tables temp output checksum
    version=$(schema_version) && [[ $version =~ ^[0-9.]+$ ]] || return 1
    tables=$(data_tables) && [[ -n $tables ]] || return 1
    local -a table_list
    mapfile -t table_list <<< "$tables"
    output="$backups/$kind-$(date +%Y%m%d-%H%M%S).sql.gz"
    temp=$(mktemp "$backups/.backup.XXXXXX") || return 1
    if ! "${dump[@]}" "${table_list[@]}" | gzip -c > "$temp" || ! gzip -t -- "$temp"; then
        rm -f -- "$temp"
        return 1
    fi
    checksum=$(sha256sum -- "$temp") || return 1
    if ! chmod 640 "$temp" || ! mv -- "$temp" "$output"; then
        rm -f -- "$temp"
        return 1
    fi
    printf '%s\n%s\n' "$version" "${checksum%% *}" > "$output.meta" || return 1
    printf '%s\n' "$output"
}

retain() {
    local type=$1 keep=$2 removed
    local -a files=()
    mapfile -t files < <(find "$backups" -maxdepth 1 -type f -name "$type-*.sql.gz" -printf '%f\n' | sort -r)
    for removed in "${files[@]:keep}"; do
        rm -f -- "$backups/$removed" "$backups/$removed.meta"
    done
}

recover() {
    local name=$1 file version checksum current tables sql table calculated
    [[ $name =~ ^(daily|weekly|safety)-[0-9]{8}-[0-9]{6}\.sql\.gz$ ]] || return 1
    file="$backups/$name"
    [[ -f $file && ! -L $file && -f $file.meta ]] || return 1
    { read -r version && read -r checksum; } < "$file.meta" || return 1
    current=$(schema_version) && [[ -n $current && $current == "$version" ]] || return 1
    calculated=$(sha256sum -- "$file") && [[ ${calculated%% *} == "$checksum" ]] && gzip -t -- "$file" || return 1
    backup safety >/dev/null || return 1
    tables=$(data_tables) && [[ -n $tables ]] || return 1
    sql=$(mktemp "$control/.restore.XXXXXX") || return 1
    # Somente dados de cópias geradas pelo serviço, no mesmo esquema Flyway, numa transação.
    if ! {
        printf 'SET NAMES utf8mb4;\nSET FOREIGN_KEY_CHECKS=0;\nSTART TRANSACTION;\nDELETE FROM refresh_token;\n'
        while IFS= read -r table; do
            [[ $table =~ ^[a-zA-Z_0-9]+$ ]] || break
            printf 'DELETE FROM `%s`;\n' "$table"
        done <<< "$tables"
        gzip -dc -- "$file" && printf '\nCOMMIT;\nSET FOREIGN_KEY_CHECKS=1;\n'
    } > "$sql" || ! "${mysql[@]}" --binary-mode < "$sql" >/dev/null 2>&1; then
        rm -f -- "$sql"
        return 1
    fi
    rm -f -- "$sql"
    retain safety 4
}

write_status() {
    printf '%s\n' "$1" > "$control/.restore.status"
    mv -f -- "$control/.restore.status" "$control/restore.status"
}

do_restore() {
    local name state=FAILED
    rm -f -- "$control/restore.ready"
    mv -- "$control/restore.request" "$control/restore.running" || return
    for ((attempt=0; attempt<30; attempt++)); do
        [[ -f "$control/restore.ready" ]] && break
        sleep 2
    done
    if [[ -f "$control/restore.ready" ]] && read -r name < "$control/restore.running" && recover "$name"; then
        state=SUCCEEDED
    fi
    write_status "$state"
    rm -f -- "$control/restore.running" "$control/restore.ready"
    printf 'Restauração: %s\n' "$state"
}

[[ -f "$control/worker.started" ]] || date +%F > "$control/worker.started"
if [[ -f "$control/restore.running" ]]; then
    write_status FAILED
    rm -f -- "$control/restore.running" "$control/restore.ready"
fi

next_attempt=0
while true; do
    [[ ! -f "$control/restore.request" ]] || do_restore
    day=$(date +%Y%m%d)
    hour=$(date +%H)
    now=$(date +%s)
    if ((10#$hour >= 3 && now >= next_attempt)) && ! compgen -G "$backups/daily-$day-*.sql.gz.meta" >/dev/null; then
        next_attempt=$((now + 300))
        if output=$(backup daily); then
            printf 'Cópia diária concluída: %s\n' "${output##*/}"
            if [[ $(date +%u) == 7 ]]; then
                weekly="$backups/weekly-${output##*/daily-}"
                cp -p -- "$output" "$weekly"
                cp -p -- "$output.meta" "$weekly.meta"
                retain weekly 4
            fi
            retain daily 7
        else
            printf 'A cópia diária falhou. Nova tentativa em cinco minutos.\n' >&2
        fi
    fi
    sleep 15
done

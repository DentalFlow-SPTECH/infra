#!/usr/bin/env bash
set -euo pipefail
umask 027

backups=/var/dentalflow/backups
control=/var/dentalflow/backup-control
database=dentalFlow
mysql=(mysql --protocol=TCP -h db -u dentalflow_backup --default-character-set=utf8mb4 --batch --skip-column-names "$database")
# Uma linha por registro (--skip-extended-insert): o ensaio de restauração compara a contagem de cada tabela com a cópia.
dump=(mysqldump --protocol=TCP -h db -u dentalflow_backup --default-character-set=utf8mb4 --single-transaction --quick --compact
    --no-create-info --skip-extended-insert --skip-triggers --skip-add-locks --skip-disable-keys --skip-no-autocommit
    --set-gtid-purged=OFF --no-tablespaces --hex-blob "$database")
# Banco separado, recriado a cada ensaio e apagado no fim. O usuário da cópia só tem acesso total a ele.
rehearsal_database=dentalFlowEnsaio
failure=""
backup_output=""

# Agenda definida na Administração (API grava $control/schedule). Valores fora do formato voltam ao padrão.
daily_time=03:00 rehearsal_day=7 rehearsal_time=04:00 keep_daily=7 keep_weekly=4
read_schedule() {
    local key value d=03:00 rd=7 rt=04:00 kd=7 kw=4
    if [[ -f "$control/schedule" ]]; then
        while IFS='=' read -r key value; do
            case $key in
                daily) [[ $value =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] && d=$value ;;
                rehearsal_day) [[ $value =~ ^[1-7]$ ]] && rd=$value ;;
                rehearsal_time) [[ $value =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] && rt=$value ;;
                keep_daily) [[ $value =~ ^[0-9]{1,2}$ ]] && ((10#$value >= 3 && 10#$value <= 30)) && kd=$((10#$value)) ;;
                keep_weekly) [[ $value =~ ^[0-9]{1,2}$ ]] && ((10#$value <= 12)) && kw=$((10#$value)) ;;
            esac
        done < "$control/schedule"
    fi
    daily_time=$d rehearsal_day=$rd rehearsal_time=$rt keep_daily=$kd keep_weekly=$kw
}

minutes() {
    echo $((10#${1%%:*} * 60 + 10#${1##*:}))
}

# Histórico lido pela API: quando, tipo, resultado, cópia, segundos e detalhe, separados por tabulação.
log_event() {
    local kind=$1 result=$2 name=${3:-} seconds=${4:-} detail=${5:-}
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%Y-%m-%dT%H:%M:%S)" "$kind" "$result" "$name" "$seconds" "${detail//$'\t'/ }" \
        >> "$control/events.log"
    if (( $(wc -l < "$control/events.log") > 300 )); then
        tail -n 200 "$control/events.log" > "$control/.events.log" && mv -f -- "$control/.events.log" "$control/events.log"
    fi
    chmod 640 "$control/events.log" 2>/dev/null || true
}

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
    failure="banco indisponível"
    version=$(schema_version) && [[ $version =~ ^[0-9.]+$ ]] || return 1
    tables=$(data_tables) && [[ -n $tables ]] || return 1
    failure="erro ao gerar a cópia"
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
    # Terceira linha: formato com um registro por linha, que permite conferir as contagens no ensaio.
    printf '%s\n%s\nrows-per-line\n' "$version" "${checksum%% *}" > "$output.meta" || return 1
    failure=""
    # Sem subshell: quem chama lê o caminho em $backup_output e o motivo de falha em $failure.
    backup_output=$output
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

# Ensaio de restauração: carrega a cópia mais nova num banco separado e confere tabela por tabela.
# Não toca no banco da clínica. O resultado vai para o histórico.
rehearse() {
    local start=$SECONDS name file version checksum current calculated tables table expected actual total=0 count=0 sql
    local -a candidates=()
    mapfile -t candidates < <(find "$backups" -maxdepth 1 -type f \( -name 'daily-*.sql.gz' -o -name 'weekly-*.sql.gz' \) \
        -printf '%f\n' | sed -E 's/^(daily|weekly)-(.*)$/\2 &/' | sort -r | cut -d' ' -f2)
    name=${candidates[0]:-}
    if [[ -z $name ]]; then
        log_event rehearsal FAILED "" "" "nenhuma cópia para ensaiar"
        return 1
    fi
    file="$backups/$name"
    fail() {
        "${mysql[@]}" -e "DROP DATABASE IF EXISTS \`$rehearsal_database\`" >/dev/null 2>&1 || true
        rm -f -- "$sql"
        log_event rehearsal FAILED "$name" "$((SECONDS - start))" "$1"
        return 1
    }
    sql=$(mktemp "$control/.rehearsal.XXXXXX") || { log_event rehearsal FAILED "$name" "" "sem espaço para o ensaio"; return 1; }
    { read -r version && read -r checksum; } < "$file.meta" || { fail "cópia sem descrição"; return 1; }
    calculated=$(sha256sum -- "$file") && [[ ${calculated%% *} == "$checksum" ]] && gzip -t -- "$file" \
        || { fail "arquivo da cópia corrompido"; return 1; }
    current=$(schema_version) || { fail "banco indisponível"; return 1; }
    [[ $current == "$version" ]] || { fail "o esquema mudou depois da cópia (versão $version, agora $current)"; return 1; }
    tables=$(data_tables) && [[ -n $tables ]] || { fail "banco indisponível"; return 1; }
    local -a table_list
    mapfile -t table_list <<< "$tables"
    "${mysql[@]}" -e "DROP DATABASE IF EXISTS \`$rehearsal_database\`; CREATE DATABASE \`$rehearsal_database\` CHARACTER SET utf8mb4" \
        >/dev/null 2>&1 || { fail "não foi possível criar o banco do ensaio"; return 1; }
    # Estrutura das tabelas do banco atual (mesma versão Flyway da cópia), depois os dados da cópia.
    if ! {
        printf 'SET NAMES utf8mb4;\nSET FOREIGN_KEY_CHECKS=0;\n'
        mysqldump --protocol=TCP -h db -u dentalflow_backup --default-character-set=utf8mb4 --single-transaction --no-data \
            --skip-triggers --skip-add-drop-table --set-gtid-purged=OFF --no-tablespaces "$database" "${table_list[@]}"
        gzip -dc -- "$file"
    } > "$sql" || ! mysql --protocol=TCP -h db -u dentalflow_backup --default-character-set=utf8mb4 --binary-mode \
        "$rehearsal_database" < "$sql" >/dev/null 2>&1; then
        fail "a cópia não carregou num banco vazio"
        return 1
    fi
    if [[ $(sed -n 3p "$file.meta") == rows-per-line ]]; then
        for table in "${table_list[@]}"; do
            [[ $table =~ ^[a-zA-Z_0-9]+$ ]] || continue
            expected=$(gzip -dc -- "$file" | grep -c "^INSERT INTO \`$table\` " || true)
            actual=$(mysql --protocol=TCP -h db -u dentalflow_backup --batch --skip-column-names "$rehearsal_database" \
                -e "SELECT COUNT(*) FROM \`$table\`" 2>/dev/null) || { fail "a tabela $table não abriu no ensaio"; return 1; }
            if [[ $actual != "$expected" ]]; then
                fail "a tabela $table tem $actual registros no ensaio e $expected na cópia"
                return 1
            fi
            total=$((total + actual))
            count=$((count + 1))
        done
        detail="$count tabelas e $total registros conferidos"
    else
        detail="cópia carregada sem erros; cópias antigas não permitem conferir as contagens"
    fi
    "${mysql[@]}" -e "DROP DATABASE IF EXISTS \`$rehearsal_database\`" >/dev/null 2>&1 || true
    rm -f -- "$sql"
    log_event rehearsal OK "$name" "$((SECONDS - start))" "$detail"
}

do_rehearsal() {
    mv -f -- "$control/rehearsal.request" "$control/rehearsal.running" 2>/dev/null || touch "$control/rehearsal.running"
    if rehearse; then
        printf 'Ensaio de restauração concluído.\n'
    else
        printf 'O ensaio de restauração falhou.\n' >&2
    fi
    rm -f -- "$control/rehearsal.running"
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
    if [[ $state == SUCCEEDED ]]; then log_event restore OK "$name"; else log_event restore FAILED "${name:-}" "" "restauração não concluída"; fi
    rm -f -- "$control/restore.running" "$control/restore.ready"
    printf 'Restauração: %s\n' "$state"
}

[[ -f "$control/worker.started" ]] || date +%F > "$control/worker.started"
if [[ -f "$control/restore.running" ]]; then
    write_status FAILED
    rm -f -- "$control/restore.running" "$control/restore.ready"
fi

rm -f -- "$control/rehearsal.running"

next_attempt=0
while true; do
    read_schedule
    [[ ! -f "$control/restore.request" ]] || do_restore
    [[ ! -f "$control/rehearsal.request" ]] || do_rehearsal
    day=$(date +%Y%m%d)
    today=$(date +%Y-%m-%d)
    now_minutes=$(minutes "$(date +%H:%M)")
    now=$(date +%s)
    if ((now_minutes >= $(minutes "$daily_time") && now >= next_attempt)) && ! compgen -G "$backups/daily-$day-*.sql.gz.meta" >/dev/null; then
        next_attempt=$((now + 300))
        started=$SECONDS
        if backup daily; then
            output=$backup_output
            printf 'Cópia diária concluída: %s\n' "${output##*/}"
            log_event daily OK "${output##*/}" "$((SECONDS - started))"
            if [[ $(date +%u) == 7 ]]; then
                weekly="$backups/weekly-${output##*/daily-}"
                cp -p -- "$output" "$weekly"
                cp -p -- "$output.meta" "$weekly.meta"
            fi
            retain weekly "$keep_weekly"
            retain daily "$keep_daily"
        else
            printf 'A cópia diária falhou. Nova tentativa em cinco minutos.\n' >&2
            log_event daily FAILED "" "$((SECONDS - started))" "${failure:-erro desconhecido}"
        fi
    fi
    # Ensaio semanal: no dia e horário escolhidos, uma vez por dia, depois da cópia do dia.
    if [[ $(date +%u) == "$rehearsal_day" ]] && ((now_minutes >= $(minutes "$rehearsal_time"))) \
        && compgen -G "$backups/daily-$day-*.sql.gz.meta" >/dev/null \
        && ! grep -q "^${today}T[0-9:]*"$'\t'"rehearsal"$'\t' "$control/events.log" 2>/dev/null; then
        do_rehearsal
    fi
    sleep 15
done

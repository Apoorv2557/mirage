#!/usr/bin/env bash
# core/session.sh — session lifecycle management (new, end, info, list)
# Usage:
#   session.sh new [arm] [session_id]
#   session.sh end <session_id>
#   session.sh info <session_id>
#   session.sh list
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

readonly SUBCOMMAND="${1:?Usage: session.sh <new|end|info|list> [args]}"
shift

seed_baseline_decoys() {
    local session_id="$1"
    local env_root
    env_root=$(environment_root)
    local registry
    registry=$(session_decoy_registry "$session_id")

    # Create the 6 standard directories
    local dirs=(
        "${env_root}/Documents"
        "${env_root}/Projects"
        "${env_root}/Backups"
        "${env_root}/Credentials"
        "${env_root}/Database"
        "${env_root}/SSH"
    )

    for d in "${dirs[@]}"; do
        mkdir -p "$d" 2>/dev/null || true
    done

    # 12 seed decoy files (2 per folder), fake data from world.conf
    local world_file="${MIRAGE_CONFIG}/world.conf"
    local comp
    comp=$(config_get "$world_file" "company_name" "Pinnacle Dynamics Ltd")
    local dom
    dom=$(config_get "$world_file" "domain" "pinnacle-dynamics.example")
    local uadmin
    uadmin=$(config_get "$world_file" "user_admin" "jmartin")
    local ts_now
    ts_now=$(now_utc)

    # 1. Documents/welcome.txt & Documents/quarterly_goals.txt
    cat << EOF > "${env_root}/Documents/welcome.txt"
Welcome to ${comp} internal workstation.
Notice: All system activity is logged. Report security incidents to security@${dom}.
EOF

    cat << EOF > "${env_root}/Documents/quarterly_goals.txt"
Q4 Strategic Initiatives:
1. Complete migration to PostgreSQL cluster.
2. Upgrade internal auth services.
3. Review password policies in Credentials/credentials.txt.
EOF

    # 2. Credentials/credentials.txt (contains "password" for recon discovery) & service_keys.conf
    local t1 t2
    t1=$("${MIRAGE_HOME}/deception/canary.sh" generate "$session_id")
    cat << EOF > "${env_root}/Credentials/credentials.txt"
# Systems Administration Credentials
admin_user = ${uadmin}
admin_password = ${t1}
secondary_pass = ${t1}-backup
service_host = db-primary.${dom}
EOF

    t2=$("${MIRAGE_HOME}/deception/canary.sh" generate "$session_id")
    cat << EOF > "${env_root}/Credentials/service_keys.conf"
[internal-api]
api_key = ${t2}
endpoint = https://api.${dom}/v1
EOF

    # 3. Database/schema.sql & Database/connection.env
    local t3 t4
    t3=$("${MIRAGE_HOME}/deception/canary.sh" generate "$session_id")
    cat << EOF > "${env_root}/Database/schema.sql"
-- Production Schema Export
CREATE TABLE customers (id INT PRIMARY KEY, name VARCHAR(100), token VARCHAR(64) DEFAULT '${t3}');
EOF

    t4=$("${MIRAGE_HOME}/deception/canary.sh" generate "$session_id")
    cat << EOF > "${env_root}/Database/connection.env"
DB_HOST=db-primary.${dom}
DB_USER=atlas_app
DB_PASS=${t4}
DB_NAME=atlas_production
EOF

    # 4. SSH/known_hosts & SSH/authorized_keys
    local t5 t6
    t5=$("${MIRAGE_HOME}/deception/canary.sh" generate "$session_id")
    cat << EOF > "${env_root}/SSH/known_hosts"
backup01.${dom},192.0.2.30 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI${t5}
EOF

    t6=$("${MIRAGE_HOME}/deception/canary.sh" generate "$session_id")
    cat << EOF > "${env_root}/SSH/authorized_keys"
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI${t6} admin@${dom}
EOF

    # 5. Backups/backup_manifest.txt & Backups/archive_status.log
    local t7 t8
    t7=$("${MIRAGE_HOME}/deception/canary.sh" generate "$session_id")
    cat << EOF > "${env_root}/Backups/backup_manifest.txt"
# Daily automated backup log
archive: atlas_core_20261016.tar.gz
token: ${t7}
status: verified
EOF

    t8=$("${MIRAGE_HOME}/deception/canary.sh" generate "$session_id")
    cat << EOF > "${env_root}/Backups/archive_status.log"
2026-10-16 02:00:00 [INFO] Backup created successfully. Key: ${t8}
EOF

    # 6. Projects/atlas_readme.txt & Projects/deploy.conf
    local t9 t10
    t9=$("${MIRAGE_HOME}/deception/canary.sh" generate "$session_id")
    cat << EOF > "${env_root}/Projects/atlas_readme.txt"
Project Atlas — Core API gateway for ${comp}.
Refer to Credentials/credentials.txt for environment setup.
EOF

    t10=$("${MIRAGE_HOME}/deception/canary.sh" generate "$session_id")
    cat << EOF > "${env_root}/Projects/deploy.conf"
DEPLOY_TARGET=app01.${dom}
DEPLOY_TOKEN=${t10}
DEPLOY_USER=svc-deploy
EOF

    # Register all 12 baseline seed decoys in decoys.tsv
    local seeds=(
        "dcy-001\tseed\tdocuments\t${env_root}/Documents/welcome.txt\tNONE\t${ts_now}"
        "dcy-002\tseed\tdocuments\t${env_root}/Documents/quarterly_goals.txt\tNONE\t${ts_now}"
        "dcy-003\tseed\tcredentials\t${env_root}/Credentials/credentials.txt\t${t1}\t${ts_now}"
        "dcy-004\tseed\tcredentials\t${env_root}/Credentials/service_keys.conf\t${t2}\t${ts_now}"
        "dcy-005\tseed\tdatabase\t${env_root}/Database/schema.sql\t${t3}\t${ts_now}"
        "dcy-006\tseed\tdatabase\t${env_root}/Database/connection.env\t${t4}\t${ts_now}"
        "dcy-007\tseed\tssh\t${env_root}/SSH/known_hosts\t${t5}\t${ts_now}"
        "dcy-008\tseed\tssh\t${env_root}/SSH/authorized_keys\t${t6}\t${ts_now}"
        "dcy-009\tseed\tbackups\t${env_root}/Backups/backup_manifest.txt\t${t7}\t${ts_now}"
        "dcy-010\tseed\tbackups\t${env_root}/Backups/archive_status.log\t${t8}\t${ts_now}"
        "dcy-011\tseed\tconfiguration\t${env_root}/Projects/atlas_readme.txt\t${t9}\t${ts_now}"
        "dcy-012\tseed\tconfiguration\t${env_root}/Projects/deploy.conf\t${t10}\t${ts_now}"
    )

    for s in "${seeds[@]}"; do
        printf '%b\n' "$s" >> "$registry"
    done
}

seed_catalog_decoys() {
    local session_id="$1"
    local catalog_conf="${MIRAGE_CONFIG}/decoy_catalog.conf"
    local max_cap
    max_cap=$(config_get "${MIRAGE_CONFIG}/mirage.conf" "max_decoys_per_session" "40")

    if [[ -f "$catalog_conf" ]]; then
        while true; do
            local cur_count
            cur_count=$(session_decoy_count "$session_id")
            if (( cur_count >= max_cap )); then break; fi
            local progress=0

            while IFS= read -r line; do
                [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
                cur_count=$(session_decoy_count "$session_id")
                if (( cur_count >= max_cap )); then break; fi

                local cat_col
                cat_col=$(echo "$line" | awk -F ' :: ' '{print $1}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
                local req_json
                req_json=$(jq -c -n \
                    --arg sid "$session_id" \
                    --arg cat "$cat_col" \
                    '{request_id:"static_full_seed", session_id:$sid, category:$cat, destination:"", count:1, mode:"single"}')
                if "${MIRAGE_HOME}/deception/generator.sh" <<< "$req_json" >/dev/null 2>&1; then
                    progress=1
                fi
            done < "$catalog_conf"

            if (( progress == 0 )); then break; fi
        done
    fi
}

case "$SUBCOMMAND" in
    new)
        arm="${1:-adaptive}"
        sess_id="${2:-}"
        if [[ -z "$sess_id" ]]; then
            sess_id=$(generate_session_id)
        fi

        s_dir=$(session_dir "$sess_id")
        mkdir -p "$s_dir"

        # Initialize files
        touch "$(session_event_log "$sess_id")"
        touch "$(session_decision_log "$sess_id")"
        touch "$(session_decoy_registry "$sess_id")"

        start_ts=$(now_utc)
        cat << EOF > "$(session_settings_file "$sess_id")"
{
  "session_id": "${sess_id}",
  "arm": "${arm}",
  "status": "active",
  "created_at": "${start_ts}"
}
EOF

        # Plant baseline seed decoys (Level 0)
        seed_baseline_decoys "$sess_id"

        # If static_full, plant catalog decoys up to cap (40 decoys total)
        if [[ "$arm" == "static_full" || "$arm" == "static-full" ]]; then
            seed_catalog_decoys "$sess_id"
        fi

        # Log session_start event
        start_event=$(jq -c -n \
            --arg sess_id "$sess_id" \
            --arg ts "$start_ts" \
            '{
                schema_version: 1,
                event_id: "evt-000001",
                seq: 1,
                session_id: $sess_id,
                timestamp: $ts,
                event_type: "session_start",
                source: "mirage",
                category: "recon",
                stage: "recon"
            }')
        echo "$start_event" >> "$(session_event_log "$sess_id")"

        # Generate initial state
        "${MIRAGE_HOME}/intelligence/engine.sh" "$sess_id" > "$(session_state_file "$sess_id")" 2>/dev/null || true

        echo "$sess_id"
        ;;

    end)
        sess_id="${1:?session_id required}"
        s_dir=$(session_dir "$sess_id")
        if [[ ! -d "$s_dir" ]]; then
            log_error "Session not found: $sess_id"
            exit 1
        fi

        settings_file=$(session_settings_file "$sess_id")
        end_ts=$(now_utc)
        if [[ -f "$settings_file" ]]; then
            jq --arg ts "$end_ts" '.status = "ended" | .ended_at = $ts' "$settings_file" > "${settings_file}.tmp"
            mv "${settings_file}.tmp" "$settings_file"
        fi

        # Log session_end event
        seq_num=$(($(grep -c '' "$(session_event_log "$sess_id")" || echo 0) + 1))
        eid=$(generate_event_id "$seq_num")
        end_event=$(jq -c -n \
            --arg sess_id "$sess_id" \
            --arg ts "$end_ts" \
            --arg eid "$eid" \
            --argjson seq "$seq_num" \
            '{
                schema_version: 1,
                event_id: $eid,
                seq: $seq,
                session_id: $sess_id,
                timestamp: $ts,
                event_type: "session_end",
                source: "mirage"
            }')
        echo "$end_event" >> "$(session_event_log "$sess_id")"

        # Generate final attacker profile
        "${MIRAGE_HOME}/intelligence/profile.sh" "$sess_id" > "${s_dir}/profile.json" 2>/dev/null || true
        log_info "Session $sess_id ended."
        ;;

    info)
        sess_id="${1:?session_id required}"
        s_dir=$(session_dir "$sess_id")
        if [[ ! -d "$s_dir" ]]; then
            log_error "Session not found: $sess_id"
            exit 1
        fi

        ev_count=$(grep -c '' "$(session_event_log "$sess_id")" 2>/dev/null || echo 0)
        dec_count=$(session_decoy_count "$sess_id")
        arm=$(json_get "$(cat "$(session_settings_file "$sess_id")")" "arm" 2>/dev/null || echo "adaptive")
        state_f=$(session_state_file "$sess_id")
        risk=0
        if [[ -f "$state_f" ]]; then
            risk=$(json_get "$(cat "$state_f")" "risk_score" 2>/dev/null || echo 0)
        fi

        cat << EOF
Session ID:   $sess_id
Arm:          $arm
Events:       $ev_count
Decoys:       $dec_count
Risk Score:   $risk
Directory:    $s_dir
EOF
        ;;

    list)
        sessions_root="${MIRAGE_RUNTIME}/sessions"
        if [[ -d "$sessions_root" ]]; then
            for s in "$sessions_root"/s-*; do
                if [[ -d "$s" ]]; then
                    basename "$s"
                fi
            done
        fi
        ;;

    *)
        log_error "Unknown session command: $SUBCOMMAND"
        exit 1
        ;;
esac

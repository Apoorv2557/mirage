# events/normalize.jq — normalise a raw event into the MIRAGE schema
# Called by normalize.sh with parameters:
# --arg event_id, seq, session_id, timestamp, raw_type, category, stage, rule_code, canary_id, decoy_id

def map_event_type:
    if   . == "file_read" or . == "file_open" or . == "file_access" or . == "access" then "file_access"
    elif . == "file_create" or . == "create"    then "file_create"
    elif . == "file_modify" or . == "modify" or . == "write" then "file_modify"
    elif . == "file_delete" or . == "delete" or . == "unlink" then "file_delete"
    elif . == "command" or . == "command_exec" or . == "cmd" then "command_exec"
    elif . == "session_start" or . == "start"   then "session_start"
    elif . == "session_end" or . == "end"       then "session_end"
    elif . == "decoy_generated"                 then "decoy_generated"
    elif . == "canary_seen" or . == "canary"    then "canary_seen"
    else "command_exec"
    end;

( ($raw_type // .event_type // .type // "command_exec") | map_event_type ) as $final_type |

( .source // "unknown" ) as $source |
( .resource // .path // .file // null ) as $resource |
( .command // .cmd // .cmdline // null ) as $command |
( .dir // .cwd // .directory // null ) as $dir |
( .pid // null ) as $pid |
( .user // .username // null ) as $user |
( if ($decoy_id | length > 0) then $decoy_id elif .decoy_id then .decoy_id else null end ) as $final_decoy_id |
( if ($canary_id | length > 0) then $canary_id elif .canary_id then .canary_id else null end ) as $final_canary_id |
( if ($category | length > 0) then $category elif .category then .category else null end ) as $final_category |
( if ($stage | length > 0) then $stage elif .stage then .stage else null end ) as $final_stage |
( if ($rule_code | length > 0) then $rule_code elif .rule_code then .rule_code else null end ) as $final_rule_code |
( if (($mitre_id // "") | length > 0) then { technique_id: $mitre_id, technique_name: $mitre_name, note: "approximate mapping for triage, not attribution" } elif .mitre then .mitre else null end ) as $final_mitre |
( .detail // .details // .extra // null ) as $detail |

{
    schema_version: 1,
    event_id: $event_id,
    seq: ($seq | tonumber),
    session_id: $session_id,
    timestamp: $timestamp,
    event_type: $final_type,
    source: $source
}
| if $resource        then . + { resource: $resource }              else . end
| if $command         then . + { command: $command }                else . end
| if $dir             then . + { dir: $dir }                        else . end
| if $pid             then . + { pid: ($pid | tonumber) }           else . end
| if $user            then . + { user: $user }                      else . end
| if $final_decoy_id  then . + { decoy_id: $final_decoy_id }       else . end
| if $final_canary_id then . + { canary_id: $final_canary_id }     else . end
| if $final_category  then . + { category: $final_category }       else . end
| if $final_stage     then . + { stage: $final_stage }              else . end
| if $final_rule_code then . + { rule_code: $final_rule_code }     else . end
| if $final_mitre     then . + { mitre: $final_mitre }              else . end
| if $detail          then . + { detail: $detail }                  else . end

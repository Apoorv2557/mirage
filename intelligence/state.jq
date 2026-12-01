# intelligence/state.jq — format and validate the state JSON object
# Contract:
# session_id, event_count, last_event_id, last_event_type, last_category, ts,
# risk_score, risk_level, stage, stages[], interest{category:%}, recent{category:n},
# top[], context_dir

{
    session_id: .session_id,
    event_count: (.event_count | tonumber),
    last_event_id: .last_event_id,
    last_event_type: .last_event_type,
    last_category: .last_category,
    ts: .ts,
    risk_score: (.risk_score | tonumber),
    risk_level: .risk_level,
    stage: (.stage // "recon"),
    stages: (.stages // []),
    interest: .interest,
    recent: .recent,
    top: (.top // []),
    context_dir: (.context_dir // ""),
    mitre_techniques: ($ARGS.named.mitre // .mitre_techniques // []),
    mitre_note: "approximate mapping for triage, not attribution"
}

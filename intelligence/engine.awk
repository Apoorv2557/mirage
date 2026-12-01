# intelligence/engine.awk — mathematical interest and risk calculation
#
# Formulas:
#   S_c(t)     = sum_i w_i * 2^(-(t - t_i) / halflife)
#   interest_c = 100 * (1 - exp(-S_c / tau))
#   risk       = sum of risk weights, capped at risk_cap (no decay)
#
# Variables passed via -v:
#   halflife  (default: 60)
#   tau       (default: 20)
#   risk_cap  (default: 100)
#   rules_file
#   trace     (0 or 1, default 0)

BEGIN {
    if (!halflife) halflife = 60
    if (!tau) tau = 20
    if (!risk_cap) risk_cap = 100
    if (!trace) trace = 0

    log2 = log(2)
    risk_score = 0
    total_events = 0
    last_context_dir = ""

    # Categories to track
    cat_list[1] = "credentials"
    cat_list[2] = "database"
    cat_list[3] = "configuration"
    cat_list[4] = "ssh"
    cat_list[5] = "backups"
    cat_list[6] = "privilege"
    cat_list[7] = "recon"
    num_cats = 7

    # Load rules from rules_file if provided
    num_rules = 0
    if (rules_file != "") {
        while ((getline rline < rules_file) > 0) {
            gsub(/^[ \t]+|[ \t]+$/, "", rline)
            if (rline == "" || substr(rline, 1, 1) == "#") continue
            nfields = split(rline, rparts, /[ \t]*::[ \t]*/)
            if (nfields >= 6) {
                num_rules++
                rule_type[num_rules]     = rparts[1]
                pat = rparts[2]
                gsub(/\\b/, "\\y", pat)
                rule_pat[num_rules]      = pat
                rule_cat[num_rules]      = rparts[3]
                rule_stage[num_rules]    = rparts[4]
                rule_w_int[num_rules]    = rparts[5] + 0
                rule_w_risk[num_rules]   = rparts[6] + 0
            }
        }
        close(rules_file)
    }
}

# Helper to extract JSON string field value
function json_str(json, field,   pat, m) {
    pat = "\"" field "\"[ \t]*:[ \t]*\"([^\"]*)\""
    if (match(json, pat, m)) {
        return m[1]
    }
    return ""
}

# Helper to extract JSON number field value
function json_num(json, field,   pat, m) {
    pat = "\"" field "\"[ \t]*:[ \t]*([0-9]+)"
    if (match(json, pat, m)) {
        return m[1] + 0
    }
    return 0
}

# ISO 8601 to epoch seconds
function parse_iso(ts,   cmd, ep) {
    if (ts ~ /^[0-9]+$/) return ts + 0
    cmd = "date -u -d \"" ts "\" +%s 2>/dev/null"
    if ((cmd | getline ep) > 0) {
        close(cmd)
        return ep + 0
    }
    close(cmd)
    return 0
}

# Main per-event processing
{
    line = $0
    if (line ~ /^[ \t]*$/) next

    total_events++
    
    eid = json_str(line, "event_id")
    etype = json_str(line, "event_type")
    sid = json_str(line, "session_id")
    ts_str = json_str(line, "timestamp")
    ecat = json_str(line, "category")
    estage = json_str(line, "stage")
    ecmd = json_str(line, "command")
    eres = json_str(line, "resource")
    edir = json_str(line, "dir")

    if (edir != "") last_context_dir = edir

    current_t = parse_iso(ts_str)

    # Match rules to find w_interest and w_risk
    w_int = 0
    w_rsk = 0
    matched_cat = ecat
    matched_stg = estage

    for (r = 1; r <= num_rules; r++) {
        matched = 0
        if (rule_type[r] == "cmd" && ecmd != "") {
            if (ecmd ~ rule_pat[r]) matched = 1
        } else if (rule_type[r] == "file" && eres != "") {
            if (eres ~ rule_pat[r] || ("/" eres) ~ rule_pat[r]) matched = 1
        }
        if (matched) {
            if (matched_cat == "") matched_cat = rule_cat[r]
            if (matched_stg == "") matched_stg = rule_stage[r]
            w_int = rule_w_int[r]
            w_rsk = rule_w_risk[r]
            break
        }
    }

    # If event is canary_seen, add bonus risk
    if (etype == "canary_seen") {
        w_rsk += 20
        if (matched_cat == "") matched_cat = "credentials"
    }

    # Accumulate risk (additive, capped at risk_cap, no decay)
    risk_score += w_rsk
    if (risk_score > risk_cap) risk_score = risk_cap

    # Record event in category history for decayed scoring
    if (matched_cat != "" && w_int > 0) {
        event_history_count[matched_cat]++
        idx = event_history_count[matched_cat]
        event_time[matched_cat, idx] = current_t
        event_weight[matched_cat, idx] = w_int
    }

    # Track stages
    if (matched_stg != "") {
        latest_stage = matched_stg
        stages_seen[matched_stg] = 1
    }

    last_event_id = eid
    last_event_type = etype
    last_category = matched_cat
    last_ts_str = ts_str

    if (trace) {
        print_state(sid, current_t)
    }
}

function print_state(sid, current_t,   c, cat, S, int_pct, recent_cnt, i, t_diff, decay) {
    # Risk level label
    r_level = "low"
    if (risk_score >= 75) r_level = "critical"
    else if (risk_score >= 50) r_level = "high"
    else if (risk_score >= 25) r_level = "medium"

    # Compute interest and recent count for each category
    interest_json = "{"
    recent_json = "{"
    for (c = 1; c <= num_cats; c++) {
        cat = cat_list[c]
        S = 0
        recent_cnt = 0
        n_hist = event_history_count[cat]

        for (i = 1; i <= n_hist; i++) {
            t_diff = current_t - event_time[cat, i]
            if (t_diff < 0) t_diff = 0
            if (t_diff <= 120) recent_cnt++

            decay = 2 ^ ( - t_diff / halflife )
            S += event_weight[cat, i] * decay
        }

        # S saturates into interest: 100 * (1 - exp(-S / tau))
        int_pct = 100 * (1 - exp(-S / tau))
        if (int_pct < 0) int_pct = 0
        if (int_pct > 100) int_pct = 100

        cat_interest[cat] = int_pct

        if (c > 1) {
            interest_json = interest_json ", "
            recent_json = recent_json ", "
        }
        interest_json = interest_json "\"" cat "\": " sprintf("%.2f", int_pct)
        recent_json = recent_json "\"" cat "\": " recent_cnt
    }
    interest_json = interest_json "}"
    recent_json = recent_json "}"

    # Build stages array
    stages_json = "["
    stg_first = 1
    for (s in stages_seen) {
        if (!stg_first) stages_json = stages_json ", "
        stages_json = stages_json "\"" s "\""
        stg_first = 0
    }
    stages_json = stages_json "]"

    # Sort categories for top[]
    # Simple selection sort
    for (c = 1; c <= num_cats; c++) sorted_cats[c] = cat_list[c]
    for (i = 1; i <= num_cats; i++) {
        for (j = i + 1; j <= num_cats; j++) {
            if (cat_interest[sorted_cats[j]] > cat_interest[sorted_cats[i]]) {
                tmp = sorted_cats[i]
                sorted_cats[i] = sorted_cats[j]
                sorted_cats[j] = tmp
            }
        }
    }

    top_json = "["
    top_first = 1
    for (c = 1; c <= num_cats; c++) {
        if (cat_interest[sorted_cats[c]] > 0) {
            if (!top_first) top_json = top_json ", "
            top_json = top_json "\"" sorted_cats[c] "\""
            top_first = 0
        }
    }
    top_json = top_json "]"

    # Print raw state line
    printf "{\"session_id\":\"%s\",\"event_count\":%d,\"last_event_id\":\"%s\",\"last_event_type\":\"%s\",\"last_category\":\"%s\",\"ts\":\"%s\",\"risk_score\":%d,\"risk_level\":\"%s\",\"stage\":\"%s\",\"stages\":%s,\"interest\":%s,\"recent\":%s,\"top\":%s,\"context_dir\":\"%s\"}\n", \
        sid, total_events, last_event_id, last_event_type, last_category, last_ts_str, risk_score, r_level, latest_stage, stages_json, interest_json, recent_json, top_json, last_context_dir
}

END {
    if (!trace && total_events > 0) {
        print_state(sid, current_t)
    }
}

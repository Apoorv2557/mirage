# intelligence/behavior_hint.awk — Heuristic classification of likely automated vs interactive sessions
# Timing & command-repetition heuristic only; not definitive attribution.
function parse_iso(ts,   y, m, d, H, M, S, a) {
    if (match(ts, /^([0-9]{4})-([0-9]{2})-([0-9]{2})[T ]([0-9]{2}):([0-9]{2}):([0-9]{2})/, a)) {
        y = a[1]; m = a[2]; d = a[3]; H = a[4]; M = a[5]; S = a[6]
        return mktime(y " " m " " d " " H " " M " " S, 1)
    }
    return -1
}

function extract_str(json, key,   re, m) {
    re = "\"" key "\"[[:space:]]*:[[:space:]]*\"([^\"]*)\""
    if (match(json, re, m)) return m[1]
    return ""
}

{
    if ($0 ~ /^[[:space:]]*$/) next
    et = extract_str($0, "event_type")
    if (et == "session_start" || et == "session_end" || et == "decoy_generated") next

    ts_str = extract_str($0, "timestamp")
    t = parse_iso(ts_str)
    if (t >= 0) {
        if (has_prev) {
            dt = t - prev_t
            if (dt < 0) dt = 0
            n_dt++
            dts[n_dt] = dt
            sum_dt += dt
            if (n_dt == 1 || dt < min_dt) min_dt = dt
            if (dt <= 2) fast_dt++
        }
        prev_t = t
        has_prev = 1
    }

    cmd = extract_str($0, "command")
    if (cmd != "") {
        total_cmds++
        if (!(cmd in seen_cmds)) {
            seen_cmds[cmd] = 1
            unique_cmds++
        }
    }
}

END {
    for (i = 1; i <= n_dt; i++) {
        for (j = i + 1; j <= n_dt; j++) {
            if (dts[j] < dts[i]) {
                tmp = dts[i]; dts[i] = dts[j]; dts[j] = tmp
            }
        }
    }
    if (n_dt == 0) {
        median_dt = 0; mean_dt = 0; min_dt = 0; fast_ratio = 0
    } else {
        mean_dt = sum_dt / n_dt
        if (n_dt % 2 == 1) median_dt = dts[(n_dt + 1) / 2]
        else median_dt = (dts[n_dt / 2] + dts[n_dt / 2 + 1]) / 2.0
        fast_ratio = fast_dt / n_dt
    }

    rep_ratio = (total_cmds > 0) ? (total_cmds - unique_cmds) / total_cmds : 0

    auto_score = 0
    if (n_dt >= 2 && median_dt <= 2.0) auto_score += 2
    else if (n_dt >= 2 && fast_ratio >= 0.6) auto_score += 1

    if (total_cmds >= 4 && rep_ratio >= 0.35) auto_score += 2
    else if (total_cmds >= 4 && rep_ratio >= 0.20) auto_score += 1

    cls = (auto_score >= 2) ? "likely automated" : "likely interactive"

    if (n_dt < 2 && total_cmds < 3) conf = "low"
    else if (auto_score >= 3 || (auto_score == 0 && n_dt >= 4 && median_dt >= 4.0)) conf = "high"
    else conf = "medium"

    printf "{\"classification\":\"%s\",\"confidence\":\"%s\",\"is_heuristic\":true,\"heuristic_note\":\"Heuristic based on inter-event timing and command repetition; not definitive attribution.\",\"metrics_used\":{\"timed_intervals\":%d,\"min_interval_sec\":%.2f,\"median_interval_sec\":%.2f,\"mean_interval_sec\":%.2f,\"fast_interval_ratio\":%.2f,\"total_commands\":%d,\"unique_commands\":%d,\"repetition_ratio\":%.2f}}\n", \
        cls, conf, n_dt, min_dt, median_dt, mean_dt, fast_ratio, total_cmds, unique_cmds, rep_ratio
}

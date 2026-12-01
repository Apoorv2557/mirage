# intelligence/mitre_summary.awk — Aggregate approximate MITRE ATT&CK triage tags
# Notice: Approximate mapping for triage, not attribution.
BEGIN {
    if (mitre_conf != "") {
        while ((getline line < mitre_conf) > 0) {
            if (line ~ /^[[:space:]]*#/ || line ~ /^[[:space:]]*$/) continue
            n = split(line, parts, " :: ")
            if (n >= 4) {
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", parts[1])
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", parts[2])
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", parts[3])
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", parts[4])
                m_cnt++
                m_type[m_cnt] = parts[1]
                m_pat[m_cnt] = parts[2]
                m_id[m_cnt] = parts[3]
                m_name[m_cnt] = parts[4]
            }
        }
        close(mitre_conf)
    }
}

function extract_field(json, key,    re, m) {
    re = "\"" key "\":\"([^\"]*)\""
    if (match(json, re, m)) return m[1]
    return ""
}

{
    if ($0 ~ /^[[:space:]]*$/) next
    tid = extract_field($0, "technique_id")
    tname = extract_field($0, "technique_name")
    if (tid == "") {
        cmd = extract_field($0, "command")
        res = extract_field($0, "resource")
        cat = extract_field($0, "category")
        for (i = 1; i <= m_cnt; i++) {
            hit = 0
            if (m_type[i] == "cmd" && cmd != "" && cmd ~ m_pat[i]) hit = 1
            else if (m_type[i] == "file" && res != "" && (res ~ m_pat[i] || ("/" res) ~ m_pat[i])) hit = 1
            else if (m_type[i] == "category" && cat != "" && cat == m_pat[i]) hit = 1
            if (hit) {
                tid = m_id[i]
                tname = m_name[i]
                break
            }
        }
    }
    if (tid != "") {
        counts[tid]++
        names[tid] = tname
    }
}

END {
    printf "["
    first = 1
    for (tid in counts) {
        if (!first) printf ","
        first = 0
        printf "{\"technique_id\":\"%s\",\"technique_name\":\"%s\",\"count\":%d}", tid, names[tid], counts[tid]
    }
    printf "]\n"
}

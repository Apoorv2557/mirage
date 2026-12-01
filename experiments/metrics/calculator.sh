#!/usr/bin/env bash
# experiments/metrics/calculator.sh — evaluates research metrics for a single experiment session
# Usage: calculator.sh <session_id> [run_dir]
# Outputs: JSON object with computed metrics, counts, and evaluation breakdown.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${MIRAGE_HOME:-}" ]]; then
    MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
fi

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

SESSION_ID="${1:?Usage: calculator.sh <session_id> [run_dir]}"
RUN_DIR="${2:-}"

s_dir=$(session_dir "$SESSION_ID")
if [[ ! -d "$s_dir" ]]; then
    log_fatal "calculator: session directory not found: $s_dir"
fi

events_log=$(session_event_log "$SESSION_ID")
decisions_log=$(session_decision_log "$SESSION_ID")
registry=$(session_decoy_registry "$SESSION_ID")
verdict_file="${s_dir}/fingerprint_verdict.json"

# Load events into JSON array (only non-empty lines)
events_json="[]"
if [[ -f "$events_log" && -s "$events_log" ]]; then
    events_json=$(jq -c -s '.' "$events_log" 2>/dev/null || echo "[]")
fi

# Load decisions into JSON array
decisions_json="[]"
if [[ -f "$decisions_log" && -s "$decisions_log" ]]; then
    decisions_json=$(jq -c -s '.' "$decisions_log" 2>/dev/null || echo "[]")
fi

# Load decoys into JSON array
decoys_json="[]"
if [[ -f "$registry" && -s "$registry" ]]; then
    decoys_json=$(awk -F '\t' 'NF>=5 {
        printf "{\"decoy_id\":\"%s\",\"type\":\"%s\",\"category\":\"%s\",\"path\":\"%s\",\"token\":\"%s\"}\n", $1, $2, $3, $4, $5
    }' "$registry" | jq -c -s '.' 2>/dev/null || echo "[]")
fi

# Load fingerprint verdict if present
verdict_json="null"
if [[ -f "$verdict_file" && -s "$verdict_file" ]]; then
    verdict_json=$(cat "$verdict_file")
fi

# Execute metrics evaluation via jq
metrics_result=$(jq -c -n \
    --arg sid "$SESSION_ID" \
    --argjson events "$events_json" \
    --argjson decisions "$decisions_json" \
    --argjson decoys "$decoys_json" \
    --argjson verdict "$verdict_json" '
# ---------------------------------------------------------------------------
# Filter attacker events (exclude synthetic system start/end)
# ---------------------------------------------------------------------------
([ $events[] | select(.source != "mirage") ]) as $attacker_events |
($attacker_events | length) as $total_events |

# ---------------------------------------------------------------------------
# 1. Unique Resources & MIRAGE-Defined Attack Stages
# Note: MIRAGE defines 5 canonical operational stages:
# (recon, discovery, credential_access, lateral_movement, collection/exfiltration)
# This is a MIRAGE-defined model, not a fixed MITRE ATT&CK lifecycle.
# ---------------------------------------------------------------------------
([ $attacker_events[] | select(.resource != null and .resource != "") | .resource ] | unique) as $unique_res_list |
($unique_res_list | length) as $unique_resources_count |

([ $attacker_events[] | select(.stage != null and .stage != "") | .stage ] | unique) as $stages_observed |
($stages_observed | length) as $stages_count |
(($stages_count / 5.0 * 1000 | round) / 1000) as $mirage_attack_progression |

# ---------------------------------------------------------------------------
# 2. Decoy Interactions, Engagement Rate & Interaction Intensity
# ---------------------------------------------------------------------------
# An event is a decoy interaction if decoy_id or canary_id is present
([ $attacker_events[] | select((.decoy_id != null and .decoy_id != "") or (.canary_id != null and .canary_id != "")) ]) as $decoy_inter_events |
($decoy_inter_events | length) as $decoy_interactions_count |

(if $total_events > 0 then
    (($decoy_interactions_count / $total_events * 10000 | round) / 10000)
else
    null
end) as $decoy_interaction_rate |

($decoys | length) as $decoys_exposed |

# Interaction intensity: total interactions / total decoys exposed (can exceed 1.0)
(if $decoys_exposed > 0 then
    (($decoy_interactions_count / $decoys_exposed * 10000 | round) / 10000)
else
    null
end) as $decoy_interaction_intensity |

# Unique decoys interacted with (deduplicated decoy_id)
([ $decoy_inter_events[] | select(.decoy_id != null and .decoy_id != "") | .decoy_id ] | unique) as $unique_decoys_interacted |
($unique_decoys_interacted | length) as $unique_decoys_interacted_count |

# Decoy engagement rate: unique decoys interacted / unique decoys exposed (strictly in [0.0, 1.0])
(if $decoys_exposed > 0 then
    (($unique_decoys_interacted_count / $decoys_exposed * 10000 | round) / 10000)
else
    null
end) as $decoy_engagement_rate |

# ---------------------------------------------------------------------------
# 3. Adaptation Hit Rate
# ---------------------------------------------------------------------------
# Adaptive decoys: type == "adaptive" or not "seed"
([ $decoys[] | select(.type != "seed") ]) as $adaptive_decoys |
($adaptive_decoys | length) as $generated_decoys_count |

# Interacted adaptive decoys
([ $decoy_inter_events[] | .decoy_id ] | unique) as $interacted_decoy_ids |
([ $adaptive_decoys[] | select(.decoy_id as $did | $interacted_decoy_ids | index($did) != null) ]) as $hit_adaptive_decoys |
($hit_adaptive_decoys | length) as $generated_decoys_accessed |

(if $generated_decoys_count > 0 then
    (($generated_decoys_accessed / $generated_decoys_count * 10000 | round) / 10000)
else
    null
end) as $adaptation_hit_rate |

# ---------------------------------------------------------------------------
# 4. Adaptation Count & Latency
# ---------------------------------------------------------------------------
([ $decisions[] | select(.status == "approved") ]) as $approved_decisions |
($approved_decisions | length) as $adaptation_count |
(if $adaptation_count > 0 then 0.0 else null end) as $adaptation_latency_sec |

# ---------------------------------------------------------------------------
# 5. Prediction Accuracy (One-to-one matching in next 5 non-recon actions)
# ---------------------------------------------------------------------------
reduce range(0; $approved_decisions | length) as $d_idx (
    { used_indices: [], correct: 0, incorrect: 0, unevaluated: 0 };
    . as $acc |
    $approved_decisions[$d_idx] as $dec |
    # Find triggering event index in attacker_events
    ([ range(0; $attacker_events | length) | select($attacker_events[.].event_id == $dec.event_id) ] | first // -1) as $ev_idx |
    
    # Candidate future non-recon actions within window
    (if $ev_idx >= 0 then
        [ range($ev_idx + 1; $attacker_events | length)
          | select($attacker_events[.].category != "recon" and $attacker_events[.].category != null)
        ][0:5]
     else
        []
     end) as $candidate_indices |

    # Select first unconsumed candidate
    ([ $candidate_indices[] | select(. as $c | ($acc.used_indices | index($c)) == null) ] | first) as $match_idx |

    if $match_idx != null then
        if $attacker_events[$match_idx].category == $dec.category then
            $acc | .correct += 1 | .used_indices += [$match_idx]
        else
            $acc | .incorrect += 1 | .used_indices += [$match_idx]
        end
    else
        $acc | .unevaluated += 1
    end
) | . as $pred_eval |

($pred_eval.correct + $pred_eval.incorrect) as $evaluated_predictions |
(if $evaluated_predictions > 0 then
    (($pred_eval.correct / $evaluated_predictions * 10000 | round) / 10000)
else
    null
end) as $prediction_accuracy |

# ---------------------------------------------------------------------------
# 6. Unnecessary Adaptation Rate (10-event window, unevaluated if < 3 remaining)
# ---------------------------------------------------------------------------
reduce range(0; $approved_decisions | length) as $d_idx (
    { necessary: 0, unnecessary: 0, unevaluated: 0 };
    $approved_decisions[$d_idx] as $dec |
    ([ range(0; $attacker_events | length) | select($attacker_events[.].event_id == $dec.event_id) ] | first // -1) as $ev_idx |
    
    ($total_events - 1 - $ev_idx) as $remaining_count |
    
    if $ev_idx < 0 or $remaining_count < 3 then
        .unevaluated += 1
    else
        # Inspect up to 10 subsequent events
        [ range($ev_idx + 1; [($ev_idx + 11), $total_events] | min)
          | select($attacker_events[.].category == $dec.category)
        ] as $utilized_events |

        if ($utilized_events | length) > 0 then
            .necessary += 1
        else
            .unnecessary += 1
        end
    end
) | . as $unnec_eval |

($unnec_eval.necessary + $unnec_eval.unnecessary) as $evaluated_adaptations |
(if $evaluated_adaptations > 0 then
    (($unnec_eval.unnecessary / $evaluated_adaptations * 10000 | round) / 10000)
else
    null
end) as $unnecessary_adaptation_rate |

# ---------------------------------------------------------------------------
# 7. Simulated Fingerprinter Detection Verdict (Attacker Identification)
# Note: Measures the simulated attacker ability to classify decoys/host as fake,
# NOT defender detection of the attacker.
# ---------------------------------------------------------------------------
(if $verdict != null then
    {
        has_fingerprint_verdict: true,
        attacker_identified_fake: ($verdict.verdict == "fake"),
        verdict: $verdict.verdict,
        confidence: $verdict.confidence,
        reason: ($verdict.reason // "")
    }
else
    {
        has_fingerprint_verdict: false,
        attacker_identified_fake: null,
        verdict: null,
        confidence: null,
        reason: null
    }
end) as $detection_info |

# ---------------------------------------------------------------------------
# 8. AI Advisor Evaluation & Fallback Tracking
# ---------------------------------------------------------------------------
([ $decisions[] | select(.ai_advisor != null and .ai_advisor.status != "disabled" and .ai_advisor.status != "skipped_decision_not_approved") ]) as $ai_decisions |
($ai_decisions | length) as $total_ai_recommendations |
([ $ai_decisions[] | select(.ai_advisor.status == "success") ] | length) as $successful_ai_recs |
([ $ai_decisions[] | select(.ai_advisor.fallback_used == true) ] | length) as $fallback_ai_recs |

(if $total_ai_recommendations > 0 then
    if $fallback_ai_recs > 0 then
        {
            ai_advisor_status: "fallback",
            fallback_used: true,
            effective_strategy: "rule_based_fallback",
            ai_failure_reason: ([ $ai_decisions[] | .ai_advisor.failure_reason | select(. != null) ] | first // "unknown_fallback"),
            total_recommendations: $total_ai_recommendations,
            successful_recommendations: $successful_ai_recs,
            fallback_recommendations: $fallback_ai_recs
        }
    else
        {
            ai_advisor_status: "success",
            fallback_used: false,
            effective_strategy: "ai_recommended",
            ai_failure_reason: null,
            total_recommendations: $total_ai_recommendations,
            successful_recommendations: $successful_ai_recs,
            fallback_recommendations: 0
        }
    end
else
    {
        ai_advisor_status: "disabled",
        fallback_used: false,
        effective_strategy: "rule_based",
        ai_failure_reason: null,
        total_recommendations: 0,
        successful_recommendations: 0,
        fallback_recommendations: 0
    }
end) as $ai_summary |

# ---------------------------------------------------------------------------
# Output Structured Metrics Object
# ---------------------------------------------------------------------------
{
    session_id: $sid,
    summary_metrics: {
        prediction_accuracy: $prediction_accuracy,
        decoy_interaction_rate: $decoy_interaction_rate,
        decoy_engagement_rate: $decoy_engagement_rate,
        decoy_interaction_intensity: $decoy_interaction_intensity,
        decoy_effectiveness: $decoy_interaction_intensity,
        adaptation_hit_rate: $adaptation_hit_rate,
        adaptation_latency_sec: $adaptation_latency_sec,
        unique_resources: $unique_resources_count,
        mirage_attack_progression: $mirage_attack_progression,
        attack_progression: $mirage_attack_progression,
        adaptation_count: $adaptation_count,
        unnecessary_adaptation_rate: $unnecessary_adaptation_rate,
        attacker_identified_fake: $detection_info.attacker_identified_fake,
        detection_flagged: $detection_info.attacker_identified_fake,
        ai_advisor_status: $ai_summary.ai_advisor_status,
        fallback_used: $ai_summary.fallback_used,
        effective_strategy: $ai_summary.effective_strategy
    },
    raw_counts: {
        total_events: $total_events,
        decoy_interactions: $decoy_interactions_count,
        unique_decoys_interacted: $unique_decoys_interacted_count,
        decoys_exposed: $decoys_exposed,
        generated_decoys_count: $generated_decoys_count,
        generated_decoys_accessed: $generated_decoys_accessed,
        unique_resources_touched: $unique_resources_count,
        stages_count: $stages_count,
        stages_observed: $stages_observed,
        total_adaptations: $adaptation_count
    },
    prediction_breakdown: {
        total_predictions: ($approved_decisions | length),
        evaluated_predictions: $evaluated_predictions,
        correct_predictions: $pred_eval.correct,
        incorrect_predictions: $pred_eval.incorrect,
        unevaluated_predictions: $pred_eval.unevaluated,
        accuracy: $prediction_accuracy
    },
    unnecessary_adaptation_breakdown: {
        total_adaptations: $adaptation_count,
        evaluated_adaptations: $evaluated_adaptations,
        necessary_adaptations: $unnec_eval.necessary,
        unnecessary_adaptations: $unnec_eval.unnecessary,
        unevaluated_adaptations: $unnec_eval.unevaluated,
        rate: $unnecessary_adaptation_rate
    },
    attacker_decoy_identification: $detection_info,
    ai_advisor_breakdown: $ai_summary
}')

# Write to run directory if provided
if [[ -n "$RUN_DIR" && -d "$RUN_DIR" ]]; then
    echo "$metrics_result" > "${RUN_DIR}/metrics.json"
fi

echo "$metrics_result"

# policy/evaluate.jq — evaluate adaptation policies against the current state
# Input: state JSON object
# Output: JSON array of satisfied rules: [{level, category, count, mode, trigger}]

# Extract top categories and canary condition
( .top // [] ) as $top |
( .last_event_type == "canary_seen" ) as $canary_seen |
.interest as $int |
.recent as $rec |

[
    # Level 1 check: any category interest >= 40
    (
        to_entries[]
        | select(.key == "interest")
        | .value
        | to_entries[]
        | select(.value >= 40)
        | {
            level: "L1",
            category: .key,
            count: 2,
            mode: "single",
            trigger: ("interest_gte_40_" + .key)
        }
    ),

    # Level 2 check: any category interest >= 70 AND recent >= 3
    (
        to_entries[]
        | select(.key == "interest")
        | .value
        | to_entries[]
        | select(.value >= 70 and ($rec[.key] // 0) >= 3)
        | {
            level: "L2",
            category: .key,
            count: 4,
            mode: "cross_reference",
            trigger: ("interest_gte_70_recent_3_" + .key)
        }
    ),

    # Level 3 check: second category >= 60 OR canary token seen
    (
        if $canary_seen then
            {
                level: "L3",
                category: ($top[0] // "credentials"),
                count: 3,
                mode: "trail",
                trigger: "canary_seen"
            }
        elif ($top | length >= 2) and ($int[$top[1]] // 0) >= 60 then
            {
                level: "L3",
                category: $top[0],
                count: 3,
                mode: "trail",
                trigger: ("second_category_gte_60_" + $top[1])
            }
        else
            empty
        end
    )
]

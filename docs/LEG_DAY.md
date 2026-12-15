# Leg day

The current leg day, as notes. Nothing loads this file. All five exercises use
the `weight_reps` tracking profile.

| # | Exercise | slug | laterality |
| --- | --- | --- | --- |
| 1 | Squat | `squat` | bilateral |
| 2 | Single-Leg Romanian Deadlift (SLRDL) | `single_leg_rdl` | per_side |
| 3 | Seated Leg Curl, Single-Leg Eccentric | `seated_leg_curl_single_leg_eccentric` | alternate_side |
| 4 | Bulgarian Split Squat | `bulgarian_split_squat` | per_side |
| 5 | Lateral Lunge | `lateral_lunge` | alternate_side |

The seated leg curl brings the pad down with both legs and lowers it with one,
alternating legs, to focus on the eccentric.

In a plan version this is one session:

```json
{"sessions": {"leg": {"exercise_ids": [<ids of the 5 exercises, in order>]}}}
```

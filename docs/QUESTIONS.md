# Open questions

Points the task left open. "Now" is the current behaviour, usually the most
literal reading of the spec, and is not a decision.

## Prescriptions (rx)

1. **Rep ranges.** Can `reps` be a range ("8-10") or AMRAP?
   Now: a whole number only.
2. **Load for bodyweight.** With `unit: bw`, is `load` omitted, 0, added weight,
   or a multiple of bodyweight? Now: `load` is always required, 0 or more.
3. **Unknown load.** How is a load written before it is known, or when it is
   relative (RPE, % of max)? Now: not possible, except as text in `rule`.
4. **Loaded carries.** `distance` has no load, so a carry cannot state its
   weight. Should it get `load` and `unit`? Now: no.
5. **Per side on strength.** `hold` and `contacts` have `per_side`, `strength`
   does not. Do `reps` count per side when the exercise is `unilateral`?
   Now: undefined.
6. **Match with the catalog.** Should an rx agree with the exercise, such as
   `load_convention: none` never having a strength rx? Now: not checked.

## Plan

7. **Progression.** `schedule` has weekdays only, so each week of the month is
   the same. How are week-to-week changes or a deload written? Now: only as text.
8. **Two sessions on one day.** Is that allowed? Now: yes.
9. **Dates.** Must `start` come before `end`, must both fall in the month of
   `id`, and must `id` match the file name? Now: none of these are checked.
   The placeholder uses 1 to 31 December.
10. **Supersets.** `order` is a unique whole number from 1. Is a grouping such
    as A1/A2 needed? Now: no.
11. **Session ids.** Should they be slugs like exercise ids? Now: any text.

## Required or optional

12. **Plan and session text.** The spec does not mark these as optional, but its
    minimal skeleton omits some. Now: `phase`, `goals`, `warmup`, `cooldown` and
    `notes` are optional.
13. **`ref` without a timestamp.** Can a `ref` be just a URL, such as an article?
    Now: `url` and `t` are both required.

## CI

14. **Trigger paths.** Changes only to `tests/`, `pyproject.toml`, `.yamllint` or
    the workflow do not start CI, as the task lists its paths. Add them?
15. **Ruff.** It is installed and passes, but no CI job was specified for it.
    Add one?

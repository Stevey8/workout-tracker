# Open questions

Points the task left open. "Now" is the current behaviour, usually the most
literal reading of the spec, and is not a decision. Resolved items keep their
number and state the decision.

## Prescriptions (rx)

1. **Rep ranges.** Can `reps` be a range ("8-10") or AMRAP?
   **Resolved:** a whole number, `{min, max}`, or `amrap`.
2. **Load for bodyweight.** With `unit: bw`, is `load` omitted, 0, added weight,
   or a multiple of bodyweight? **Resolved:** `load` is a number or null. What a
   number means with `bw` is still open, see 16.
3. **Unknown load.** How is a load written before it is known, or when it is
   relative (RPE, % of max)? **Resolved:** `load: null`, and `unit` may be null.
4. **Loaded carries.** `distance` has no load, so a carry cannot state its
   weight. Should it get `load` and `unit`? **Resolved:** carries have their own
   rx type `carry`. `distance` is for cardio only, which the validator enforces
   through the category of the exercise.
5. **Per side on strength.** `hold` and `contacts` have `per_side`, `strength`
   does not. Do `reps` count per side when the exercise is `unilateral`?
   Now: undefined.
6. **Match with the catalog.** Should an rx agree with the exercise, such as
   `load_basis: none` never having a strength rx? Now: not checked.

## Plan

7. **Progression.** `schedule` has weekdays only, so each week of the month is
   the same. How are week-to-week changes or a deload written?
   **Resolved:** not in v1, see TODO.md.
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
    **Resolved:** `ref` became `refs`, a list where only `url` is required.

## CI

14. **Trigger paths.** Changes only to `tests/`, `pyproject.toml`, `.yamllint` or
    the workflow do not start CI, as the task lists its paths. Add them?
15. **Ruff.** It is installed and passes, but no CI job was specified for it.
    Add one?

## Loads (step 4)

16. **Numbers with `bw`.** What does `load: 20, unit: bw` mean, and how is added
    weight on a bodyweight exercise logged, such as a weighted pull-up?
    Now: `bw` gives no `load_lb`. Added weight only gets a total when the set has
    its own `load_basis`.
17. **Load without a unit.** Should a number with `unit: null` be refused?
    Now: allowed in plans and in `sets`, and `load_lb` is null.
18. **Load basis of a carry.** Only `strength` got `load_basis`. Does `carry` need
    it too? Now: no, the basis of the exercise applies.
19. **Volume per hand.** `per_hand` loads count as is, so two 50 lb dumbbells give
    a volume of 50 per rep, not 100. Is that the number wanted in `v_progress`?
20. **Exercises without an implement.** `default_implement` is required. What does
    a run or a bike use? Now: one of the listed ids has to be picked.
21. **Defaults of old sets.** A set logged without `load_basis` or `implement_id`
    uses the exercise's current default in the views, so changing the catalog
    changes history. Should logging always store both? Now: not required.

## Database (step 4)

22. **Removed exercises without sets.** The spec covers those with sets. Now: every
    exercise missing from the YAML is deactivated, and none is ever deleted.
23. **Skipped workouts.** Should `v_last_session` ignore them? Now: the latest
    workout counts whatever its status, so a skipped one hides earlier sets.
24. **Uncommitted plans.** Should `tracker load plan` refuse a file with
    uncommitted changes? Now: it warns and stores the current commit.

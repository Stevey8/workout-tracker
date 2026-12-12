# Open questions

Points the task left open. "Now" is the current behaviour, usually the most
literal reading of the spec, and is not a decision. Resolved items keep their
number and state the decision.

## Prescriptions (rx)

1. **Rep ranges.** Can `reps` be a range ("8-10") or AMRAP?
   **Resolved:** a whole number, `{min, max}`, or `amrap`.
2. **Load for bodyweight.** With `unit: bw`, is `load` omitted, 0, added weight,
   or a multiple of bodyweight? **Resolved:** `load` is a number or null. With `bw` it
   is an offset from bodyweight, see 16.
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
   its `implement` being in the `equipment` of the exercise? Now: not checked.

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

16. **Numbers with `bw`.** What does `load: 20, unit: bw` mean?
    **Resolved:** a signed offset from bodyweight. Null or 0 is plain bodyweight,
    25 is weighted, -30 is assisted. Only `bw` loads may be negative. Absolute
    loads need a bodyweight log, see TODO.md.
17. **Load without a unit.** Should a number with `unit: null` be refused?
    Now: allowed in plans and in `sets`, and `load_lb` is null.
18. **Load basis of a carry.** Does `carry` need `load_basis` too?
    **Resolved:** yes, with 20 and 21. It is optional, like on `strength`.
19. **Volume per hand.** Do two 50 lb dumbbells count as 50 or 100 per rep?
    **Resolved:** 100. It is 50 when the set has side left or right, or when the
    exercise is unilateral.
20. **Exercises without an implement.** What does a run or a bike use?
    **Resolved:** nothing. The catalog has no default implement, and
    `sets.implement_id` null means no implement.
21. **Defaults of old sets.** Should sets fall back to the catalog?
    **Resolved:** no. The catalog is descriptive only. `implement` and
    `load_basis` are in the plan rx and on each set. Whatever writes a set copies
    missing ones from that day's plan rx. If the plan has none, it leaves them
    null and flags it.

## Database (step 4)

22. **Removed exercises without sets.** The spec covers those with sets. Now: every
    exercise missing from the YAML is deactivated, and none is ever deleted.
23. **Skipped workouts.** Do they count as a previous session?
    **Resolved:** no, and neither does a workout without sets. Partial ones count.
24. **Uncommitted plans.** Should `tracker load plan` refuse a file with
    uncommitted changes? Now: it warns and stores the current commit.
25. **Per-exercise lookup.** How is the previous performance of an exercise found?
    **Resolved:** `v_last_performed` replaces `v_last_session`. Per exercise and
    implement, it gives the sets of the latest workout that has any, across all
    sessions. Done is derived from having sets and is not stored.

## Writing sets

26. **Unit of `bw` offsets.** Is 25 with `unit: bw` in lb or kg? Now: not stored,
    and the views do not convert it.
27. **Same exercise twice in a session.** If the plan has it twice with different
    implements, which rx does a logged set copy from? Now: undefined, as nothing
    writes sets yet.
    Set numbers also have to continue across implements, because
    the unique constraint on `sets` does not include the implement.
28. **No implement or unknown.** `sets.implement_id` null means no implement, but
    also that the plan did not say. Should the flag from 21 be stored, and where?
    Now: the two look the same in the database.
29. **Other equipment.** `equipment` only takes implement ids. Should a bench,
    rack or box be listed somewhere? Now: not possible.

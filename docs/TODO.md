# TODO

## Now: finish V2

**V2 is done when** I can log a workout from plain notes and ask "what did I do last
leg day, and what should I do this week?"

### 1. Review

- [ ] Read the Python agent: `parse.py`, `convert.py`, `agent.py`
- [ ] Check the data in Supabase: `set_log`, `workouts`, `current_plan_sessions`, `exercises`

### 2. Run the agent for real

- [ ] Fill in `.env` and sign in to Claude
- [ ] Run `evals/run.py` on the saved workouts, fix what it misreads
- [ ] Try `workout chat`

### 3. Log Dec 15 to 17 (Tue to Thu)

- [ ] Use the agent, not SQL
- [ ] Save each day as an eval case
- [ ] Add the usual equipment of new exercises to `conventions.json`

### 4. Close out

- [ ] Stamp the plan version of the workout's date, not the latest one
- [ ] Then enter the updated plyo plan: first real test of versions
- [ ] Fill in exercise relations
- [ ] Add a progress view: top weight, reps and volume per exercise
- [ ] CI: run the SQL and Python tests on every push
- [ ] Decide how to back up the hosted database
- [ ] Update the resume notes

### Done

- [x] Plans, versions and readable plan views
- [x] `log_workout`: one call, all or nothing
- [x] Sides, routines, unknown weights
- [x] First Python agent: log and chat

---

## Later: V3 and beyond

### Training

- Goals as data ("progress to 60x7"), not free text
- Pre-workout brief: last sets next to targets
- Progression rules, then planned against done
- RPE
- Swaps that only apply to one plan

### Agent

- Conventions and nicknames in the database, per user
- Learn habits from past logs, and ask before saving them
- Compare cheaper models on the evals

### Demo

- Show how I log, start to finish, with made-up notes
- Hint at other ways to write the same thing: Claude reads them too

### ML

- Exercise embeddings: suggest alternatives, progressions, modifications
- Exercise clustering, progress forecasts

### Data

- Muscle groups per exercise
- Second load on a set, such as a hanging plate
- New measures: jump height, throw speed, heart rate, pace
- Recheck old sets when an exercise's format or side changes

### App and integrations

- Streamlit app, with sign-in
- Apple Health import, Notion sync

### Other users

- Profiles with lb or kg (plates by lookup: 20 kg is 45 lb)
- Shared starter library
- Admin role, only if an app needs one
- Private schema for internal functions
- Before sign-ups: email confirmation, rate limits, privacy note

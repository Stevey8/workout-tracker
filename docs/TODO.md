# TODO

## Now: finish V2

**V2 is done when** I can log a workout from plain notes and ask "what did I do last
leg day, and what should I do this week?"

### 1. Review

- [ ] Read the Python agent: `parse.py`, `convert.py`, `agent.py`
- [ ] Check the data in Supabase: `set_log`, `workout_sessions`, `current_routine_sessions`, `exercise_library`

### 2. Run the agent for real

- [ ] Fill in `.env` and sign in to Claude
- [ ] Run `evals/run.py` on the saved workouts, fix what it misreads
- [ ] Try `workout chat`

### 3. Log Dec 15 to 17 (Tue to Thu)

- [ ] Use the agent, not SQL
- [ ] Save each day as an eval case
- [ ] Add the usual equipment of new exercises to `conventions.json`

### 4. Close out

- [ ] Enter the updated plyo routine: first real test of versions
- [ ] Fill in exercise relationships between my exercises and the starters
- [ ] Set my time zone in `profiles` if it is not New York
- [ ] Add a progress view: top weight, reps and volume per exercise
- [ ] CI: run the SQL and Python tests on every push
- [ ] Decide how to back up the hosted database
- [ ] Update the resume notes

### Done

- [x] Routines with versions, sessions and slots; every workout has a session type
- [x] Starter library shared by all users, per-user time zone
- [x] Plans, versions and readable plan views (now routines)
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
- Swaps that only apply to one routine (`slot_assignments` holds them; nothing writes them yet)
- Program layer: cycles, prescriptions and rep maxes (tables exist, unused)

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
- More starter exercises (a migration with the rows; merge users' copies first)
- Hide a starter for one user
- Admin role, only if an app needs one
- Private schema for internal functions
- Before sign-ups: email confirmation, rate limits, privacy note

"""Command line entry point."""

import argparse
import sys
from pathlib import Path

import psycopg

from tracker import db
from tracker.validate import (
    DEFAULT_EXERCISES,
    STAGES,
    Result,
    load_yaml,
    validate,
    validate_catalog,
)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="tracker", description="Personal workout tracker")
    commands = parser.add_subparsers(required=True, metavar="command")

    catalog = argparse.ArgumentParser(add_help=False)
    catalog.add_argument(
        "--exercises",
        type=Path,
        default=DEFAULT_EXERCISES,
        help="exercise catalog (default: exercises.yaml at the repo root)",
    )

    check = commands.add_parser("validate", parents=[catalog], help="validate a monthly plan")
    check.add_argument("plan", type=Path, help="path to a plan, such as plans/2026-12.yaml")
    check.add_argument(
        "--until",
        choices=STAGES,
        default=STAGES[-1],
        help="last stage to run (default: %(default)s)",
    )
    check.set_defaults(run=run_validate)

    database = commands.add_parser("db", help="manage the database")
    database_commands = database.add_subparsers(required=True, metavar="command")
    migrate = database_commands.add_parser(
        "migrate", help="apply pending migrations and recreate the views"
    )
    migrate.set_defaults(run=run_migrate)

    load = commands.add_parser("load", help="validate YAML and load it into the database")
    load_commands = load.add_subparsers(required=True, metavar="command")
    exercises = load_commands.add_parser(
        "exercises", parents=[catalog], help="load the exercise catalog"
    )
    exercises.set_defaults(run=run_load_exercises)
    plan = load_commands.add_parser("plan", parents=[catalog], help="load a monthly plan")
    plan.add_argument("plan", type=Path, help="path to a plan, such as plans/2026-12.yaml")
    plan.set_defaults(run=run_load_plan)
    return parser


def report(result: Result) -> int:
    """Print the errors of a failed validation and return the exit code."""
    if result.ok:
        return 0
    count = len(result.errors)
    print(f"FAILED at stage '{result.failed_stage}', {count} error(s):", file=sys.stderr)
    for error in result.errors:
        print(f"  - {error}", file=sys.stderr)
    return 1


def run_validate(args: argparse.Namespace) -> int:
    code = report(validate(args.plan, args.exercises, until=args.until))
    if code == 0:
        print(f"OK: {args.plan} (checked up to: {args.until})")
    return code


def run_migrate(args: argparse.Namespace) -> int:
    with db.connect() as conn:
        applied = db.migrate(conn)
    print(f"Applied: {', '.join(applied) or 'nothing, already up to date'}")
    print("Views recreated")
    return 0


def run_load_exercises(args: argparse.Namespace) -> int:
    if code := report(validate_catalog(args.exercises)):
        return code
    with db.connect() as conn:
        loaded = db.load_exercises(conn, load_yaml(args.exercises))
    print(f"Loaded {loaded.upserted} exercise(s)")
    if loaded.deactivated:
        print(f"Deactivated: {', '.join(loaded.deactivated)}")
    return 0


def run_load_plan(args: argparse.Namespace) -> int:
    if code := report(validate(args.plan, args.exercises)):
        return code
    plan = load_yaml(args.plan)
    sha, committed = db.git_state(args.plan)
    if not committed:
        print(
            f"WARNING: {args.plan} is not committed as loaded, so git_sha does not describe it",
            file=sys.stderr,
        )
    with db.connect() as conn:
        db.load_plan(conn, plan, sha)
    print(f"Loaded plan {plan['id']} (git sha: {sha or 'none'})")
    return 0


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        return args.run(args)
    except psycopg.errors.UndefinedTable as exc:
        print(f"ERROR: {exc}\nRun `tracker db migrate` first.", file=sys.stderr)
    except (db.ConfigError, psycopg.Error) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())

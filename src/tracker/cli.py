"""Command line entry point."""

import argparse
import sys
from pathlib import Path

from tracker.validate import DEFAULT_EXERCISES, STAGES, validate


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="tracker", description="Personal workout tracker")
    commands = parser.add_subparsers(dest="command", required=True)

    check = commands.add_parser("validate", help="validate a monthly plan")
    check.add_argument("plan", type=Path, help="path to a plan, such as plans/2026-12.yaml")
    check.add_argument(
        "--exercises",
        type=Path,
        default=DEFAULT_EXERCISES,
        help="exercise catalog (default: exercises.yaml at the repo root)",
    )
    check.add_argument(
        "--until",
        choices=STAGES,
        default=STAGES[-1],
        help="last stage to run (default: %(default)s)",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    result = validate(args.plan, args.exercises, until=args.until)
    if result.ok:
        print(f"OK: {args.plan} (checked up to: {args.until})")
        return 0
    count = len(result.errors)
    print(f"FAILED at stage '{result.failed_stage}', {count} error(s):", file=sys.stderr)
    for error in result.errors:
        print(f"  - {error}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())

"""Validate a monthly plan against the schemas and the exercise catalog.

Stages run in order and stop at the first one that fails:
  1. yaml        both files parse
  2. schema      both files match their JSON Schema
  3. references  ids are unique and every reference resolves
"""

import json
import math
from collections.abc import Iterator
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import yaml
from jsonschema import Draft202012Validator
from jsonschema.exceptions import ValidationError

# Schemas live at the repo root, so the package must be installed with `pip install -e`.
REPO_ROOT = Path(__file__).resolve().parents[2]
SCHEMA_DIR = REPO_ROOT / "schema"
DEFAULT_EXERCISES = REPO_ROOT / "exercises.yaml"

STAGES = ("yaml", "schema", "references")


@dataclass
class Result:
    """Outcome of a run. `failed_stage` is None when everything passed."""

    failed_stage: str | None = None
    errors: list[str] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return self.failed_stage is None


# --- stage 1: YAML -----------------------------------------------------------


class PlanLoader(yaml.SafeLoader):
    """SafeLoader that keeps dates and timestamps as text and rejects duplicate keys.

    By default PyYAML turns 2026-12-01 into a date object and 21:00 into the
    integer 1260, and silently keeps the last of two equal keys.
    """

    def compose_mapping_node(self, anchor: str | None) -> yaml.MappingNode:
        # Checked while composing, because `<<` merges rewrite nodes later on.
        node = super().compose_mapping_node(anchor)
        seen = set()
        for key_node, _ in node.value:
            if not isinstance(key_node, yaml.ScalarNode):
                continue
            if key_node.value in seen:
                raise yaml.constructor.ConstructorError(
                    None, None, f"duplicate key {key_node.value!r}", key_node.start_mark
                )
            seen.add(key_node.value)
        return node


PlanLoader.add_constructor(
    "tag:yaml.org,2002:timestamp", lambda loader, node: loader.construct_scalar(node)
)


def _construct_int(loader: PlanLoader, node: yaml.ScalarNode) -> int | str:
    return node.value if ":" in node.value else loader.construct_yaml_int(node)


def _construct_float(loader: PlanLoader, node: yaml.ScalarNode) -> float:
    value = loader.construct_yaml_float(node)
    if not math.isfinite(value):  # JSON has no .nan or .inf
        raise yaml.constructor.ConstructorError(
            None, None, f"{node.value} is not a finite number", node.start_mark
        )
    return value


PlanLoader.add_constructor("tag:yaml.org,2002:int", _construct_int)
PlanLoader.add_constructor("tag:yaml.org,2002:float", _construct_float)


def load_yaml(path: Path) -> Any:
    # Bytes, so that PyYAML reports bad encodings as a YAMLError.
    return yaml.load(path.read_bytes(), Loader=PlanLoader)


# --- stage 2: schema ---------------------------------------------------------


def _explain(error: ValidationError) -> Iterator[str]:
    """Replace a vague `oneOf` or `anyOf` failure with the errors that matter."""
    if error.validator == "anyOf":
        yield f"{error.json_path}: {error.instance!r} is not {error.schema['description']}"
        return
    if error.validator != "oneOf":
        yield f"{error.json_path}: {error.message}"
        return

    # Branches that only list required keys, such as meters | minutes.
    if all(set(branch) == {"required"} for branch in error.validator_value):
        keys = ", ".join(key for branch in error.validator_value for key in branch["required"])
        yield f"{error.json_path}: exactly one of these is required: {keys}"
        return

    # Branches discriminated by `type`: report only the branch the author chose.
    if not isinstance(error.instance, dict):
        yield f"{error.json_path}: {error.instance!r} is not of type 'object'"
        return
    if "type" not in error.instance:
        yield f"{error.json_path}: 'type' is a required property"
        return
    branches: dict[int, list[ValidationError]] = {}
    for child in error.context:
        branches.setdefault(child.schema_path[0], []).append(child)
    allowed = []
    for children in branches.values():
        mismatch = next((c for c in children if c.validator == "const"), None)
        if mismatch is None:
            for child in children:
                yield from _explain(child)
            return
        allowed.append(mismatch.validator_value)
    yield f"{error.json_path}.type: {error.instance['type']!r} is not one of {allowed}"


def check_schema(document: Any, schema_name: str) -> list[str]:
    schema = json.loads((SCHEMA_DIR / schema_name).read_text(encoding="utf-8"))
    validator = Draft202012Validator(schema, format_checker=Draft202012Validator.FORMAT_CHECKER)
    errors = sorted(validator.iter_errors(document), key=lambda e: e.json_path)
    return [message for error in errors for message in _explain(error)]


# --- stage 3: references -----------------------------------------------------


def check_catalog(catalog: dict) -> list[str]:
    """Exercise ids are unique."""
    errors = []
    seen: dict[str, int] = {}
    for index, exercise in enumerate(catalog["exercises"]):
        first = seen.setdefault(exercise["id"], index)
        if first != index:
            errors.append(
                f"$.exercises[{index}].id: duplicate id {exercise['id']!r}, "
                f"already used by exercises[{first}]"
            )
    return errors


def check_references(plan: dict, catalog: dict) -> list[str]:
    """References resolve, and the rules that a JSON Schema cannot express hold."""
    errors = []
    categories = {exercise["id"]: exercise["category"] for exercise in catalog["exercises"]}

    for session_id, session in plan["sessions"].items():
        seen: dict[int, int] = {}
        for index, item in enumerate(session["items"]):
            where = f"$.sessions.{session_id}.items[{index}]"
            exercise_id, rx = item["exercise_id"], item["rx"]
            if exercise_id not in categories:
                errors.append(f"{where}.exercise_id: unknown exercise {exercise_id!r}")
            elif rx["type"] == "distance" and categories[exercise_id] != "cardio":
                errors.append(
                    f"{where}.rx.type: distance is for cardio only, "
                    f"{exercise_id!r} is {categories[exercise_id]}"
                )
            reps = rx.get("reps")
            if isinstance(reps, dict) and reps["min"] > reps["max"]:
                errors.append(f"{where}.rx.reps: min {reps['min']} is above max {reps['max']}")
            first = seen.setdefault(item["order"], index)
            if first != index:
                errors.append(
                    f"{where}.order: duplicate order {item['order']}, "
                    f"already used by items[{first}]"
                )

    for index, entry in enumerate(plan["schedule"]):
        if entry["session"] not in plan["sessions"]:
            errors.append(f"$.schedule[{index}].session: unknown session {entry['session']!r}")
    return errors


# --- all stages --------------------------------------------------------------


def _read(paths: list[Path]) -> tuple[list[Any], list[str]]:
    """Parse every file, collecting the errors of all of them."""
    documents, errors = [], []
    for path in paths:
        try:
            documents.append(load_yaml(path))
        except (OSError, yaml.YAMLError) as exc:
            errors.append(f"{path}: {exc}")
    return documents, errors


def _prefixed(path: Path, messages: list[str]) -> list[str]:
    return [f"{path}: {message}" for message in messages]


def validate(
    plan_path: Path, exercises_path: Path = DEFAULT_EXERCISES, until: str = STAGES[-1]
) -> Result:
    """Run the stages in order on a plan and its catalog, up to and including `until`."""
    documents, errors = _read([plan_path, exercises_path])
    if errors:
        return Result("yaml", errors)
    if until == "yaml":
        return Result()
    plan, catalog = documents

    errors = _prefixed(plan_path, check_schema(plan, "plan.schema.json"))
    errors += _prefixed(exercises_path, check_schema(catalog, "exercises.schema.json"))
    if errors:
        return Result("schema", errors)
    if until == "schema":
        return Result()

    errors = _prefixed(plan_path, check_references(plan, catalog))
    errors += _prefixed(exercises_path, check_catalog(catalog))
    return Result("references", errors) if errors else Result()


def validate_catalog(exercises_path: Path = DEFAULT_EXERCISES) -> Result:
    """Run every stage on the catalog alone."""
    documents, errors = _read([exercises_path])
    if errors:
        return Result("yaml", errors)
    if errors := _prefixed(exercises_path, check_schema(documents[0], "exercises.schema.json")):
        return Result("schema", errors)
    if errors := _prefixed(exercises_path, check_catalog(documents[0])):
        return Result("references", errors)
    return Result()

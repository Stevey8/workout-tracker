"""How one user writes their logs. Data, not code: every user has their own file.

The parser follows these rules; the database only ever sees the standard values.
"""

from pathlib import Path
from typing import Literal

from pydantic import BaseModel, ConfigDict

PATH = Path("conventions.json")
Written = Literal["per_side", "total"]


class Conventions(BaseModel):
    model_config = ConfigDict(extra="forbid")

    time_zone: str = "America/New_York"
    default_sets: int | None = None
    # What a weight in the notes means, by load type. Not listed: the total.
    weight_written_as: dict[str, Written] = {}
    bar_lb: dict[str, float] = {}
    # Load type an exercise is normally done with, by slug.
    equipment: dict[str, str] = {}
    # The user's own names for exercises, to slugs.
    nicknames: dict[str, str] = {}

    @classmethod
    def load(cls, path: Path = PATH) -> "Conventions":
        return cls.model_validate_json(path.read_text()) if path.exists() else cls()

    def save(self, path: Path = PATH) -> None:
        path.write_text(self.model_dump_json(indent=2) + "\n")

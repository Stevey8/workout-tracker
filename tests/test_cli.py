import subprocess

import pytest

from tracker import db
from tracker.cli import main


def test_missing_database_url_is_explained(monkeypatch, capsys, tmp_path):
    monkeypatch.delenv("DATABASE_URL", raising=False)
    monkeypatch.setattr(db, "REPO_ROOT", tmp_path)  # ignore a local .env
    assert main(["db", "migrate"]) == 1
    assert "DATABASE_URL is not set" in capsys.readouterr().err


@pytest.fixture
def repo(tmp_path):
    def git(*args):
        identity = ["-c", "user.name=test", "-c", "user.email=test@example.com"]
        command = ["git", "-C", str(tmp_path), *identity, "-c", "commit.gpgsign=false", *args]
        return subprocess.run(command, check=True, capture_output=True, text=True).stdout.strip()

    git("init")
    (tmp_path / "plan.yaml").write_text("id: 1\n")
    git("add", ".")
    git("commit", "-m", "test")
    return tmp_path, git("rev-parse", "HEAD")


def test_git_state(repo):
    path, sha = repo
    plan = path / "plan.yaml"
    assert db.git_state(plan) == (sha, True)
    plan.write_text("id: 2\n")
    assert db.git_state(plan) == (sha, False)

import os
import uuid

import psycopg
import pytest
from psycopg import sql
from psycopg.conninfo import make_conninfo

from tracker import db

# The server of docker-compose.yml. DATABASE_URL is deliberately not used here:
# it may point at the real database, and tests create and drop databases.
LOCAL_SERVER = "postgresql://postgres:postgres@localhost:5432/postgres"


@pytest.fixture(scope="session")
def server():
    """Admin connection to the test server. Skips if the default one is not running."""
    configured = os.environ.get("TEST_DATABASE_URL")
    try:
        conn = psycopg.connect(configured or LOCAL_SERVER, autocommit=True, connect_timeout=3)
    except psycopg.OperationalError as exc:
        if configured:
            raise
        pytest.skip(f"no test database, run `docker compose up -d --wait` ({exc})")
    with conn:
        yield conn


@pytest.fixture
def empty_url(server):
    """URL of a new empty database, dropped after the test."""
    name = f"tracker_test_{uuid.uuid4().hex}"
    server.execute(sql.SQL("create database {}").format(sql.Identifier(name)))
    yield make_conninfo(server.info.dsn, password=server.info.password, dbname=name)
    server.execute(sql.SQL("drop database {} with (force)").format(sql.Identifier(name)))


@pytest.fixture
def empty_conn(empty_url):
    with psycopg.connect(empty_url, autocommit=True) as conn:
        yield conn


@pytest.fixture
def conn(empty_conn):
    """Connection to a migrated database."""
    db.migrate(empty_conn)
    return empty_conn

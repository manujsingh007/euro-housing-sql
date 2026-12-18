import os

import psycopg

DEFAULT_URL = "postgresql://housing:housing@localhost:5432/housing"


def connect() -> psycopg.Connection:
    return psycopg.connect(os.environ.get("DATABASE_URL", DEFAULT_URL))

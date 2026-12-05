import os
import time
import psycopg2

DB_HOST = os.environ["DB_HOST"]
DB_NAME = os.environ.get("DB_NAME", "marketplace")
DB_USER = os.environ.get("DB_USER", "tccadmin")
DB_PASS = os.environ["DB_PASS"]
DB_PORT = int(os.environ.get("DB_PORT", "5432"))


def connect():
    return psycopg2.connect(
        host=DB_HOST, dbname=DB_NAME, user=DB_USER,
        password=DB_PASS, port=DB_PORT, connect_timeout=30,
    )


def timed_connect():
    """Mede o tempo de abertura de uma conexao nova, em milissegundos."""
    start = time.perf_counter()
    conn = connect()
    elapsed = (time.perf_counter() - start) * 1000
    conn.close()
    return elapsed


TABLES = """
CREATE TABLE {s}.services (
  id UUID PRIMARY KEY, name VARCHAR(120), price_cents INTEGER,
  duration_minutes INTEGER, active BOOLEAN, created_at TIMESTAMP);
CREATE TABLE {s}.availability (
  id UUID PRIMARY KEY, weekday SMALLINT, starts_at TIME,
  ends_at TIME, blocked_date DATE, created_at TIMESTAMP);
CREATE TABLE {s}.customers (
  id UUID PRIMARY KEY, cognito_sub VARCHAR(36), display_name VARCHAR(120),
  notes TEXT, created_at TIMESTAMP);
CREATE TABLE {s}.appointments (
  id UUID PRIMARY KEY, service_id UUID, customer_id UUID,
  scheduled_at TIMESTAMP, status VARCHAR(20), created_at TIMESTAMP);
"""


def schema_count(conn):
    with conn.cursor() as cur:
        cur.execute(
            "SELECT count(*) FROM information_schema.schemata "
            "WHERE schema_name LIKE 'tenant_%'"
        )
        return cur.fetchone()[0]
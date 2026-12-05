"""Coleta as variaveis dependentes de uma medicao e grava uma linha no CSV."""
import csv
import os
import random
import statistics
import sys
import time
import uuid
from datetime import datetime
from pathlib import Path

from db import connect, timed_connect, TABLES

REPS = int(os.environ.get("REPS", "30"))
RESULTS = Path(__file__).resolve().parent.parent / "results"

CAMPOS = [
    "timestamp", "level", "run", "schemas", "reps",
    "conn_median_ms", "conn_stdev_ms",
    "query_median_ms", "query_stdev_ms",
    "onboard_median_ms", "onboard_stdev_ms",
    "migration_total_ms",
    "pg_class_rows", "db_size_bytes",
    "pg_class_bytes", "pg_attribute_bytes",
    "dead_pg_class", "dead_pg_attribute",
]


def list_schemas(conn):
    with conn.cursor() as cur:
        cur.execute(
            "SELECT schema_name FROM information_schema.schemata "
            "WHERE schema_name LIKE 'tenant_%'"
        )
        return [r[0] for r in cur.fetchall()]


def measure_connection():
    return [timed_connect() for _ in range(REPS)]


def measure_query(conn, schemas):
    out = []
    for _ in range(REPS):
        s = random.choice(schemas)
        with conn.cursor() as cur:
            start = time.perf_counter()
            cur.execute(f"SELECT count(*) FROM {s}.appointments")
            cur.fetchone()
            out.append((time.perf_counter() - start) * 1000)
    return out


def measure_onboarding(conn):
    """Tempo de criar um schema novo com o banco ja povoado."""
    out = []
    for _ in range(REPS):
        name = "tenant_" + uuid.uuid4().hex[:12]
        with conn.cursor() as cur:
            start = time.perf_counter()
            cur.execute(f"CREATE SCHEMA {name}")
            cur.execute(TABLES.format(s=name))
            out.append((time.perf_counter() - start) * 1000)
            cur.execute(f"DROP SCHEMA {name} CASCADE")
    return out


def measure_migration(conn, schemas):
    """Propaga um ALTER TABLE por todos os schemas e desfaz em seguida."""
    start = time.perf_counter()
    try:
        with conn.cursor() as cur:
            for s in schemas:
                cur.execute(
                    f"ALTER TABLE {s}.services "
                    "ADD COLUMN IF NOT EXISTS mig_test SMALLINT"
                )
        forward = time.perf_counter() - start
    finally:
        with conn.cursor() as cur:
            for s in schemas:
                cur.execute(
                    f"ALTER TABLE {s}.services DROP COLUMN IF EXISTS mig_test"
                )
    return forward * 1000


def catalog_state(conn):
    """Tamanho do catalogo e indicadores do bloat gerado pelas medicoes.

    Duas familias de indicador. O tamanho fisico das tabelas de catalogo
    e exato e imediato. As tuplas mortas vem do coletor de estatisticas,
    que e assincrono: servem de apoio, nao de medida principal.
    """
    with conn.cursor() as cur:
        cur.execute("SELECT count(*) FROM pg_class")
        pg_class = cur.fetchone()[0]
        cur.execute("SELECT pg_database_size(current_database())")
        size = cur.fetchone()[0]
        cur.execute(
            "SELECT pg_total_relation_size('pg_catalog.pg_class'), "
            "       pg_total_relation_size('pg_catalog.pg_attribute')"
        )
        class_bytes, attr_bytes = cur.fetchone()
        cur.execute(
            "SELECT relname, n_dead_tup FROM pg_stat_sys_tables "
            "WHERE relname IN ('pg_class', 'pg_attribute')"
        )
        dead = dict(cur.fetchall())
    return (pg_class, size, class_bytes, attr_bytes,
            dead.get("pg_class", 0), dead.get("pg_attribute", 0))


def run(level, run=1):
    conn = connect()
    conn.autocommit = True
    schemas = list_schemas(conn)
    n = len(schemas)
    print(f"    {n} schemas, {REPS} repeticoes por variavel", flush=True)

    conn_ms = measure_connection()
    query_ms = measure_query(conn, schemas)
    onboard_ms = measure_onboarding(conn)
    migration_ms = measure_migration(conn, schemas)
    (pg_class, db_size, class_bytes, attr_bytes,
     dead_class, dead_attr) = catalog_state(conn)
    conn.close()

    row = {
        "timestamp": datetime.utcnow().isoformat(),
        "level": level,
        "run": run,
        "schemas": n,
        "reps": REPS,
        "conn_median_ms": round(statistics.median(conn_ms), 2),
        "conn_stdev_ms": round(statistics.pstdev(conn_ms), 2),
        "query_median_ms": round(statistics.median(query_ms), 3),
        "query_stdev_ms": round(statistics.pstdev(query_ms), 3),
        "onboard_median_ms": round(statistics.median(onboard_ms), 2),
        "onboard_stdev_ms": round(statistics.pstdev(onboard_ms), 2),
        "migration_total_ms": round(migration_ms, 1),
        "pg_class_rows": pg_class,
        "db_size_bytes": db_size,
        "pg_class_bytes": class_bytes,
        "pg_attribute_bytes": attr_bytes,
        "dead_pg_class": dead_class,
        "dead_pg_attribute": dead_attr,
    }

    RESULTS.mkdir(parents=True, exist_ok=True)
    path = RESULTS / "measurements.csv"
    novo = not path.exists()
    with open(path, "a", newline="") as f:
        w = csv.DictWriter(f, fieldnames=CAMPOS)
        if novo:
            w.writeheader()
        w.writerow(row)

    print(f"    conexao {row['conn_median_ms']} ms  |  "
          f"consulta {row['query_median_ms']} ms  |  "
          f"onboarding {row['onboard_median_ms']} ms  |  "
          f"migration {row['migration_total_ms']} ms", flush=True)
    return row


if __name__ == "__main__":
    run(sys.argv[1] if len(sys.argv) > 1 else "manual",
        int(sys.argv[2]) if len(sys.argv) > 2 else 1)
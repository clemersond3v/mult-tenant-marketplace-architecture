import os
import sys
import time
import uuid
from datetime import datetime, timedelta

from psycopg2.extras import execute_values

from db import connect, TABLES, schema_count

SEED_ROWS = int(os.environ.get("SEED_ROWS", "20"))


def seed(cur, schema):
    """Insere um volume pequeno e constante de dados por tenant."""
    base = datetime(2027, 1, 1)
    rows = [
        (str(uuid.uuid4()), str(uuid.uuid4()), str(uuid.uuid4()),
         base + timedelta(hours=i), "confirmed", base)
        for i in range(SEED_ROWS)
    ]
    execute_values(
        cur,
        f"INSERT INTO {schema}.appointments "
        "(id, service_id, customer_id, scheduled_at, status, created_at) VALUES %s",
        rows,
    )


def create_batch(target):
    conn = connect()
    conn.autocommit = True
    current = schema_count(conn)
    to_create = target - current
    if to_create <= 0:
        print(f"    ja existem {current} schemas", flush=True)
        conn.close()
        return

    print(f"    criando {to_create} schemas com {SEED_ROWS} registros cada "
          f"(atual: {current})", flush=True)
    start = time.perf_counter()
    with conn.cursor() as cur:
        for i in range(to_create):
            name = "tenant_" + uuid.uuid4().hex[:12]
            cur.execute(f"CREATE SCHEMA {name}")
            cur.execute(TABLES.format(s=name))
            if SEED_ROWS:
                seed(cur, name)
            if (i + 1) % 500 == 0:
                print(f"      {i + 1}/{to_create}  "
                      f"({time.perf_counter() - start:.0f}s)", flush=True)
    total = time.perf_counter() - start
    print(f"    concluido em {total:.1f}s "
          f"({total / to_create * 1000:.1f} ms/schema)", flush=True)
    conn.close()


if __name__ == "__main__":
    create_batch(int(sys.argv[1]))
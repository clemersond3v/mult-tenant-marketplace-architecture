#!/bin/bash
# =============================================================================
# Bootstrap da maquina de execucao do experimento — rodada com repeticoes
# Cole este arquivo inteiro no terminal do Session Manager e pressione Enter.
# =============================================================================
set -e

echo "==> instalando dependencias"
sudo dnf install -y python3-pip nano >/dev/null 2>&1 || sudo dnf install -y python3-pip nano
pip3 install --user --quiet psycopg2-binary

echo "==> criando diretorios"
mkdir -p ~/experiment/scripts ~/experiment/results
cd ~/experiment/scripts

echo "==> escrevendo db.py"
cat > db.py <<'PYEOF'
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
PYEOF

echo "==> escrevendo provision.py"
cat > provision.py <<'PYEOF'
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
PYEOF

echo "==> escrevendo measure.py"
cat > measure.py <<'PYEOF'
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
PYEOF

echo "==> escrevendo run_experiment.py"
cat > run_experiment.py <<'PYEOF'
"""
Orquestra a escada completa do experimento.

Para cada nivel: provisiona os schemas ate o alvo e executa N medicoes
independentes, com tentativa de vacuum de catalogo entre elas.

Uso:
    python3 run_experiment.py                 # escada padrao
    python3 run_experiment.py 100 500 1000    # niveis especificos

Variaveis de ambiente:
    DB_HOST, DB_PASS   obrigatorias
    REPS               repeticoes por variavel dentro de cada medicao (30)
    RUNS               medicoes independentes por nivel (3)
    SEED_ROWS          registros semeados por tenant (20)
"""
import os
import sys
import time
import traceback
from datetime import datetime

from db import connect
from provision import create_batch
from measure import run as measure_run

LEVELS = [100, 500, 1000, 5000, 10000]
RUNS = int(os.environ.get("RUNS", "3"))


def try_vacuum():
    """Tenta reduzir o bloat de catalogo entre medicoes.

    O usuario master do Aurora pertence a rds_superuser, que pode nao ter
    permissao de vacuum sobre catalogos do sistema. Nesse caso o PostgreSQL
    emite um aviso e pula a tabela, sem erro. Registramos o que aconteceu.
    """
    conn = connect()
    conn.autocommit = True
    notices = []
    conn.notices = notices
    status = "ok"
    start = time.perf_counter()
    try:
        with conn.cursor() as cur:
            cur.execute("VACUUM pg_catalog.pg_class")
            cur.execute("VACUUM pg_catalog.pg_attribute")
            cur.execute("VACUUM pg_catalog.pg_type")
            cur.execute("VACUUM pg_catalog.pg_depend")
    except Exception as exc:
        status = f"erro: {type(exc).__name__}"
    elapsed = time.perf_counter() - start
    skipped = [n for n in notices if "skipping" in n.lower()]
    if skipped:
        status = "pulado (sem permissao)"
    conn.close()
    return status, elapsed


def main(levels):
    inicio = datetime.now()
    print("=" * 62)
    print(f"escada: {levels}")
    print(f"medicoes por nivel: {RUNS}  |  repeticoes por variavel: "
          f"{os.environ.get('REPS', '30')}")
    print(f"inicio: {inicio:%H:%M:%S}")
    print("=" * 62, flush=True)

    for level in levels:
        print(f"\n--- nivel {level} ---", flush=True)
        t0 = time.perf_counter()
        create_batch(level)
        print(f"provisionamento: {time.perf_counter() - t0:.1f}s", flush=True)

        for run in range(1, RUNS + 1):
            print(f"\n  medicao {run}/{RUNS} do nivel {level}", flush=True)
            try:
                measure_run(str(level), run=run)
            except Exception:
                print("  FALHOU:", flush=True)
                traceback.print_exc()
                print("  seguindo para a proxima medicao", flush=True)
                continue

            if run < RUNS:
                status, secs = try_vacuum()
                print(f"  vacuum de catalogo: {status} ({secs:.1f}s)",
                      flush=True)

    fim = datetime.now()
    print("\n" + "=" * 62)
    print(f"concluido em {(fim - inicio).total_seconds() / 60:.1f} minutos")
    print("resultados em ../results/measurements.csv")
    print("=" * 62)
    resumo()


def resumo():
    """Imprime a mediana por nivel, para leitura imediata do resultado."""
    import csv
    import statistics
    from pathlib import Path

    path = Path(__file__).resolve().parent.parent / "results" / "measurements.csv"
    if not path.exists():
        return
    linhas = list(csv.DictReader(open(path)))
    niveis = sorted({int(r["level"]) for r in linhas})

    print("\nmediana por nivel (entre as medicoes do nivel)\n")
    cab = (f"{'nivel':>7} {'n':>3} {'conexao':>9} {'consulta':>9} "
           f"{'onboard':>9} {'onb min':>9} {'onb max':>9} {'migr/schema':>12}")
    print(cab)
    print("-" * len(cab))
    for nv in niveis:
        g = [r for r in linhas if int(r["level"]) == nv]
        f = lambda k: [float(r[k]) for r in g]
        onb = f("onboard_median_ms")
        mig = [float(r["migration_total_ms"]) / int(r["schemas"]) for r in g]
        print(f"{nv:>7} {len(g):>3} "
              f"{statistics.median(f('conn_median_ms')):>9.2f} "
              f"{statistics.median(f('query_median_ms')):>9.3f} "
              f"{statistics.median(onb):>9.2f} {min(onb):>9.2f} "
              f"{max(onb):>9.2f} {statistics.median(mig):>12.3f}")
    print("\nvalores em milissegundos; n = medicoes por nivel")


if __name__ == "__main__":
    args = [int(a) for a in sys.argv[1:]] or LEVELS
    main(args)
PYEOF


echo "==> verificando a instalacao"
python3 -c "import psycopg2; print('psycopg2 ok')"

echo ""
echo "============================================================"
echo "Ambiente pronto em ~/experiment/scripts"
echo ""
echo "Proximos passos:"
echo "  export DB_HOST=<endpoint do aurora>"
echo "  export DB_PASS=<senha do banco>"
echo "  export REPS=30"
echo "  export RUNS=3"
echo "  cd ~/experiment/scripts"
echo "  python3 -c \"from db import timed_connect; print(timed_connect(), 'ms')\""
echo "  python3 run_experiment.py"
echo "============================================================"
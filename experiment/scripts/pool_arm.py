"""Braco Pool: contraste com o modelo de schema por tenant.

Cria um unico schema com tabelas compartilhadas e coluna tenant_id,
carrega a mesma massa de dados da escada Bridge (SEED_ROWS registros por
tenant) e mede a latencia da mesma consulta logica: quantos agendamentos
um tenant possui.

No modelo Bridge a consulta e:
    SELECT count(*) FROM tenant_abc.appointments
No modelo Pool a consulta equivalente e:
    SELECT count(*) FROM pool.appointments WHERE tenant_id = %s

Mede-se o Pool em duas configuracoes, com e sem indice em tenant_id, para
mostrar de que a viabilidade do modelo depende.

Uso:
    python3 pool_arm.py

Variaveis de ambiente:
    DB_HOST, DB_PASS   obrigatorias
    TENANTS            tenants a simular (padrao: schemas ja existentes)
    SEED_ROWS          registros por tenant (padrao 20, igual a escada)
    REPS               repeticoes da medicao (padrao 30, igual a escada)
"""
import csv
import os
import random
import statistics
import time
import uuid
from datetime import datetime, timedelta
from pathlib import Path

from psycopg2.extras import execute_values

from db import connect, schema_count

SEED_ROWS = int(os.environ.get("SEED_ROWS", "20"))
REPS = int(os.environ.get("REPS", "30"))
LOTE = 5000

RESULTS = Path(__file__).resolve().parent.parent / "results"
CSV_PATH = RESULTS / "pool-arm.csv"
CAMPOS = ["timestamp", "tenants", "linhas", "reps", "configuracao",
          "query_median_ms", "query_stdev_ms", "query_min_ms", "query_max_ms",
          "tabela_bytes", "indice_bytes"]

POOL_DDL = """
DROP SCHEMA IF EXISTS pool CASCADE;
CREATE SCHEMA pool;
CREATE TABLE pool.services (
  id UUID PRIMARY KEY, tenant_id UUID, name VARCHAR(120), price_cents INTEGER,
  duration_minutes INTEGER, active BOOLEAN, created_at TIMESTAMP);
CREATE TABLE pool.availability (
  id UUID PRIMARY KEY, tenant_id UUID, weekday SMALLINT, starts_at TIME,
  ends_at TIME, blocked_date DATE, created_at TIMESTAMP);
CREATE TABLE pool.customers (
  id UUID PRIMARY KEY, tenant_id UUID, cognito_sub VARCHAR(36),
  display_name VARCHAR(120), notes TEXT, created_at TIMESTAMP);
CREATE TABLE pool.appointments (
  id UUID PRIMARY KEY, tenant_id UUID, service_id UUID, customer_id UUID,
  scheduled_at TIMESTAMP, status VARCHAR(20), created_at TIMESTAMP);
"""


def criar_pool(conn, tenants):
    """Cria o schema compartilhado e carrega a mesma massa de dados."""
    print(f"    criando schema pool e carregando "
          f"{tenants * SEED_ROWS:,} registros".replace(",", "."), flush=True)
    ids = [str(uuid.uuid4()) for _ in range(tenants)]
    base = datetime(2027, 1, 1)
    start = time.perf_counter()
    with conn.cursor() as cur:
        cur.execute(POOL_DDL)
        buffer = []
        for n, tid in enumerate(ids, 1):
            buffer.extend(
                (str(uuid.uuid4()), tid, str(uuid.uuid4()), str(uuid.uuid4()),
                 base + timedelta(hours=i), "confirmed", base)
                for i in range(SEED_ROWS)
            )
            if len(buffer) >= LOTE or n == tenants:
                execute_values(
                    cur,
                    "INSERT INTO pool.appointments (id, tenant_id, service_id,"
                    " customer_id, scheduled_at, status, created_at) VALUES %s",
                    buffer,
                )
                buffer = []
            if n % 2000 == 0:
                print(f"      {n}/{tenants} tenants "
                      f"({time.perf_counter() - start:.0f}s)", flush=True)
        cur.execute("ANALYZE pool.appointments")
    print(f"    carga concluida em {time.perf_counter() - start:.1f}s",
          flush=True)
    return ids


def medir(conn, ids):
    """Mede a consulta equivalente a do Bridge, sorteando um tenant por vez."""
    out = []
    for _ in range(REPS):
        tid = random.choice(ids)
        with conn.cursor() as cur:
            start = time.perf_counter()
            cur.execute(
                "SELECT count(*) FROM pool.appointments WHERE tenant_id = %s",
                (tid,),
            )
            cur.fetchone()
            out.append((time.perf_counter() - start) * 1000)
    return out


def tamanhos(conn):
    with conn.cursor() as cur:
        cur.execute("SELECT pg_table_size('pool.appointments'),"
                    " pg_indexes_size('pool.appointments')")
        return cur.fetchone()


def plano(conn):
    """Registra o plano escolhido, para o texto poder afirmar qual foi."""
    with conn.cursor() as cur:
        cur.execute("EXPLAIN SELECT count(*) FROM pool.appointments"
                    " WHERE tenant_id = %s", (str(uuid.uuid4()),))
        return " | ".join(l[0].strip() for l in cur.fetchall()[:2])


def registrar(linha):
    RESULTS.mkdir(parents=True, exist_ok=True)
    novo = not CSV_PATH.exists()
    with open(CSV_PATH, "a", newline="") as f:
        w = csv.DictWriter(f, fieldnames=CAMPOS)
        if novo:
            w.writeheader()
        w.writerow(linha)


def rodar(conn, ids, tenants, configuracao):
    amostras = medir(conn, ids)
    tab, idx = tamanhos(conn)
    linha = {
        "timestamp": datetime.now().isoformat(timespec="seconds"),
        "tenants": tenants,
        "linhas": tenants * SEED_ROWS,
        "reps": REPS,
        "configuracao": configuracao,
        "query_median_ms": round(statistics.median(amostras), 3),
        "query_stdev_ms": round(statistics.stdev(amostras), 3),
        "query_min_ms": round(min(amostras), 3),
        "query_max_ms": round(max(amostras), 3),
        "tabela_bytes": tab,
        "indice_bytes": idx,
    }
    registrar(linha)
    print(f"    {configuracao}: mediana {linha['query_median_ms']} ms "
          f"(min {linha['query_min_ms']}, max {linha['query_max_ms']})",
          flush=True)
    print(f"    plano: {plano(conn)}", flush=True)
    return linha


def main():
    conn = connect()
    conn.autocommit = True

    existentes = schema_count(conn)
    tenants = int(os.environ.get("TENANTS", existentes or 10000))
    print("=" * 62)
    print(f"braco Pool — {tenants} tenants, {SEED_ROWS} registros cada, "
          f"{REPS} repeticoes")
    print(f"schemas tenant_* presentes no banco: {existentes}")
    print("=" * 62, flush=True)

    ids = criar_pool(conn, tenants)

    print("\n--- Pool com indice em tenant_id ---", flush=True)
    with conn.cursor() as cur:
        cur.execute("CREATE INDEX idx_pool_tenant"
                    " ON pool.appointments (tenant_id)")
        cur.execute("ANALYZE pool.appointments")
    com = rodar(conn, ids, tenants, "pool_com_indice")

    print("\n--- Pool sem indice em tenant_id ---", flush=True)
    with conn.cursor() as cur:
        cur.execute("DROP INDEX pool.idx_pool_tenant")
        cur.execute("ANALYZE pool.appointments")
    sem = rodar(conn, ids, tenants, "pool_sem_indice")

    print("\n" + "=" * 62)
    print("resumo do braco Pool")
    print("=" * 62)
    print(f"  com indice: {com['query_median_ms']:>8.3f} ms")
    print(f"  sem indice: {sem['query_median_ms']:>8.3f} ms")
    print(f"\n  tabela compartilhada: "
          f"{com['tabela_bytes'] / 1048576:.1f} MB")
    print(f"  indice em tenant_id:  "
          f"{com['indice_bytes'] / 1048576:.1f} MB")
    print(f"\nresultados em {CSV_PATH}")
    conn.close()


if __name__ == "__main__":
    main()

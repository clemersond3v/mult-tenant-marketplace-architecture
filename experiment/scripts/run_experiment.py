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
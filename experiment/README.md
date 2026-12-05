# Experimento — comportamento do isolamento por schema em escala

Protocolo, scripts e resultados do experimento controlado conduzido no TCC
*Arquitetura multi-tenant na AWS para plataformas de marketplace: decisões,
trade-offs e comportamento do isolamento por schema em escala*.

O objetivo é observar como a estratégia de isolamento de tenants por schema
(modelo Bridge, registrado na ADR-001) se comporta à medida que o número de
tenants cresce.

> **Revisão de dez/2026.** A primeira rodada (set/2026) mediu cada nível uma
> única vez. O nível de 10.000 schemas apresentou variabilidade alta entre
> execuções repetidas do mesmo nível, o que impediu quantificar o efeito
> observado. O protocolo foi revisto: três medições independentes por nível e
> registro explícito do bloat de catálogo gerado pela própria medição.

---

## 1. Ambiente

Valores fixos. Alterar qualquer um invalida a comparação entre rodadas.

| Item | Valor |
|---|---|
| Provedor | Amazon Web Services |
| Região | us-east-1 |
| Banco de dados | Aurora PostgreSQL |
| Versão do engine | 17.11 |
| Classe da instância | db.t4g.medium |
| Instâncias no cluster | 1 (writer, sem réplica) |
| Modo | provisionado (não Serverless) |
| Performance Insights | habilitado, retenção de 7 dias |
| Máquina de execução | EC2 t3.micro, subnet privada, mesma região |
| Acesso à máquina | AWS Systems Manager Session Manager |

A instância é provisionada, e não Serverless v2, porque o autoscaling alteraria
a capacidade durante a medição e impediria atribuir a variação observada ao
número de schemas.

A EC2 é instrumento de medição, não componente da arquitetura proposta. Ela
existe para que as medições partam de dentro da VPC, eliminando a variação da
rede externa do resultado.

---

## 2. Desenho experimental

**Variável independente**

Número de schemas de tenant provisionados na instância. Níveis medidos:
100, 500, 1.000, 5.000 e 10.000, construídos de forma incremental.

**Variáveis dependentes**

| Variável | Unidade | O que mede |
|---|---|---|
| `conn_median_ms` | ms | tempo de abertura de uma conexão nova |
| `query_median_ms` | ms | planejamento e execução de consulta simples em schema aleatório |
| `onboard_median_ms` | ms | criação de um schema novo com as 4 tabelas (onboarding de um tenant) |
| `migration_total_ms` | ms | propagação de um `ALTER TABLE` por todos os schemas |
| `pg_class_rows` | contagem | linhas no catálogo (tabelas, índices, sequências) |
| `db_size_bytes` | bytes | tamanho total do banco |

**Variáveis de controle do próprio instrumento**

| Variável | Unidade | O que mede |
|---|---|---|
| `pg_class_bytes` | bytes | tamanho físico de `pg_catalog.pg_class` |
| `pg_attribute_bytes` | bytes | tamanho físico de `pg_catalog.pg_attribute` |
| `dead_pg_class` | contagem | tuplas mortas em `pg_class` |
| `dead_pg_attribute` | contagem | tuplas mortas em `pg_attribute` |

Essas quatro quantificam o bloat de catálogo que a própria medição gera, ao
criar e remover objetos. Com o número de schemas fixo, o crescimento do tamanho
físico entre medições sucessivas isola esse efeito. As duas primeiras são
exatas e imediatas; as duas últimas vêm do coletor de estatísticas, que é
assíncrono, e servem de apoio.

**Repetições**

Dois níveis de repetição, que não devem ser confundidos:

- `REPS` (padrão 30) — repetições de cada variável dentro de uma medição.
  Delas saem a mediana e o desvio-padrão registrados na linha.
- `RUNS` (padrão 3) — medições independentes do mesmo nível, cada uma gravando
  sua própria linha. Delas sai a dispersão entre execuções.

**Fatores mantidos constantes**

- Classe da instância, região e versão do engine
- Estrutura de 4 tabelas por schema: `services`, `availability`, `customers`, `appointments`
- Volume por tenant: 20 registros em `appointments`, inseridos no provisionamento
- Apenas chaves primárias, sem índices secundários
- Ausência de carga concorrente durante as medições
- Ordem fixa das operações em toda medição: conexão, consulta, onboarding, migration

**Tentativa de vacuum entre medições**

Entre medições do mesmo nível o script executa `VACUUM` sobre `pg_class`,
`pg_attribute`, `pg_type` e `pg_depend`, e registra o desfecho no terminal. No
Aurora o usuário master pertence a `rds_superuser`, que pode não ter permissão
de vacuum sobre catálogos do sistema; nesse caso o PostgreSQL emite aviso e
pula a tabela, sem erro. O resultado dessa tentativa deve ser registrado junto
aos dados, pois determina se o bloat foi controlado ou apenas medido.

**Observação sobre o volume de dados**

O volume por tenant é pequeno e constante por desenho. O experimento investiga
o efeito do *número de schemas*, não o do volume de dados.

---

## 3. Estrutura por schema de tenant

Cada schema `tenant_{uuid}` contém:

- `services` — catálogo do prestador: nome, preço, duração, situação
- `availability` — janelas de atendimento e bloqueios
- `customers` — clientes daquele prestador especificamente
- `appointments` — agendamentos, ligando serviço, cliente e horário

A tabela `users`, com a identidade global do usuário na plataforma, permanece no
schema compartilhado, conforme a ADR-003.

---

## 4. Como reproduzir

### 4.1 Provisionar a infraestrutura

A senha do banco é passada por variável de ambiente e nunca é versionada.
O RDS não aceita os caracteres `/`, `@`, `"` e espaço na senha.

```powershell
cd terraform/environments/dev
$env:TF_VAR_db_password = "<senha sem caracteres proibidos>"
terraform init
terraform apply
terraform output
```

Anote `aurora_endpoint` e `runner_instance_id`.

### 4.2 Acessar a máquina de execução

No console da AWS, **Systems Manager → Session Manager → Start session**, e
selecione a instância correspondente ao `runner_instance_id`. Não há acesso SSH
nem IP público.

### 4.3 Preparar a sessão

Cole o conteúdo de `bootstrap-v2.sh` no terminal. Ele instala as dependências e
escreve os quatro scripts. Em seguida:

```bash
export DB_HOST=<aurora_endpoint>
export DB_PASS=<senha definida no passo 4.1>
export REPS=30
export RUNS=3
export SEED_ROWS=20
cd ~/experiment/scripts
python3 -c "from db import timed_connect; print(timed_connect(), 'ms')"
```

### 4.4 Executar a escada

```bash
python3 run_experiment.py
```

Um único comando percorre os cinco níveis, executa três medições em cada um,
tenta o vacuum entre elas e imprime um resumo ao final. Duração estimada de 15
a 20 minutos, dominada pelo provisionamento dos schemas.

Para rodar níveis específicos: `python3 run_experiment.py 100 500 1000`.

### 4.5 Extrair os resultados

```bash
cat ~/experiment/results/measurements.csv
```

O CSV reside em uma instância efêmera. Extraia o conteúdo **antes** de destruir
o ambiente.

### 4.6 Encerrar

```powershell
terraform destroy
```

---

## 5. Scripts

| Arquivo | Responsabilidade |
|---|---|
| `scripts/db.py` | conexão, DDL das tabelas do tenant, utilitários |
| `scripts/provision.py` | criação incremental de schemas e carga dos dados semente |
| `scripts/measure.py` | coleta das variáveis de uma medição e gravação do CSV |
| `scripts/run_experiment.py` | orquestra a escada, as repetições e o vacuum |

---

## 6. Cuidados na execução

**Interrupção durante a migration.** A medição adiciona uma coluna temporária
`mig_test` e a remove em seguida. Se a execução for interrompida no meio, parte
dos schemas pode ficar com a coluna. Os comandos usam `IF NOT EXISTS` e
`IF EXISTS`, então a execução seguinte não falha, mas a medição fica
artificialmente rápida nos schemas já alterados. Nesse caso, descarte a linha e
repita a medição.

**Falha isolada de uma medição.** O orquestrador captura exceções por medição,
imprime o traceback e segue para a próxima. Uma falha não derruba a escada, mas
reduz o número de medições daquele nível — confira a coluna `run` no CSV.

**Tempo de provisionamento.** Criar 10.000 schemas equivale a 40.000 comandos
`CREATE TABLE` mais 200.000 inserções. Na rodada de set/2026 isso levou cerca
de 7 minutos no total.

**Custo.** O componente cobrado por hora é a instância do Aurora, seguida do
NAT Gateway. A conta possui orçamento configurado com alertas em 50% e 80% do
valor realizado e em 100% do previsto. O orçamento alerta, mas não interrompe
recursos: o `terraform destroy` continua sendo a proteção principal.

---

## 7. Resultados

Os dados brutos ficam em `results/measurements.csv`, uma linha por medição,
identificada pelas colunas `level` e `run`. O arquivo é versionado, pois
constitui o dado primário da pesquisa.

A rodada de set/2026, com uma medição por nível, está preservada como
`results/measurements-2026-09.csv` para fins de comparação.
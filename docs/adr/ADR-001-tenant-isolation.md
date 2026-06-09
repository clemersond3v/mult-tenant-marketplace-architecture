# ADR-001 — Estratégia de Isolamento de Tenant
**Status:** Aceito  
**Data:** Junho/2026  
**Autor:** Clemerson Santos Costa

## Contexto
A plataforma precisa servir a diversos profissionais (Multi-Tenant), desde barbeiros a encanadores, e ofertar os serviços de cada profissional aos clientes finais. 

A plataforma opera no modelo marketplace, onde coexistem dois perfis de usuário: prestadores de serviço (tenants), cada um com regras de negócio próprias, e clientes que consomem os serviços ofertados. 

O sistema precisa garantir isolamento de dados entre tenants, considerando os trade-offs de escalabilidade, custo e resiliência como critérios centrais de decisão arquitetural.

## Decisão
Modelo Bridge — banco compartilhado com schema 
separado por tenant no Aurora PostgreSQL. 

O modelo Bridge equilibra custo em relação ao modelo Silo e oferece barreira de isolamento estrutural superior ao modelo Pool, onde a separação depende exclusivamente de filtros por coluna em runtime.

A convenção adotada para nomenclatura de schemas segue o padrão tenant_{uuid}, por exemplo: tenant_a1b2c3.appointments. O provisionamento de novos schemas ocorre no momento do onboarding do tenant.

## Consequências Positivas
- custo: o sistema irá consumir apenas uma instância do Aurora, ao invés de utilizar uma instancia por tenant como seria no modelo Silo, equilibrando custo, isolamento e escalabilidade.
- O isolamento lógico será realizado por schema, permitindo queries diretas sem overhead de tenant_id em todas as tabelas e inibindo a necessidade de filtros por coluna que poderia reduzir drasticamente a escalabilidade e performance da aplicação. 
- A estratégia de isolamento por schema impacta diretamente a segurança reduzindo o risco de vazamento acidental de dados entre tenants

## Consequências Negativas
- Schema proliferation, em aproximadamente 10k de tenants o gerenciamento de schemas exige automação. Para cada tenant, um novo schema será criado. Em escala, o número de schemas exige monitoramento ativo de performance e connection pooling adequado (RDS Proxy).
- Migrations precisam propagar para todos os schemas, exige 
   ferramenta versionada como Flyway ou Liquibase.
- Blast radius elevado: uma falha na instância Aurora impacta todos os tenants simultaneamente, a ferramenta Aurora Multi-AZ com failover automático será implementada para tratar essa deficiência natural da arquitetura. Importante destacar que o Aurora Multi-AZ mitiga falhas de infraestrutura, mas não protege contra erros lógicos propagados via migration, reforçando a necessidade de um processo de migration controlado e testado antes da execução em produção.

## Alternativas Consideradas
- Silo: descartado devido ao custo operacional inviável em escala
- Pool: descartado devido ao risco de vazamento entre tenants e 
   necessidade de filtro obrigatório em todas as queries, que prejudica performance e escalabilidade.

## Referências
- AlJahdali et al. (2014) — Multi-tenancy in Cloud Computing
- AWS SaaS Lens — Well-Architected Framework
- Richards & Ford (2020) — Fundamentals of Software Architecture
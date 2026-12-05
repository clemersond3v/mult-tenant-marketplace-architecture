# ADR-003 — Estratégia de Identidade e Autenticação

**Status:** Aceito
**Data:** Junho/2026
**Autor:** Clemerson Santos Costa

## Contexto
A plataforma possui dois perfis de usuário — prestadores
de serviço (tenants) e clientes finais. Prestadores se cadastram
com CNPJ via self-service e podem também contratar serviços de
outros prestadores, acumulando simultaneamente os papéis de tenant
e client. O sistema de identidade precisa suportar essa dualidade
sem comprometer o isolamento de permissões entre os perfis.

Além disso, dados de documento (CPF, CNPJ) e dados de perfil são
informações de negócio — não de autenticação. O sistema de
identidade deve ser responsável apenas por autenticar usuários,
não por armazenar dados de negócio.

## Decisão
Amazon Cognito com um único User Pool responsável
exclusivamente por autenticação. O Cognito armazena apenas o
atributo custom:roles como lista — podendo conter "tenant",
"client" ou ambos — e o identificador único sub gerado
automaticamente.

Dados de perfil como CPF, CNPJ e dados da empresa são
armazenados no Aurora PostgreSQL em uma tabela users no schema
compartilhado, referenciada pelo cognito_sub. A conversão de
client para tenant é uma operação no Aurora, com atualização
do custom:roles no Cognito apenas para refletir a mudança de
perfil. O onboarding é self-service para ambos os perfis.

## Consequências Positivas
- separação de responsabilidades: Cognito cuida de autenticação,
  Aurora cuida de dados de negócio — cada serviço faz o que
  foi projetado para fazer
- flexibilidade: dados de perfil no Aurora permitem queries
  complexas, histórico de alterações e relacionamentos com
  outras tabelas — impossível no Cognito
- portabilidade: se o provedor de identidade mudar no futuro,
  os dados de negócio permanecem intactos no Aurora
- roles como lista: suporta nativamente usuários com múltiplos
  perfis sem necessidade de cadastros duplicados
- self-service: reduz fricção no onboarding, acelerando o
  crescimento da plataforma

## Consequências Negativas
- a separação de responsabilidades exige que a aplicação
  mantenha consistência entre o custom:roles no Cognito e
  o campo roles no Aurora — uma falha de sincronização
  pode gerar inconsistência de permissões
- a separação de permissões depende de verificação consistente
  do custom:roles em todos os serviços — falha de implementação
  em qualquer serviço pode expor operações restritas
- um único pool concentra todos os usuários — blast radius
  maior em caso de comprometimento do pool
- validação de CPF e CNPJ precisa ser implementada na
  aplicação — o Cognito não valida formato de documentos
  nativamente

## Alternativas Consideradas
- Documentos no Cognito: descartado porque atributos
  customizados do Cognito não são pesquisáveis, têm tamanho
  limitado e não suportam relacionamentos — inadequado para
  dados de negócio
- Pools separados por perfil: descartado por maior
  complexidade operacional e custo, sem ganho proporcional
  para o estágio atual da plataforma
- Pool por tenant: descartado por limite de 1.000 User Pools
  por conta AWS e por impedir que clientes transitem entre
  diferentes prestadores sem múltiplos cadastros

## Referências
- AWS Cognito Developer Guide — Custom Attributes
- AWS Well-Architected Framework — Security Pillar
- AWS SaaS Lens — Well-Architected Framework
- Richards & Ford (2020) — Fundamentals of Software Architecture
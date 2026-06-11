# ADR-002 — Topologia de Rede da VPC

**Status:** Aceito
**Data:** Junho/2026
**Autor:** Clemerson Santos Costa

## Contexto
A plataforma precisa de uma rede isolada na AWS onde todos os 
serviços irão operar. A topologia dessa rede é uma decisão 
arquitetural porque ela determina diretamente o nível de exposição 
dos serviços, a disponibilidade da plataforma e o custo operacional 
de tráfego. Serviços como Aurora, EKS e OpenSearch nunca devem ser 
acessíveis diretamente pela internet — apenas o ponto de entrada 
público (Load Balancer) deve ser exposto.

## Decisão
VPC com subnets públicas e privadas distribuídas em duas 
Availability Zones (us-east-1a e us-east-1b).

Subnets públicas abrigam Load Balancers e NAT Gateways.
Subnets privadas abrigam EKS, Aurora, OpenSearch e DynamoDB.
O Internet Gateway conecta as subnets públicas à internet.
O NAT Gateway permite que serviços privados façam chamadas 
de saída sem ficarem expostos.
Route Tables controlam o roteamento em cada camada.

## Consequências Positivas
- Serviços sensíveis ficam em subnets privadas, sem IP público,
  inacessíveis diretamente pela internet
- Duas AZs garantem alta disponibilidade — se uma zona falhar,
  a outra assume sem interrupção perceptível
- O Internet Gateway é gerenciado pela AWS, sem necessidade de
  configurar redundância manualmente
- Separação clara de responsabilidades entre camada pública
  (receber tráfego) e camada privada (processar dados)

## Consequências Negativas
- NAT Gateway tem custo por hora de provisionamento e por GB
  de dados transferidos — impacto direto no trade-off de custo,
  especialmente em ambientes com alto volume de tráfego de saída
- Duas AZs significa dois NAT Gateways — o custo se multiplica
  pela redundância necessária para resiliência
- Maior complexidade de configuração em relação a uma VPC
  com subnets apenas públicas

## Alternativas Consideradas
- VPC com subnets apenas públicas: descartado porque expõe
  serviços sensíveis diretamente à internet, violando o
  princípio de menor superfície de ataque
- VPC single-AZ: descartado porque elimina resiliência —
  uma falha de zona derruba toda a plataforma

## Referências
- AWS Well-Architected Framework — Reliability Pillar
- AWS VPC Documentation — Subnet routing
- Richards & Ford (2020) — Fundamentals of Software Architecture
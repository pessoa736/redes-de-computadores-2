# Relatório da Fase 2 — BIND9 como segundo DNS

## Pergunta e resultado

**Pergunta:** uma segunda implementação de DNS consegue responder de forma estável pelos serviços do laboratório?

**Resultado:** sim. O BIND9 (`ns2`, 172.20.0.101) roda sem loop de restart, é **secundário replicado** da zona `DomainExpansion.com` servida pelo dnsmasq (`ns1`, 172.20.0.100) e responde com autoridade (flag `aa`) os mesmos registros, inclusive os nomes criados dinamicamente pelo DDNS da Fase 1.

Validação: `./scripts/lab.sh test-bind9` (Data: 2026-11-26).

## Modelo escolhido: secundário replicado

O roadmap deixava duas opções: zona alternativa própria ou secundário replicado. A escolha foi o **secundário**, porque:

1. era o caminho que os commits anteriores já tentavam (`wip: ajeitando erros de sincronização de serials entre o dnsmasq e bind9`);
2. o ns2 passa a conhecer os nomes reais dos leases — uma zona alternativa estática não acompanharia o DHCP sem outro mecanismo de atualização;
3. demonstra a separação entre **autoridade primária** (quem gera a zona) e **autoridade secundária** (quem a copia via AXFR).

Cadeia completa:

```text
cliente DHCP -> lease no dnsmasq -> A na zona autoritativa do ns1
            -> serial SOA do ns1 muda -> ns2 consulta o SOA (refresh)
            -> AXFR -> ns2 responde igual, com autoridade
```

## Por que o BIND9 reiniciava em loop

Log capturado antes da correção:

```text
directory '/var/cache/bind' is not writable
/etc/bind/named.conf.options:2: parsing failed: permission denied
loading configuration: permission denied
exiting (due to fatal error)
```

- `state/bind9` pertence ao usuário do host (uid 1000).
- O Compose usava `BIND9_USER=root`, mas o `named` **descarta `CAP_DAC_OVERRIDE`** ao iniciar, mesmo como root. Sem essa capability, root não ignora permissões de arquivo e não consegue gravar num diretório de outro dono.
- A diretiva `directory "/var/cache/bind"` falhava, o `named` abortava e o `restart: unless-stopped` o subia de novo.

**Correção:** o container passa a rodar o `named` com o usuário padrão `bind`, e o entrypoint (ainda como root do container, antes de iniciar o daemon) aplica `chmod 0777 /var/cache/bind`. O diretório continua sendo do usuário do host, então `lab.sh reset` ainda consegue apagá-lo.

## Problemas encontrados na replicação

### O dnsmasq não envia NOTIFY

Num par BIND↔BIND o primário avisa o secundário (DNS NOTIFY) quando a zona muda. O dnsmasq não faz isso. O secundário só descobre a mudança ao reconsultar o SOA no intervalo `refresh` — o dnsmasq anuncia **1200 s**, e o BIND ainda aplica um piso padrão de **300 s** (`min-refresh-time`).

**Correção:** limitar o refresh no lado do BIND, por zona:

```text
min-refresh-time 5;  max-refresh-time 10;
min-retry-time 5;    max-retry-time 10;
```

O BIND passa a checar o serial a cada ≤10 s. Medido: um lease novo apareceu no ns2 entre **1 e 5 s** depois de aparecer no ns1, e sumiu dos dois em **~7 s** após `DHCPRELEASE`.

Observado nos testes: o serial do dnsmasq aumenta a cada mudança de lease (ex.: `…479` → `…481` após um registro e uma liberação), por isso o secundário consegue detectar as alterações.

### Zona reversa sem AXFR

O dnsmasq 2.80 responde PTR de `20.172.in-addr.arpa` com autoridade, mas **não serve AXFR da zona reversa**: a transferência ficou pendurada até o timeout de 30 s (`failed while receiving responses: timed out`). Por isso o ns2 não pode ser secundário dela.

**Solução adotada:** `zone "20.172.in-addr.arpa" { type forward; forwarders { 172.20.0.100; }; }`. O PTR funciona pelo ns2, mas **sem autoridade** — é o ns2 agindo como resolver encaminhador para essa zona. Essa diferença é intencional e está documentada no `named.conf.local`.

### Registros simulados removidos

O antigo `bind9/db.DomainExpansion.com` tinha `$GENERATE 110-150 app-hyper-fodastico-$`, que inventava 41 nomes para todo o pool DHCP, existindo ou não um cliente. Como secundário, o BIND não usa arquivo de zona local; o arquivo foi removido. A rota `/ns2/` do proxy, que trocava `super` por `hyper` para alcançar esses nomes falsos, agora usa o mesmo nome do serviço que `/ns1/`.

### Arquivos de estado

A zona transferida é gravada em `state/bind9/db.DomainExpansion.com` em formato texto (`masterfile-format text`), legível com `cat`. A configuração (`bind9/*.conf`) é somente leitura no container.

## O que o teste verifica

`./scripts/lab.sh test-bind9`:

| Verificação | Resultado |
| --- | --- |
| `named-checkconf` dentro do container | PASS |
| BIND rodando, `RestartCount = 0` | PASS |
| serial SOA igual no ns1 e no ns2 | PASS |
| NS da zona: ns1 e ns2 | PASS |
| A de ns1, ns2, app1, app2 iguais nos dois servidores, com `aa` no ns2 | PASS |
| nomes `app-hyper-fodastico-*` não existem mais | PASS |
| PTR do app1 via ns2 | PASS |
| lease DHCP novo chega ao ns2 sem intervenção | PASS (1–5 s) |
| nome some do ns1 e do ns2 após `DHCPRELEASE` | PASS (~7 s) |
| após `restart bind9`: estável, mesmo serial, responde | PASS |

Bug encontrado no próprio teste: `dhclient -r` remove **todos** os IPv4 da interface, inclusive o IP do Docker; o cliente ficava sem rede e a consulta "vazia" parecia uma remoção. O teste agora restaura o IP original e só aceita resposta vazia se o servidor respondeu `NXDOMAIN`/`NOERROR`.

## Status

`bind9_snapshot` em `status/server.py` deixou de considerar "respondeu um SOA" como pronto. Agora compara serial e os A dos apps com o ns1:

- `READY`: ns2 responde e os A dos apps são iguais aos do ns1;
- `DEGRADED`: ns2 responde, mas algum registro diverge (zona atrasada);
- `DOWN`: ns2 não responde o SOA.

O painel HTML mostra papel, seriais ns2/ns1 e os registros servidos.

## Resolver, autoridade, zona alternativa e secundário

- **Resolver (recursivo):** busca a resposta em nome do cliente (cache, forwarders). Não é dono de nenhuma zona. Resposta sem `aa`.
- **Autoritativo primário:** é a fonte da zona. Aqui, o dnsmasq gera a zona a partir de `host-record` e dos leases DHCP.
- **Autoritativo secundário:** copia a zona do primário via AXFR e responde com a mesma autoridade (`aa`). Dá redundância: se o ns1 cair, o ns2 continua respondendo até o `expire` do SOA (2 semanas).
- **Zona alternativa:** outro domínio, com autoridade própria e conteúdo independente. Não foi o modelo escolhido.

## Limitações

- Convergência por polling (≤10 s), não por NOTIFY.
- PTR pelo ns2 é encaminhado, não autoritativo.
- O ns2 também é resolver recursivo para a rede do lab (com forwarders públicos); isso é conveniente no laboratório, mas em produção separar autoritativo de recursivo é a prática recomendada.
- `chmod 0777` no diretório de estado é uma solução de laboratório para o mapeamento de UID entre host e container.

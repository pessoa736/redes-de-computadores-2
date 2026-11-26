# Relatório da Fase 4 — Integração e experimentos de falha

## Pergunta e resultado

**Pergunta:** quando uma peça do laboratório cai, o que continua funcionando, o que para, quanto tempo leva para voltar e o status conta a verdade?

**Resultado:** cada falha tem um efeito preciso e previsível, agora medido automaticamente por `./scripts/lab.sh test-falhas`, que compara esperado e observado. Os experimentos também revelaram três problemas reais, que foram corrigidos:

1. o proxy pendurava **mais de 12 s** numa rota cujo backend tinha caído;
2. cada `stop`/`start` de um app **vazava um lease DHCP** por 12 h (10 órfãos num pool de 41 depois de um restart);
3. o status dizia "proxy DOWN" e "zona do ns2 desatualizada" com o ns1 fora do ar, quando na verdade o ns2 sustentava parte do serviço.

Data: 2026-11-26. Evidência: `docs/execucoes/latest.txt`.

## Método

`tests/container/probe.sh` é uma **sonda**: roda no `lab-client`, só mede e imprime `chave=valor`:

- `dig` de app1/app2 contra ns1 e ns2 (status, flag `aa` e IPs) e o serial SOA de cada um;
- HTTP pelo proxy nas rotas `/app1/`, `/app2/`, `/ns1/<app>/` e `/ns2/<app>/` (código, qual app respondeu e tempo);
- uma amostra de 20 pedidos em `/aleatorio/` (quantos foram para cada app, falhas e pior latência).

`tests/test-falhas.sh` injeta **uma falha por vez**, roda a sonda e confere o resultado com a expectativa daquele cenário. Depois religa e confirma a recuperação com a mesma sonda. As tabelas abaixo vêm da execução final.

## Cenário 1 — ns1 (dnsmasq) parado

| Verificação | Esperado | Observado |
| --- | --- | --- |
| `dig @ns1` | sem resposta | TIMEOUT |
| `dig @ns2 app1` | autoritativo, mesmo IP | `NOERROR`, `aa`, mesmo IP |
| `/app1/`, `/app2/`, `/ns1/*` | falha | **502 após 5 s** (`resolver_timeout`) |
| `/ns2/*` | 200 | 200, app certo, ~1 ms |
| `/aleatorio/` (balanceamento) | ? (hipótese aberta) | **continua: 10/10, 0 falhas** |
| status dnsmasq / bind9 / proxy | DOWN / READY / DEGRADED | DOWN / READY / DEGRADED |
| volta ao READY após religar | — | 7 s |

**Interpretação:**

- **O secundário cumpre o papel.** O ns2 continua respondendo com autoridade a partir da última cópia transferida, e continuaria até o `expire` do SOA (2 semanas). Quem pergunta ao ns2 nem percebe a queda.
- **O proxy depende de qual resolver cada rota usa.** As rotas diretas e `/ns1/` usam o `resolver 172.20.0.100` e falham. As `/ns2/` usam o `172.20.0.101` e funcionam. Ter dois DNS não basta: o cliente precisa saber perguntar ao segundo.
- **O balanceamento sobreviveu por um motivo sutil.** O upstream com `resolve` re-resolve os nomes periodicamente. Quando a consulta falha, o Nginx **mantém os últimos endereços conhecidos** em vez de esvaziar o grupo. É uma degradação elegante, mas também significa que ele não perceberia uma mudança de IP enquanto o ns1 estivesse fora.
- **O DHCP também é do ns1.** Durante a queda, nenhum cliente novo deveria ganhar IP nem nome, enquanto os apps já em execução seguem com o lease de 12 h. Isso decorre de o dnsmasq ser o único servidor DHCP; não foi testado com um cliente novo.

**Correção no status:** antes, com o ns1 fora, o proxy aparecia `DOWN` (só olhava as rotas diretas) e o BIND9 aparecia `DEGRADED` com "zona desatualizada" (comparava com um ns1 que não respondia). Agora:

- o proxy também mede `/ns2/<app>/` e só é `DOWN` se nenhuma rota alcança o app;
- o BIND9 sem referência no ns1 informa `reference: "ns1 inacessível…"` e continua `READY` enquanto responde.

## Cenário 2 — ns2 (BIND9) parado

| Verificação | Esperado | Observado |
| --- | --- | --- |
| `dig @ns2` | sem resposta | TIMEOUT |
| rotas diretas, `/ns1/*`, balanceamento | intactos | 200; 10/10, 0 falhas |
| `/ns2/*` | falha | 502 após 5 s |
| status core / global | READY / DEGRADED | READY / DEGRADED |
| volta ao READY após religar | — | 6 s |

O ns2 é redundância e não fica no caminho principal, por isso o núcleo (`CORE`) segue `READY` e só o estado global degrada.

## Cenário 3 — backend app1 parado

### Antes da correção (medido em exploração)

| Verificação | Observado |
| --- | --- |
| `/app1/` | **pendurado > 12 s** (o `curl` desistiu; o padrão do Nginx é `proxy_connect_timeout 60s`) |
| `/aleatorio/`, 20 pedidos | 20 no app2, **0 falhas**, mas o pior pedido levou **7,2 s** |
| 15 s depois | um pedido a cada ~10 s ainda pagava ~3 s |
| DNS do app1 | continuava apontando para o IP do container parado |

Por que demora: o container parado leva o IP junto. O Nginx tenta conectar, o ARP fica sem resposta e a conexão só falha com `EHOSTUNREACH` (~3 s) ou no timeout. Só então o upstream marca o servidor como falho (`max_fails=1`, `fail_timeout=10s`, os padrões) e tenta o próximo. Quando os 10 s acabam, ele testa o app1 de novo e paga o atraso outra vez.

### Correções

1. `proxy_connect_timeout 2s;` no proxy: numa rede local, 2 s é folgado.
2. **DHCPRELEASE no desligamento** (ver cenário 4): no `docker stop`, o app libera o lease, e o nome **sai do DNS na hora** — no ns1 e, via AXFR, no ns2.

### Depois

| Verificação | Esperado | Observado |
| --- | --- | --- |
| `dig @ns1 app1` / `@ns2` com app1 parado | NXDOMAIN | NXDOMAIN no ns1 na hora; no ns2 em 2–4 s (próximo refresh) |
| `/app1/`, `/ns1/…-1/`, `/ns2/…-1/` | falha rápida | 502 em < 1 ms (nome inexistente); `/ns2/` dá 504 em 2 s se consultado antes do refresh do ns2 |
| rotas do app2 | 200 | 200 |
| `/aleatorio/` | só app2, 0 falhas, ≤ 3 s | 20/20 no app2, 0 falhas, pior pedido < 1 ms |
| status proxy | DEGRADED | DEGRADED |

Com o nome removido, o upstream `resolve` tira o app1 do grupo sozinho: não há mais tentativas inúteis no IP morto.

**Custo da correção — re-inclusão lenta.** Ao religar o app1, o DNS volta a ter o nome em ~5 s, com o mesmo IP. Mesmo assim, o balanceamento só voltou a usar o app1 depois de **22–66 s**, conforme a execução (antes da correção eram 21–28 s, com o nome sempre presente). Na simulação do Ubuntu foram 22 s; aqui no Arch, 40–66 s. O upstream `resolve` do Nginx demora a tentar de novo um nome que recebeu NXDOMAIN, apesar do `valid=5s`. O mecanismo exato não foi confirmado no código do Nginx; fica registrado como medido. A troca é: zero penalidade enquanto o backend está fora, em troca de uma volta mais lenta ao grupo. As rotas diretas (`/app1/`, `/ns1/`, `/ns2/`), que resolvem por pedido, voltam assim que o DNS volta.

**Observação em aberto:** em 1 de 4 execuções completas, um único pedido de `/aleatorio/` falhou após 12 s (o limite do `curl`) logo depois do stop do app1. A falha não se repetiu em 7 ciclos isolados de stop/sonda nem na execução final, e a causa não foi identificada.

### Recuperação — a cadeia DHCP → DDNS → AXFR → proxy

Ao religar o app1, o teste confere que o IP atual da interface é exatamente o que o ns1 **e** o ns2 respondem, e que todas as rotas e o balanceamento voltam. Assim o item "alterar leases e acompanhar DHCP → DDNS → proxy" fica coberto de ponta a ponta, incluindo o secundário.

## Cenário 4 — restart total × cenário 5 — subida limpa

### O problema encontrado: vazamento de leases

Na primeira execução, o `restart` mostrou leases **10 → 12, sendo 10 órfãos**, e IPs diferentes a cada start. Causa, lida nos logs do dnsmasq:

```text
DHCPDISCOVER(eth0) 172.20.0.121 0a:98:35:fd:61:e0     <- pede o IP antigo, com MAC NOVO
DHCPOFFER(eth0) 172.20.0.132 0a:98:35:fd:61:e0        <- .121 ainda pertence ao MAC antigo
DHCPACK(eth0) 172.20.0.132 0a:98:35:fd:61:e0 app-super-fodastico-1
```

- **O Docker gera um MAC novo a cada start do container**, e o DHCP identifica clientes pelo MAC. Para o dnsmasq, o app religado é outro computador. O hostname migra para o lease novo, mas o antigo fica reservado e sem nome até expirar (12 h).
- O pool tem 41 endereços (`.110–.150`). Algumas rodadas de testes (que param e religam apps) bastam para esgotá-lo. Com o pool vazio, um app novo não ganha IP nem nome: o DDNS para.

**Correção (`entrypoint.sh`):** o shell do entrypoint deixou de fazer `exec` do Nginx. Ele fica como PID 1 e captura o SIGTERM do `docker stop`/`restart`, roda `dhclient -r` (DHCPRELEASE) e só então encerra o Nginx. O lease e o nome somem na hora, e o IP volta ao pool.

Limitação: um `SIGKILL` ou uma queda real não executa o trap. Nesses casos continua valendo a expiração do lease, testada na Fase 1.

**Segundo problema, encontrado na sequência:** o `docker compose restart` da stack inteira reinicia o dnsmasq **ao mesmo tempo** que os apps. O DHCPRELEASE é UDP, sem confirmação: chegava com o servidor parando e se perdia (medido: 2 órfãos). Por isso o `./scripts/lab.sh restart` agora para os clientes (proxy, app1, app2), reinicia os servidores (dnsmasq, bind9) e só então religa os clientes.

Efeito colateral bom: com o IP antigo livre, o pedido INIT-REBOOT do dhclient é aceito de imediato. O app volta **com o mesmo IP**, e o anúncio mDNS do app2 voltou em 6–9 s, contra 15–26 s antes.

### Comparação

| | Restart total (`compose restart`, `state/` preservado) | Subida limpa (`down` + `state/` apagado + `up`) |
| --- | --- | --- |
| Tempo até GLOBAL READY | 35 s (antes da correção: 41 s) | 23–24 s |
| Leases no dnsmasq | 2 → 2, **0 órfãos** (antes: 10 → 12, 10 órfãos) | 2, 0 órfãos |
| IPs dos apps | **preservados** (antes: mudavam a cada restart) | novos, sorteados no pool |
| Zona do ns2 | recarregada da cópia em `state/bind9`, depois reconciliada por serial | transferida do zero via AXFR |
| Todas as rotas e o balanceamento | 200 / 0 falhas | 200 / 0 falhas |

Os dois caminhos chegam ao mesmo estado funcional. O estado preservado em `state/` não "envenena" a subida: o ns2 reconcilia a cópia antiga pelo serial, e os leases antigos são liberados.

## Consolidação: esperado × observado

| Falha | O que continua | O que para | Tempo de recuperação |
| --- | --- | --- | --- |
| ns1 | ns2 (autoritativo), `/ns2/*`, balanceamento (com os IPs em cache) | DNS ns1, DHCP, `/appN/`, `/ns1/*` | ~6 s até READY |
| ns2 | todo o núcleo | `/ns2/*` | ~6 s |
| backend | o outro app em todas as rotas; balanceamento sem falhas | as rotas daquele app | rotas diretas: ~5 s; balanceamento: 22–66 s |
| stack inteira | — | tudo, durante o restart | 35 s (`lab.sh restart`); 23 s numa subida limpa |

## Limitações

- As falhas são "limpas" (`docker stop`). Queda abrupta (`docker kill`, cabo) não envia DHCPRELEASE nem goodbye do mDNS; nesse caso valem os timeouts: expiração do lease e TTL do mDNS.
- O proxy fixa o `resolver` por rota. Um resolver com fallback automático para o ns2 (`resolver 172.20.0.100 172.20.0.101`) não foi testado: o Nginx distribui as consultas entre os servidores, o que mudaria o significado das rotas `/ns1/` e `/ns2/` deste experimento.
- O DHCP não tem redundância: dnsmasq é ponto único de falha para endereços novos.
- MAC fixo por serviço (`mac_address:` no Compose) também evitaria o vazamento, mas faria a recriação do container deixar de gerar um lease novo. O teste da Fase 1 depende disso para provar a mudança de IP; por isso a escolha foi o DHCPRELEASE.

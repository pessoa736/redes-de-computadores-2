# Roadmap de aprendizado — Redes de Computadores 2

## Propósito

Este repositório é um laboratório incremental, não um serviço pronto para produção. Cada experimento deve responder a uma pergunta, alterar uma camada por vez e registrar resultado esperado, resultado observado e limitações.

O projeto tem duas trilhas relacionadas:

1. **Prática da segunda unidade:** DDNS com dnsmasq, segundo DNS com BIND9 e mDNS.
2. **Dissertações semanais:** estudo da bibliografia e conexão dos conceitos com o laboratório, conforme `docs/conteudo-didatico.md`.

RFC 2136/DNS UPDATE é uma extensão opcional, não uma definição obrigatória de DDNS para este laboratório.

## Objetivo transversal — status e detalhes dos serviços

Tudo o que é construído na rede deve permitir consultar o **estado real dos serviços**. Conectividade e testes pontuais não são suficientes: precisamos saber se cada componente está funcionando, com qual configuração e qual foi a última falha observada.

### O que status precisa responder

1. **Está vivo?** O processo responde e não está em loop de restart.
2. **Está pronto?** Consegue executar seu papel: resolver um nome, oferecer um lease, descobrir um serviço ou encaminhar HTTP.
3. **Está degradado?** O serviço principal responde, mas uma dependência, upstream ou backend falhou.
4. **Como está configurado agora?** Nome, endereços, portas, zona, leases, upstreams e demais detalhes úteis para diagnóstico.
5. **Quando isso foi medido?** Toda resposta precisa indicar que o dado é atual, não um texto estático de "OK".

Estados planejados: `STARTING`, `READY`, `DEGRADED`, `DOWN` e `UNKNOWN`. Processo ativo não deve ser confundido com serviço pronto.

### Contrato de consulta

- `./scripts/lab.sh status`: visão resumida de todos os componentes.
- `./scripts/lab.sh status --details`: visão diagnóstica com dependências, endereços e última falha conhecida.
- Serviços HTTP devem oferecer `/status` para o estado atual e `/details` para os detalhes, preferencialmente em JSON.
- Daemons que não falam HTTP podem usar um script/adaptador de status; não é necessário criar um servidor HTTP para cada protocolo.
- As respostas devem ser produzidas a partir do estado em execução e incluir timestamp e erro quando houver. Não podem expor segredos nem inventar dados que não foram medidos.

### Detalhes por componente

| Componente | Status e detalhes esperados |
| --- | --- |
| app1/app2 | identidade do app, HTTP, hostname, IP Docker, IP DHCP, nome DNS, porta e validade do lease |
| proxy reverso | rotas, upstreams configurados, IPs resolvidos, backends íntegros/degradados e última falha DNS/HTTP |
| dnsmasq | processo, pool DHCP, leases ativos, nome/IP/expiração, respostas DNS e detecção de registros duplicados |
| BIND9 | processo, zona e papel, serial SOA, registros servidos, última transferência quando houver e último erro |
| mDNS | anúncios ativos, nomes `.local`, tipos DNS-SD, alvos, portas e última descoberta |

### Instrumentação concluída

A camada foi implementada e validada em subida limpa, falha real de backend e recuperação. Detalhes em `docs/relatorio-status.md`.

- [x] Adicionar status e detalhes aos aplicativos HTTP.
- [x] Expor o estado dos upstreams e das resoluções do proxy.
- [x] Consultar processo, leases e respostas do dnsmasq em um único diagnóstico.
- [x] Evoluir `lab.sh status` de uma lista de containers para um agregado funcional dos serviços.
- [x] Fazer os testes de falha verificarem também se `DEGRADED`, `DOWN` e a recuperação aparecem corretamente no status.

### Visualização HTML dos status — implementada

As informações de `/status` e `/details` aparecem nas páginas HTML do laboratório (`shared/static/status-panel.js`), atualizadas a cada 5 s. `GLOBAL` é o pior estado entre todos os componentes (BIND9 `DOWN` rebaixa no máximo para `DEGRADED` enquanto a Fase 2 está pendente); `CORE` é proxy + dnsmasq. A base semântica, o CSS compartilhado e os links de diagnóstico já foram organizados (`docs/relatorio-html-css.md`); as tarefas abaixo tratam da visualização dinâmica.

- [x] Criar no proxy um painel HTML com `GLOBAL`, `CORE` e cartões para app1, app2, dnsmasq e BIND9.
- [x] Adicionar nas páginas de app1 e app2 um painel com seu próprio estado, IP Docker, IP DHCP, FQDN e validade do lease.
- [x] Mostrar upstreams, respostas DNS, rotas, timestamp e última falha em uma área de detalhes.
- [x] Consumir os JSON já existentes por JavaScript; não duplicar os dados nem escrever estado fixo no HTML.
- [x] Manter links diretos para `/status` e `/details` como alternativa quando JavaScript estiver indisponível.
- [x] Verificar no navegador se as transições `READY` → `DEGRADED`/`DOWN` → `READY` também aparecem na interface, não apenas nos endpoints.

Todo serviço novo das próximas fases já deve nascer com essa verificação. Uma stack externa de monitoramento não é necessária; o objetivo é observabilidade suficiente para explicar o laboratório.

## Base já verificada

A Fase 0 foi concluída e validada em execução:

- proxy reverso e balanceamento entre app1 e app2;
- DHCP e arquivos de lease nos dois apps;
- DNS do dnsmasq respondendo pelos IPs observados;
- rotas do proxy e portas publicadas;
- restart completo da stack;
- testes separados por camada e logs preservados.

Relatório: `docs/relatorio-fase-0.md`.

A Fase 1 também foi concluída e validada em subida limpa, após restart do dnsmasq e em regressão completa:

- DDNS nativo com registros criados a partir dos leases;
- exatamente um A por hostname;
- renovação periódica, substituição de IP, liberação e expiração;
- proxy acompanhando mudança real de IP sem reiniciar.

Relatório: `docs/relatorio-fase-1.md`.

Execução mais recente: `docs/execucoes/latest.txt`.

A Fase 2 foi concluída: o BIND9 é secundário replicado da zona do dnsmasq, estável, e acompanha os leases em segundos. Relatório: `docs/relatorio-fase-2.md`.

A Fase 3 foi concluída: app1 e app2 anunciam `.local` e `_http._tcp` por mDNS, descobertos com `avahi-browse` mesmo com ns1 e ns2 desligados. Relatório: `docs/relatorio-fase-3.md`.

## Ordem prática da unidade

**Fase 0 concluída → Fase 1 concluída → Fase 2 concluída (BIND9) → Fase 3 concluída (mDNS) → Fase 4 concluída (integração e falhas).**

A Fase 4 foi concluída: `./scripts/lab.sh test-falhas` derruba ns1, ns2 e um backend, reinicia a stack e faz uma subida limpa, comparando esperado e observado. Os experimentos revelaram e corrigiram um vazamento de leases DHCP, um timeout de conexão de 60 s no proxy e diagnósticos errados do status. Relatório: `docs/relatorio-fase-4.md`.

---

## Fase 1 — DDNS funcional com dnsmasq + DHCP — CONCLUÍDA

**Pergunta:** um cliente DHCP consegue obter um nome DNS automaticamente, sem qualquer mapeamento manual específico para esse cliente?

### Modelo verificado

1. O cliente informa seu hostname ao DHCP.
2. O dnsmasq atribui um IP no pool `172.20.0.110–150`.
3. A integração nativa publica `hostname.DomainExpansion.com` enquanto o lease é válido.
4. Renovação e mudanças de lease convergem no DNS e no proxy já em execução.
5. Liberação ou expiração remove o nome correspondente.

O hook antigo em `dnsmasq/order.sh` foi preservado como experimento histórico. Ele duplicava o registro que o dnsmasq já criava nativamente e não está mais ativo.

### Tarefas

- [x] Documentar aquisição, renovação, substituição, liberação e expiração.
- [x] Criar um teste de registro inicial com um cliente novo.
- [x] Testar renovação periódica sem mudança de IP e mudança real de endereço.
- [x] Testar remoção/expiração e verificar que o nome antigo não permanece indevidamente.
- [x] Testar clientes concorrentes e procurar registros duplicados, perdidos ou concorrentes.
- [x] Verificar entrada inválida; documentar o hook e seu fallback como históricos.
- [x] Confirmar a cadeia lease → DNS nativo → backend/proxy, sem restart do proxy.
- [x] Repetir a validação após subida limpa e após restart do dnsmasq.
- [x] Registrar resultados e limitações em `docs/relatorio-fase-1.md`.

### Critérios de conclusão

- [x] Um cliente novo recebe nome automaticamente a partir do DHCP.
- [x] O nome responde com o IP atual do lease, sem edição manual por cliente.
- [x] Mudanças e remoções convergem dentro de um tempo documentado.
- [x] O proxy deixa de usar endereços antigos e continua acessando o backend correto.
- [x] O comportamento é reproduzido após reset limpo.

### Extensão opcional

Se houver interesse explícito, comparar o mecanismo nativo com DNS UPDATE/RFC 2136 em uma zona dinâmica separada. Essa extensão não deve atrasar o objetivo principal.

---

## Fase 2 — Fazer o BIND9 funcionar como segundo DNS — CONCLUÍDA

**Pergunta:** uma segunda implementação de DNS consegue responder de forma estável pelos serviços do laboratório?

A exigência relatada é usar outra ferramenta, não necessariamente criar um secundário replicado. Antes de alterar a configuração, declarar qual experimento será feito:

- **Zona própria alternativa:** coerente com o objetivo anterior de acessar os mesmos serviços por domínios diferentes.
- **Secundário replicado:** apropriado somente se o objetivo for estudar transferência e redundância da mesma zona.

Na ausência de outra instrução, começar por uma zona própria alternativa, que não exige AXFR nem dados idênticos ao dnsmasq.

### Tarefas

- [x] Capturar o erro atual do BIND9 e explicar o motivo dos reinícios (`named` sem `CAP_DAC_OVERRIDE` não gravava em `state/bind9`).
- [x] Registrar o modelo escolhido: **secundário replicado** de `DomainExpansion.com`.
- [x] Manter configuração somente leitura separada do estado gravável em `state/bind9/`.
- [x] Validar a configuração com `named-checkconf` (não há zona primária local para `named-checkzone`).
- [x] Remover registros `$GENERATE` que apenas simulam clientes de todo o pool DHCP.
- [x] Testar SOA, NS, A e PTR diretamente contra `172.20.0.101` (PTR encaminhado: o dnsmasq não faz AXFR da reversa).
- [x] Reiniciar o BIND e confirmar que ele permanece estável e continua respondendo.
- [x] Expor status/detalhes do processo, zona, serial SOA, registros e última falha.
- [x] Rota `/ns2/<serviço>/` do proxy resolvendo pelo BIND9 com os nomes reais.
- [x] Testar AXFR e convergência dos seriais SOA (lease novo no ns2 em 1–5 s; remoção em ~7 s).

### Critérios de conclusão

- [x] O BIND9 permanece em execução sem loop de restart.
- [x] O papel do servidor e sua zona estão documentados.
- [x] As consultas respondidas são autoritativas e condizem com leases/serviços reais.
- [x] Os domínios escolhidos funcionam após restart e pelos clientes do laboratório.
- [x] O relatório explica a diferença entre resolver, autoridade, zona alternativa e secundário.

Teste: `./scripts/lab.sh test-bind9`.

---

## Fase 3 — Implementar mDNS e descoberta de serviços — CONCLUÍDA

**Pergunta:** clientes conseguem descobrir os serviços por multicast em `.local`, sem consultar o DNS unicast do laboratório?

### Tarefas

- [x] Usar nomes `.local` e UDP 5353 multicast.
- [x] Avahi dentro de cada app, na rede Docker (a bridge repassa multicast; `network_mode: host` não foi necessário).
- [x] Publicar os endpoints HTTP dos aplicativos com DNS-SD `_http._tcp` (`mdns/http.service`).
- [x] Verificar descoberta com `avahi-browse` e resolução com `avahi-resolve`.
- [x] Expor nome `.local`, IPs anunciados, respondedor e última falha no status (`checks.mdns`).
- [x] Acessar o serviço descoberto e confirmar nome, alvo e porta.
- [x] Testar desaparecimento/recuperação do anúncio ao parar um serviço.
- [x] Descoberta a partir de outro segmento, simulado com uma segunda rede Docker e um refletor Avahi (`test-mdns`, cenário 5). Um aparelho físico da LAN não foi testado: não havia um na sessão, e o acesso exigiria anunciar o IP do host com as portas publicadas (ver relatório).
- [x] Estudar a integração do proxy com nomes `.local` (`test-mdns-proxy`): o `resolver` do Nginx não fala mDNS; um upstream estático funciona via NSS, mas sem re-resolução e impedindo o start se o nome faltar.

### Critérios de conclusão

- [x] Os serviços aparecem na descoberta multicast.
- [x] Os nomes `.local` resolvem sem depender de ns1 ou ns2.
- [x] O acesso ao endpoint descoberto funciona.
- [x] O escopo — host, containers ou LAN — e suas limitações estão documentados.

Teste: `./scripts/lab.sh test-mdns`.

---

## Fase 4 — Integração e experimentos de falha — CONCLUÍDA

**Pergunta:** quando uma peça cai, o que continua, o que para, quanto demora para voltar e o status conta a verdade?


- [x] Alterar leases e acompanhar DHCP → DDNS → proxy (agora também → AXFR → ns2; cenário 3 do `test-falhas`).
- [x] Parar um DNS e observar quais clientes/rotas são afetados (ns1: só `/ns2/` e o balanceamento em cache seguem; ns2: só `/ns2/` cai).
- [x] Parar um backend e medir o comportamento do balanceamento (0 falhas; pior pedido 7,2 s → corrigido com `proxy_connect_timeout 2s` e DHCPRELEASE no stop).
- [x] Confirmar que a falha aparece como `DEGRADED`/`DOWN` no status e que a recuperação volta para `READY`.
- [x] Executar mDNS sem os servidores DNS unicast para demonstrar independência (`test-mdns`, cenário 4).
- [x] Reiniciar toda a stack e comparar com uma subida limpa (achado: vazamento de leases por MAC novo a cada start → DHCPRELEASE no SIGTERM).
- [x] Consolidar resultados esperados, observados e limitações (`docs/relatorio-fase-4.md`).

Teste: `./scripts/lab.sh test-falhas`.

## Trilha das dissertações semanais

Para cada tema escolhido:

1. Ler as referências recomendadas do tópico.
2. Selecionar um experimento do laboratório que se conecte ao tema.
3. Formular uma pergunta ou argumento central, não apenas resumir links.
4. Usar relatórios e comandos do repositório como evidência prática.
5. Escrever a dissertação à mão, normalmente com no mínimo duas páginas, e digitalizá-la como PDF.

A bibliografia e suas conexões possíveis estão organizadas em `docs/conteudo-didatico.md`.

## Próxima sessão

Todas as fases do roadmap estão concluídas. Extensões possíveis, em ordem de valor didático:

1. mDNS para um aparelho físico da LAN: Avahi no host (`network_mode: host`) anunciando `_http._tcp` com o IP do host e as portas 8081/8082; testar com um celular.
2. DNS UPDATE/RFC 2136 numa zona dinâmica separada do BIND9 (extensão opcional da Fase 1).
3. Redundância de DHCP (o dnsmasq é ponto único de falha para clientes novos).
4. Queda abrupta (`docker kill`) em vez de `stop`: medir quanto o lease e o anúncio mDNS demoram a expirar.

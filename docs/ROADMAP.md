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

O BIND9 ainda está em correção e não foi marcado como funcional.

## Ordem prática da unidade

**Fase 0 concluída → Fase 1 concluída → Fase 2: segundo DNS com BIND9 → Fase 3: mDNS → Fase 4: integração e falhas.**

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

## Fase 2 — Fazer o BIND9 funcionar como segundo DNS

**Pergunta:** uma segunda implementação de DNS consegue responder de forma estável pelos serviços do laboratório?

A exigência relatada é usar outra ferramenta, não necessariamente criar um secundário replicado. Antes de alterar a configuração, declarar qual experimento será feito:

- **Zona própria alternativa:** coerente com o objetivo anterior de acessar os mesmos serviços por domínios diferentes.
- **Secundário replicado:** apropriado somente se o objetivo for estudar transferência e redundância da mesma zona.

Na ausência de outra instrução, começar por uma zona própria alternativa, que não exige AXFR nem dados idênticos ao dnsmasq.

### Tarefas

- [ ] Capturar o erro atual do BIND9 e explicar o motivo dos reinícios.
- [ ] Registrar o modelo escolhido: zona alternativa ou secundário.
- [ ] Manter configuração somente leitura separada do estado gravável em `state/bind9/`.
- [ ] Validar a configuração com `named-checkconf` e a zona primária com `named-checkzone`.
- [ ] Remover registros `$GENERATE` que apenas simulam clientes de todo o pool DHCP.
- [ ] Testar SOA, NS, A e PTR diretamente contra `172.20.0.101`.
- [ ] Reiniciar o BIND e confirmar que ele permanece estável e continua respondendo.
- [ ] Expor status/detalhes do processo, zona, serial SOA, registros e última falha.
- [ ] Integrar o domínio alternativo ao proxy, se essa for a arquitetura escolhida.
- [ ] Se a opção for secundário, testar AXFR e convergência dos seriais SOA sem esperar conteúdo diferente do primário.

### Critérios de conclusão

- [ ] O BIND9 permanece em execução sem loop de restart.
- [ ] O papel do servidor e sua zona estão documentados.
- [ ] As consultas respondidas são autoritativas e condizem com leases/serviços reais.
- [ ] Os domínios escolhidos funcionam após restart e pelos clientes do laboratório.
- [ ] O relatório explica a diferença entre resolver, autoridade, zona alternativa e secundário.

---

## Fase 3 — Implementar mDNS e descoberta de serviços

**Pergunta:** clientes conseguem descobrir os serviços por multicast em `.local`, sem consultar o DNS unicast do laboratório?

### Tarefas

- [ ] Usar nomes `.local` e UDP 5353 multicast.
- [ ] Começar com um único Avahi no host ou em um container com `network_mode: host`.
- [ ] Publicar os endpoints HTTP dos aplicativos com DNS-SD, por exemplo `_http._tcp`.
- [ ] Verificar descoberta com `avahi-browse` e resolução com `avahi-resolve`.
- [ ] Expor anúncios, descobertas, nomes `.local`, alvos, portas e última falha no status.
- [ ] Acessar o serviço descoberto e confirmar nome, alvo e porta.
- [ ] Testar desaparecimento/recuperação do anúncio ao parar um serviço.
- [ ] Se houver ambiente, repetir a descoberta a partir de outro dispositivo da LAN.
- [ ] Só depois estudar integração do proxy com nomes `.local`.

### Critérios de conclusão

- [ ] Os serviços aparecem na descoberta multicast.
- [ ] Os nomes `.local` resolvem sem depender de ns1 ou ns2.
- [ ] O acesso ao endpoint descoberto funciona.
- [ ] O escopo — host, containers ou LAN — e suas limitações estão documentados.

---

## Fase 4 — Integração e experimentos de falha

- [ ] Alterar leases e acompanhar DHCP → DDNS → proxy.
- [ ] Parar um DNS e observar quais clientes/rotas são afetados.
- [ ] Parar um backend e medir o comportamento do balanceamento.
- [x] Confirmar que a falha aparece como `DEGRADED`/`DOWN` no status e que a recuperação volta para `READY`.
- [ ] Executar mDNS sem os servidores DNS unicast para demonstrar independência.
- [ ] Reiniciar toda a stack e comparar com uma subida limpa.
- [ ] Consolidar resultados esperados, observados e limitações.

## Trilha das dissertações semanais

Para cada tema escolhido:

1. Ler as referências recomendadas do tópico.
2. Selecionar um experimento do laboratório que se conecte ao tema.
3. Formular uma pergunta ou argumento central, não apenas resumir links.
4. Usar relatórios e comandos do repositório como evidência prática.
5. Escrever a dissertação à mão, normalmente com no mínimo duas páginas, e digitalizá-la como PDF.

A bibliografia e suas conexões possíveis estão organizadas em `docs/conteudo-didatico.md`.

## Próxima sessão

1. Capturar os logs do BIND9 e declarar zona alternativa ou secundário replicado.
2. Corrigir somente o BIND9 e testar autoridade, registros, restart e status/detalhes.
3. Integrar o domínio escolhido ao proxy sem regredir o DDNS e o agregado de status.
4. Depois do segundo DNS estável, implementar mDNS como experimento separado do DNS unicast.

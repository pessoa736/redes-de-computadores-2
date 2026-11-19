# Roadmap de aprendizado — Redes de Computadores 2

## Propósito

Este repositório é um laboratório, não um serviço pronto para produção. O objetivo deste roadmap é evoluir por experimentos pequenos e verificáveis, preservando o que já foi aprendido.

Cada etapa deve terminar com:

1. uma pergunta ou hipótese;
2. uma alteração pequena;
3. comandos de verificação;
4. resultado esperado versus resultado observado;
5. uma explicação curta do que aconteceu e das limitações encontradas.

Não é necessário adicionar Kubernetes, uma stack de monitoramento ou endurecimento completo de segurança para concluir estes experimentos.

## Estado observado no repositório

| Componente | O que existe | Situação |
| --- | --- | --- |
| Proxy reverso | Nginx com rotas `/app1/`, `/app2/`, `/ns1/` e `/ns2/` | Configurado; execução ainda precisa ser revalidada |
| Balanceamento | `upstream apps` em `rev-proxy/default.conf.template` | Configurado; distribuição e comportamento após mudança de IP precisam ser testados |
| DHCP | dnsmasq com pool `172.20.0.110–150` e `dhclient` nos apps | Configurado |
| DNS primário/resolver | dnsmasq em `172.20.0.100`, zona `DomainExpansion.com` | Configurado como autoritativo e encaminhador |
| Integração DHCP → DNS | `dnsmasq/order.sh` atualiza `dinamic-hosts` e envia SIGHUP | Já existe; é dinâmica, mas ainda não é DNS UPDATE/RFC 2136 |
| DNS secundário | BIND9 em `172.20.0.101`, `type secondary`, primário `172.20.0.100` | Em construção; é a prioridade de correção |
| DDNS por DNS UPDATE | Nenhum uso de `nsupdate`, zona dinâmica ou journal de DDNS | A implementar depois do BIND secundário |
| mDNS/DNS-SD | Nenhuma configuração de Avahi ou outro daemon mDNS | A implementar depois do DDNS |
| Documentação | README inicial e diretório `docs/` vazio | Precisa acompanhar os experimentos |

### Verificações realizadas durante a análise

- `docker compose config --quiet`: passou; a sintaxe atual do Compose é válida.
- `sh -n` em todos os scripts shell: passou.
- `git diff --check`: passou.
- O daemon do Docker não estava acessível em `/var/run/docker.sock`; portanto, containers, logs, consultas DNS, transferências de zona, DHCP e balanceamento não foram testados em execução.
- Há um arquivo não rastreado em `bind9/cache/db.DomainExpansion.com`. Seu conteúdo binário é compatível com o formato `raw` usado pelo BIND para zonas secundárias; isso, isoladamente, não significa corrupção.

## Achados que orientam o roadmap

### 1. Primário/secundário e domínios diferentes são experimentos distintos

Hoje o dnsmasq é o primário e o BIND9 é o secundário da mesma zona. Nessa arquitetura, os dois servidores devem responder pelos mesmos registros: o secundário recebe uma cópia por transferência de zona.

Se o objetivo é ter os mesmos apps em domínios diferentes, isso deve ser modelado como duas zonas, com registros próprios ou CNAMEs. Não se deve esperar que um secundário mantenha registros diferentes do primário dentro da mesma zona.

O texto `bind9/db.DomainExpansion.com` contém `$GENERATE` para nomes `app-hyper-fodastico-*`, mas esses nomes não estão na configuração do primário dnsmasq. Depois de uma transferência, não se pode depender desse arquivo para que o secundário tenha conteúdo diferente.

### 2. Configuração versionada e estado de execução estão misturados

- `./bind9:/var/cache/bind` mistura arquivos do repositório com arquivos gravados pelo BIND.
- `bind9/db.DomainExpansion.com` ocupa o mesmo caminho usado pelo secundário para salvar a zona recebida.
- `dnsmasq/dinamic-hosts` muda conforme os leases e também está versionado.

O roadmap separa exemplos/configuração de dados gerados em execução. Cache, zona transferida e journal devem ficar fora do Git.

### 3. Há nomes e testes de épocas diferentes

A configuração atual usa `DomainExpansion.com`, enquanto `digtest.sh` e `curltest.sh` ainda usam `DomainExpansion.jjk.com`. O `digtest.sh` também contém um segundo `dig` na posição de argumento de consulta. Os testes precisam refletir a arquitetura vigente, senão produzem diagnósticos falsos.

### 4. DNS dinâmico também afeta o proxy

Os nomes no bloco `upstream` e nos `proxy_pass` sem variáveis precisam ser testados quanto à re-resolução. Eles podem ficar associados aos endereços obtidos no carregamento do Nginx. Já as rotas com variáveis usam `resolver` em tempo de requisição.

Por isso, o DDNS só estará integrado de verdade quando uma mudança de IP for refletida tanto pelo `dig` quanto pelo acesso HTTP, sem uma reinicialização manual escondendo o problema.

### 5. Inicialização não equivale a prontidão

`depends_on` ordena a criação/inicialização, mas não garante que DHCP, DNS ou Nginx já estejam prontos. O script `esperar-dns.sh` é uma tentativa de resolver isso para dois nomes. Os testes devem medir também falhas de inicialização e registros ainda não propagados.

## Ordem recomendada

**Fase 0 → Fase 1 → Fase 2 → Fase 3 → Fase 4.**

O BIND9 vem antes do DDNS porque transferência de zona, serial SOA, cache e autoridade precisam estar compreendidos antes de adicionar atualizações dinâmicas. O mDNS vem depois porque usa outro modelo de descoberta e não deve ser misturado ao resolver unicast atual.

---

## Fase 0 — Recuperar uma base reproduzível

**Pergunta:** partindo de um clone limpo, como subir e testar exatamente o laboratório atual?

**Situação atual:** fase concluída e validada em runtime após subida limpa e restart. Detalhes e evidências em `docs/relatorio-fase-0.md`.

### Tarefas

- [x] Desenhar a topologia atual: clientes, proxy, app1, app2, dnsmasq, BIND9, rede `172.20.0.0/16` e portas publicadas.
- [x] Criar uma tabela de nomes com hostname, IP atribuído, nome DNS esperado e porta de cada serviço.
- [x] Corrigir o README para descrever a estrutura real da raiz, em vez da estrutura antiga baseada em `aulas/`.
- [x] Atualizar `digtest.sh` e `curltest.sh` para os domínios e portas realmente configurados.
- [x] Criar testes pequenos e separados: configuração, DHCP, DNS, HTTP e balanceamento.
- [x] Evitar `apt-get update/install` a cada execução dos testes; preparar as ferramentas necessárias na imagem ou em um container de teste.
- [x] Separar um comando de reinício de um comando de reset destrutivo. Antes, `restart_containers.sh` executava `docker compose down -v`.
- [x] Guardar exemplos de arquivos dinâmicos separadamente dos arquivos que os daemons modificam.

### Critérios de conclusão

- [x] O laboratório sobe a partir do zero com um comando documentado.
- [x] app1 e app2 recebem leases e seus endereços reais são registrados nos resultados.
- [x] `/app1/` e `/app2/` respondem pelo proxy.
- [x] Uma amostra documentada de requisições a `/aleatorio/` mostra respostas dos dois apps.
- [x] As consultas ao dnsmasq retornam os IPs atuais, não endereços antigos de `dinamic-hosts`.
- [x] Um relatório registra comandos, saídas relevantes e eventuais falhas sem escondê-las.

---

## Fase 1 — Corrigir e compreender o BIND9

### Etapa 1A — Um primário e um secundário da mesma zona

**Pergunta:** o BIND9 consegue receber e servir uma cópia fiel da zona autoritativa do dnsmasq?

- [ ] Declarar explicitamente: dnsmasq = primário; BIND9 = secundário; zona = mesma nos dois.
- [ ] Separar arquivos somente leitura de configuração do diretório gravável do secundário.
- [ ] Usar um caminho próprio para a zona transferida, sem sobrescrever um arquivo-texto mantido no Git.
- [ ] Ignorar no Git o conteúdo de cache, zonas transferidas e journals; manter apenas `.gitkeep` ou documentação se necessário.
- [ ] Validar a configuração com `dnsmasq --test`, `named-checkconf` e `nginx -t` dentro das imagens correspondentes.
- [ ] Usar `named-checkzone` somente onde houver um arquivo de zona primário em texto que deva ser validado.
- [ ] Testar SOA, NS, A e PTR diretamente contra `172.20.0.100` e `172.20.0.101`.
- [ ] Testar AXFR a partir do BIND autorizado e confirmar que um cliente não autorizado não consegue transferir a zona.
- [ ] Comparar os seriais SOA dos dois servidores após o startup e depois de uma mudança no primário.
- [ ] Verificar como `auth-soa`, refresh/retry e mudanças de serial no dnsmasq afetam a atualização do secundário.
- [ ] Conferir nos logs se houve transferência, rejeição, problema de permissão ou formato de arquivo.
- [ ] Tratar o arquivo `raw` como formato legítimo; convertê-lo para texto apenas para inspeção, se necessário.

**Critérios de conclusão da etapa 1A:**

- [ ] Os dois servidores marcam respostas autoritativas para a zona.
- [ ] Os seriais SOA convergem após uma alteração no primário.
- [ ] Os registros comuns consultados nos dois servidores são equivalentes.
- [ ] O secundário continua respondendo após reiniciar usando a zona transferida.
- [ ] O caminho `/ns2/` do proxy foi testado e o resultado real foi registrado.

### Etapa 1B — Os mesmos apps em domínios diferentes

Só começar depois que a replicação da etapa 1A estiver compreendida.

- [ ] Definir os dois nomes de zona e qual servidor será autoritativo por cada uma.
- [ ] Criar uma segunda zona explícita, em vez de alterar os dados de um secundário manualmente.
- [ ] Escolher e documentar A/AAAA diretos ou CNAMEs para os mesmos serviços.
- [ ] Remover a dependência de `$GENERATE` para representar hosts dinâmicos; registros pré-gerados para todo o pool não descrevem os leases reais.
- [ ] Atualizar as rotas do proxy para usar nomes pertencentes às zonas documentadas, sem regex escondendo renomeações que não existem no DNS.

**Critérios de conclusão da etapa 1B:**

- [ ] Cada domínio resolve para o serviço pretendido.
- [ ] A autoridade de cada zona consegue ser explicada sem ambiguidade.
- [ ] Os testes deixam claro quando estão comparando replicação e quando estão testando domínios diferentes.

---

## Fase 2 — Implementar DDNS com DNS UPDATE

**Pergunta:** um lease DHCP consegue criar, atualizar e remover registros DNS por atualizações dinâmicas, em vez de reescrever apenas um arquivo de hosts?

O `order.sh` atual deve ser preservado como o experimento “integração DHCP → DNS por hook e `addn-hosts`”. O DDNS será uma evolução, não uma reescrita retroativa do que já foi aprendido.

### Etapa 2A — Atualização manual

- [ ] Criar uma zona dinâmica no BIND9 como primário. O mesmo BIND pode continuar secundário da zona da Fase 1A.
- [ ] Começar com atualizações manuais usando `nsupdate`, antes de automatizar o DHCP.
- [ ] Restringir `allow-update` ao necessário para o laboratório e registrar essa decisão.
- [ ] Testar criação, alteração e remoção de um registro A.
- [ ] Criar e testar também a zona reversa e os registros PTR.
- [ ] Observar serial SOA, TTL, resposta autoritativa e arquivos de journal gerados pelo BIND.
- [ ] Adicionar journals e demais arquivos de estado ao `.gitignore`.

**Critérios de conclusão da etapa 2A:**

- [ ] Um nome criado com `nsupdate` passa a responder no BIND.
- [ ] Um novo IP substitui o anterior sem deixar um registro obsoleto.
- [ ] A remoção do registro passa a produzir o resultado negativo esperado.
- [ ] As consultas direta e reversa são coerentes.

### Etapa 2B — Integração com os eventos do DHCP

- [ ] Adaptar o hook para tratar `add`, `old` e `del` com operações idempotentes.
- [ ] Testar lease novo, renovação sem mudança, mudança de IP e remoção/expire.
- [ ] Validar/normalizar o hostname recebido antes de transformá-lo em nome DNS.
- [ ] Evitar que eventos simultâneos de dois clientes corrompam atualizações.
- [ ] Fazer o teste falhar de forma observável quando uma atualização DNS for rejeitada.
- [ ] Revisitar a re-resolução do Nginx e os testes `/aleatorio/`, `/app1/` e `/app2/`.

**Critérios de conclusão da etapa 2B:**

- [ ] Um cliente novo aparece no DNS sem edição manual de arquivo.
- [ ] Uma mudança de IP converge no DNS direto e reverso.
- [ ] Um lease removido não deixa nome/IP antigo indefinidamente.
- [ ] O proxy deixa de usar o endereço antigo dentro do comportamento documentado de cache/re-resolução.
- [ ] O relatório compara explicitamente o hook antigo com DNS UPDATE/RFC 2136.

### Extensão opcional, fora do caminho crítico

- [ ] Repetir o experimento com TSIG e explicar o que ele autentica e o que não criptografa.

---

## Fase 3 — Implementar mDNS e DNS-SD com Avahi

**Pergunta:** dois serviços podem ser descobertos por multicast em `.local`, sem consultar os servidores DNS unicast do laboratório?

### Etapa 3A — Experimento mínimo

- [ ] Separar conceitualmente mDNS/DNS-SD de DNS autoritativo, DDNS e do `resolver` do Nginx.
- [ ] Usar nomes `.local` e UDP 5353 multicast; não reutilizar `DomainExpansion.com`.
- [ ] Definir o escopo do teste: apenas host, dois dispositivos na LAN ou containers na bridge.
- [ ] Começar pela opção mais simples no Linux: um único Avahi no host ou um container isolado com `network_mode: host`.
- [ ] Não executar dois daemons Avahi simultaneamente no mesmo namespace de rede.
- [ ] Publicar dois serviços `_http._tcp`, correspondentes aos endpoints dos apps, e registrar nome, alvo e porta.
- [ ] Testar descoberta com `avahi-browse`, resolução com `avahi-resolve` e acesso HTTP ao endpoint publicado.

O host analisado já possui `avahi-daemon` e `avahi-resolve` instalados, mas o serviço estava inativo durante a análise. Isso facilita um primeiro experimento sem adicionar outro daemon à bridge atual.

**Critérios de conclusão da etapa 3A:**

- [ ] A descoberta lista os dois serviços HTTP esperados.
- [ ] O nome `.local` resolve no escopo escolhido.
- [ ] O acesso ao serviço descoberto funciona e usa a porta publicada correta.
- [ ] Parar um serviço remove ou invalida seu anúncio conforme o comportamento observado e documentado.

### Etapa 3B — Rede local ou containers, como experimento separado

- [ ] Para teste na LAN, verificar multicast e firewall em um segundo dispositivo real.
- [ ] Para containers, estudar primeiro o comportamento de multicast na bridge; apenas publicar/mapear UDP 5353 não reproduz automaticamente mDNS na LAN.
- [ ] Documentar que `network_mode: host` muda o isolamento e não combina com o esquema atual de IP fixo na bridge.
- [ ] Não inserir `224.0.0.251` como se fosse um servidor no `resolver` unicast do Nginx.
- [ ] Só tentar integração do proxy com nomes `.local` depois de NSS/Avahi e resolução pelo sistema estarem funcionando.

---

## Fase 4 — Integração e experimentos de falha

**Pergunta:** o comportamento do sistema continua explicável quando um componente falha ou muda de endereço?

- [ ] Parar app1 e observar o balanceamento, os erros e a recuperação.
- [ ] Parar o DNS primário e medir por quanto tempo/com quais dados o secundário responde.
- [ ] Parar o secundário e verificar quais rotas/clientes eram dependentes dele.
- [ ] Alterar um lease e acompanhar a sequência DHCP → DNS/DDNS → proxy.
- [ ] Reiniciar toda a stack e comparar o resultado com um clone limpo.
- [ ] Executar o experimento mDNS sem os servidores unicast para demonstrar sua independência.
- [ ] Montar uma matriz final de testes com resultado esperado, resultado observado e interpretação.

## Melhorias opcionais, depois dos objetivos de redes

Estas melhorias são úteis, mas não devem atrasar BIND9, DDNS e mDNS:

- fixar versões das imagens em vez de depender sempre de `latest`;
- retirar `BIND9_USER=root` depois de compreender e corrigir as permissões;
- revisar a necessidade de cada `cap_add`;
- adicionar healthchecks somente onde ajudarem a estudar prontidão e dependências;
- organizar scripts de setup, teste e reset com nomes que expressem seus efeitos;
- corrigir detalhes visuais dos sites estáticos separadamente dos experimentos de rede.

## Próxima sessão recomendada

1. Subir o daemon do Docker e capturar o estado real com `docker compose ps` e logs.
2. Executar os testes da Fase 0 e corrigir nomes/portas obsoletos.
3. Medir SOA, AXFR e registros no dnsmasq e no BIND antes de mudar mais configurações.
4. Corrigir somente o BIND secundário e escrever o relatório.
5. Em sessões seguintes, fazer DDNS manual, integração DHCP → DDNS e, por fim, mDNS.

Assim, cada erro encontrado continua sendo material de aprendizado, sem misturar três protocolos novos no mesmo diagnóstico.

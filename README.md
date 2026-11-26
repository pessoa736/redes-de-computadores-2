# Redes de Computadores 2

Repositório de estudos e experimentos da disciplina Redes de Computadores 2 (RC2), ministrada pelo professor Vitor Saraiva Ramos na Escola de Ciências e Tecnologia (ECT/UFRN).

Isto é um laboratório incremental, não um serviço pronto para produção. A intenção é poder alterar uma parte da rede, executar testes e registrar o que foi observado.

## O laboratório atual

- proxy reverso Nginx;
- balanceamento entre dois aplicativos HTTP;
- DHCP com dnsmasq;
- DNS autoritativo/recursivo com dnsmasq;
- DDNS funcional pela integração nativa dos leases DHCP com o DNS;
- status e detalhes em tempo real para apps, proxy e infraestrutura DNS;
- BIND9 como segundo DNS: secundário replicado (AXFR) da zona do dnsmasq;
- mDNS/DNS-SD: os apps anunciam `.local` e `_http._tcp` por multicast (Avahi);
- experimentos de falha (Fase 4): DNS, backend, restart total e subida limpa, com esperado × observado.

A topologia inicial está em [docs/topologia-fase-0.md](docs/topologia-fase-0.md). As etapas atuais estão em [docs/ROADMAP.md](docs/ROADMAP.md) e a organização da disciplina em [docs/conteudo-didatico.md](docs/conteudo-didatico.md).

## Requisitos

- Docker Engine;
- Docker Compose v2;
- permissão para acessar o daemon do Docker;
- Python 3 no host para o agregador de status;
- portas 8080, 8081 e 8082 livres no host;
- sub-redes `172.20.0.0/16`, `172.31.250.0/24` e `172.31.251.0/24` sem uso na máquina;
- internet no primeiro `up` (imagens do Docker Hub e pacotes `apt` dos builds).

No host não é preciso `curl`, `dig` nem `column`: essas ferramentas ficam dentro da imagem de testes.

### Numa máquina nova (ex.: laboratório 3-4, Ubuntu)

```sh
./scripts/lab.sh doctor   # confere Docker, Compose v2, portas, sub-redes, disco e Python
```

Se o `doctor` acusar falta do Docker no Ubuntu: `sudo apt install docker.io docker-compose-v2`. Para usar sem `sudo`, o usuário precisa estar no grupo `docker` (`sudo usermod -aG docker $USER`, depois sair e entrar de novo). O antigo `docker-compose` v1 (com hífen) não serve.

Validado numa simulação de Ubuntu 24.04.5 limpo, com Docker 29.1.3 e Compose 2.40.3 dos repositórios do Ubuntu, usuário comum de uid 1001 e sem `curl` no host. Detalhes em [docs/relatorio-portabilidade.md](docs/relatorio-portabilidade.md).

## Subir e testar

A partir da raiz do repositório:

```sh
./scripts/lab.sh up
./scripts/lab.sh test
```

O primeiro comando prepara os diretórios locais de estado, constrói as imagens e sobe os serviços. O segundo constrói o cliente de testes e verifica configuração, DHCP, DNS, rotas do proxy, portas publicadas, HTML/CSS/ativos estáticos e uma amostra de balanceamento.

Os testes não executam `apt-get install`: `curl`, `dig`, `dhclient` e as demais ferramentas pertencem à imagem `lab-client`.

Endereços publicados no host:

- painel do proxy: http://localhost:8080/
- app1 pelo proxy: http://localhost:8080/app1/
- app2 pelo proxy: http://localhost:8080/app2/
- balanceamento: http://localhost:8080/aleatorio/
- app1 direto: http://localhost:8081/
- app2 direto: http://localhost:8082/

## Consultar status e detalhes

```sh
./scripts/lab.sh status
./scripts/lab.sh status --details
```

O primeiro comando apresenta o estado resumido de processo e função. O segundo produz JSON com endereços, leases, respostas DNS, upstreams e falhas anteriores.

- `CORE`: app1, app2, proxy e dnsmasq;
- `GLOBAL`: inclui o BIND9 (DNS secundário);
- `READY`: serviço executando seu papel;
- `DEGRADED`: serviço responde, mas uma dependência falhou;
- `DOWN`: processo parado ou função indisponível;
- `UNKNOWN`: medida funcional indisponível.

Endpoints HTTP:

- proxy: http://localhost:8080/status e http://localhost:8080/details
- app1: http://localhost:8081/status e http://localhost:8081/details
- app2: http://localhost:8082/status e http://localhost:8082/details

Cada consulta mede o estado no momento; não existe JSON estático de saúde. Para validar também a falha e a recuperação:

```sh
./scripts/lab.sh test-status
```

**Atenção:** esse teste para app1, verifica app1 DOWN/proxy DEGRADED e depois o reinicia. Um trap tenta recuperar app1 mesmo quando uma asserção falha.

## Testar o DDNS

```sh
./scripts/lab.sh test-ddns
```

A bateria da Fase 1 verifica:

- registro automático de clientes novos;
- clientes concorrentes e ausência de A duplicados;
- reaquisição e renovação periódica sem mudança de IP;
- substituição de IP e liberação atrasada do lease antigo;
- remoção por DHCPRELEASE e expiração por tempo;
- rejeição de hostname inválido;
- mudança real do IP de app1 sem reiniciar o proxy;
- persistência após restart do dnsmasq.

**Atenção:** o teste recria app1 e cria clientes/rede descartáveis. Ele não deve ser usado como um teste read-only. Os recursos temporários são removidos ao final; app1 permanece recriado e funcional.

A expiração usa uma rede isolada com lease de dois minutos, por isso a bateria completa leva alguns minutos.

## Testar o BIND9 (segundo DNS)

```sh
./scripts/lab.sh test-bind9
```

Valida `named-checkconf`, estabilidade (sem loop de restart), serial igual no ns1 e no ns2, respostas autoritativas, PTR, ausência dos antigos registros `$GENERATE`, a chegada de um lease DHCP novo ao ns2 e sua remoção após `DHCPRELEASE`, e o restart do BIND. Cria um lease descartável. Detalhes em [docs/relatorio-fase-2.md](docs/relatorio-fase-2.md).

Consultas manuais (de dentro da rede do lab):

```sh
dig @172.20.0.101 DomainExpansion.com SOA
dig @172.20.0.101 app-super-fodastico-1.DomainExpansion.com
cat state/bind9/db.DomainExpansion.com   # zona transferida, em texto
```

A rota `http://localhost:8080/ns2/app-super-fodastico-1/` acessa o app resolvendo pelo BIND9.

## Testar o mDNS

```sh
./scripts/lab.sh test-mdns
```

**Atenção:** para app2 e depois dnsmasq+bind9 temporariamente (um trap religa tudo). Verifica `avahi-browse`/`avahi-resolve`, acesso ao endpoint descoberto, desaparecimento e recuperação do anúncio e a descoberta com ns1 e ns2 desligados. Detalhes em [docs/relatorio-fase-3.md](docs/relatorio-fase-3.md).

## Experimentos de falha (Fase 4)

```sh
./scripts/lab.sh test-falhas
```

**Atenção:** para ns1, ns2 e app1 (um de cada vez), reinicia a stack e faz uma subida limpa, apagando `state/dnsmasq` e `state/bind9` (mas não `state/test-results`). Um trap religa tudo. O resumo esperado × observado fica em `state/test-results/falhas-resumo.tsv`. Detalhes em [docs/relatorio-fase-4.md](docs/relatorio-fase-4.md).

Estudo complementar do mDNS no proxy: `./scripts/lab.sh test-mdns-proxy` (Nginx descartável; para o app1 por alguns segundos).

## Comandos do laboratório

```sh
./scripts/lab.sh status       # estado funcional resumido dos serviços
./scripts/lab.sh test-status  # para app1 e testa falha/recuperação
./scripts/lab.sh test-bind9   # BIND9 secundário: AXFR, convergência, restart
./scripts/lab.sh test-mdns    # mDNS/DNS-SD; para serviços temporariamente
./scripts/lab.sh test-mdns-proxy # estudo: Nginx com nomes .local
./scripts/lab.sh test-falhas  # Fase 4: falhas, restart e subida limpa
./scripts/lab.sh logs         # logs de todos os serviços
./scripts/lab.sh logs app1    # logs de um serviço
./scripts/lab.sh restart      # reinicia sem apagar volumes nem state/
./scripts/lab.sh down         # remove containers, preserva volumes e state/
./scripts/lab.sh reset        # destrutivo: volumes e state/ são apagados
```

`reset_containers.sh` chama o reset destrutivo. `restart_containers.sh` executa apenas o reinício normal; ele não usa mais `docker compose down -v`.

Os antigos `digtest.sh` e `curltest.sh` continuam disponíveis como atalhos, mas a bateria completa é preferível porque o teste de DNS usa os IPs descobertos pelo teste de DHCP:

```sh
./scripts/lab.sh test
```

## Organização do repositório

```text
redes-de-computadores-2/
├── app1/                    # site e configuração Nginx do app1
├── app2/                    # site e configuração Nginx do app2
├── bind9/                   # BIND9 secundário (named.conf.local/options)
├── dnsmasq/                 # DHCP, DDNS nativo e hook histórico
├── docs/                    # roadmap, topologia e relatórios
├── mdns/                    # Avahi: apps, serviço _http._tcp e refletor (lan-sim)
├── rev-proxy/               # configuração e site do proxy
├── shared/static/           # CSS único compartilhado pelos três serviços
├── scripts/                 # ciclo de vida e agregação de status
├── status/                  # adaptador HTTP vivo dos apps e do proxy
├── tests/                   # imagem e testes separados por responsabilidade
├── docker-compose.yml
├── dockerfile-app-setup
└── entrypoint.sh
```

## Arquivos gerados em execução

O diretório `state/` é local e ignorado pelo Git:

- `state/dnsmasq/dnsmasq.leases`: leases usados pelo DDNS nativo;
- `state/bind9/`: zona transferida do ns1 (`db.DomainExpansion.com`, texto);
- `state/test-results/`: endereços observados e relatórios das execuções.

`dnsmasq/order.sh` e `dnsmasq/dinamic-hosts.example` pertencem ao experimento histórico por hook. Eles não são montados pelo Compose atual: usá-los junto com o mecanismo nativo produzia dois registros A idênticos. A análise está no relatório da Fase 1.

## Relatórios e histórico

- [Relatório da Fase 0](docs/relatorio-fase-0.md)
- [Relatório da Fase 1 — DDNS](docs/relatorio-fase-1.md)
- [Relatório da Fase 2 — BIND9](docs/relatorio-fase-2.md)
- [Relatório da Fase 3 — mDNS](docs/relatorio-fase-3.md)
- [Relatório da Fase 4 — falhas e integração](docs/relatorio-fase-4.md)
- [Relatório de status e detalhes](docs/relatorio-status.md)
- [Relatório de organização HTML/CSS](docs/relatorio-html-css.md)
- [Roadmap completo](docs/ROADMAP.md)
- `docs/execucoes/latest.txt`: execução mais recente;
- `docs/execucoes/historico.tar.gz`: execuções anteriores compactadas.
- [Marco histórico do proxy reverso](https://github.com/pessoa736/redes-de-computadores-2/tree/6bfa49aea15b00d15e37c32372a06a3337a66d00/aulas/aula%202)

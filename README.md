# Redes de Computadores 2

Repositório de estudos e experimentos da disciplina Redes de Computadores 2 (RC2), ministrada pelo professor Vitor Saraiva Ramos na Escola de Ciências e Tecnologia (ECT/UFRN).

Isto é um laboratório incremental, não um serviço pronto para produção. A intenção é poder alterar uma parte da rede, executar testes e registrar o que foi observado.

## O laboratório atual

- proxy reverso Nginx;
- balanceamento entre dois aplicativos HTTP;
- DHCP com dnsmasq;
- DNS autoritativo/recursivo com dnsmasq;
- DDNS funcional pela integração nativa dos leases DHCP com o DNS;
- BIND9 como segundo servidor DNS, ainda em correção;
- mDNS planejado para a próxima trilha depois do BIND9.

A topologia inicial está em [docs/topologia-fase-0.md](docs/topologia-fase-0.md). As etapas atuais estão em [docs/ROADMAP.md](docs/ROADMAP.md) e a organização da disciplina em [docs/conteudo-didatico.md](docs/conteudo-didatico.md).

## Requisitos

- Docker Engine;
- Docker Compose v2;
- permissão para acessar o daemon do Docker;
- portas 8080, 8081 e 8082 livres no host.

## Subir e testar

A partir da raiz do repositório:

```sh
./scripts/lab.sh up
./scripts/lab.sh test
```

O primeiro comando prepara os diretórios locais de estado, constrói as imagens e sobe os serviços. O segundo constrói o cliente de testes e verifica configuração, DHCP, DNS, rotas do proxy, portas publicadas e uma amostra de balanceamento.

Os testes não executam `apt-get install`: `curl`, `dig`, `dhclient` e as demais ferramentas pertencem à imagem `lab-client`.

Endereços publicados no host:

- painel do proxy: http://localhost:8080/
- app1 pelo proxy: http://localhost:8080/app1/
- app2 pelo proxy: http://localhost:8080/app2/
- balanceamento: http://localhost:8080/aleatorio/
- app1 direto: http://localhost:8081/
- app2 direto: http://localhost:8082/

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

## Comandos do laboratório

```sh
./scripts/lab.sh status       # estado dos containers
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
├── bind9/                   # configuração e material de estudo do BIND9
├── dnsmasq/                 # DHCP, DDNS nativo e hook histórico
├── docs/                    # roadmap, topologia e relatórios
├── rev-proxy/               # configuração e site do proxy
├── scripts/lab.sh           # preparação e ciclo de vida do laboratório
├── tests/                   # imagem e testes separados por responsabilidade
├── docker-compose.yml
├── dockerfile-app-setup
└── entrypoint.sh
```

## Arquivos gerados em execução

O diretório `state/` é local e ignorado pelo Git:

- `state/dnsmasq/dnsmasq.leases`: leases usados pelo DDNS nativo;
- `state/bind9/`: cache e zonas gravadas pelo BIND;
- `state/test-results/`: endereços observados e relatórios das execuções.

`dnsmasq/order.sh` e `dnsmasq/dinamic-hosts.example` pertencem ao experimento histórico por hook. Eles não são montados pelo Compose atual: usá-los junto com o mecanismo nativo produzia dois registros A idênticos. A análise está no relatório da Fase 1.

## Relatórios e histórico

- [Relatório da Fase 0](docs/relatorio-fase-0.md)
- [Relatório da Fase 1 — DDNS](docs/relatorio-fase-1.md)
- [Roadmap completo](docs/ROADMAP.md)
- `docs/execucoes/latest.txt`: execução mais recente;
- `docs/execucoes/historico.tar.gz`: execuções anteriores compactadas.
- [Marco histórico do proxy reverso](https://github.com/pessoa736/redes-de-computadores-2/tree/6bfa49aea15b00d15e37c32372a06a3337a66d00/aulas/aula%202)

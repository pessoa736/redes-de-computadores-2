# Redes de Computadores 2

Repositório de estudos e experimentos da disciplina Redes de Computadores 2 (RC2), ministrada pelo professor Vitor Saraiva Ramos na Escola de Ciências e Tecnologia (ECT/UFRN).

Isto é um laboratório incremental, não um serviço pronto para produção. A intenção é poder alterar uma parte da rede, executar testes e registrar o que foi observado.

## O laboratório atual

- proxy reverso Nginx;
- balanceamento entre dois aplicativos HTTP;
- DHCP com dnsmasq;
- DNS autoritativo/recursivo com dnsmasq;
- integração dos leases DHCP com nomes DNS por um script;
- BIND9 como segundo servidor DNS, ainda em correção;
- DDNS e mDNS planejados nas próximas fases.

A topologia e os nomes usados estão em [docs/topologia-fase-0.md](docs/topologia-fase-0.md). As próximas etapas estão em [docs/ROADMAP.md](docs/ROADMAP.md).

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

O primeiro comando prepara os arquivos locais de estado, constrói as imagens e sobe os serviços. O segundo constrói o cliente de testes e verifica configuração, DHCP, DNS, rotas do proxy, portas publicadas e uma amostra de balanceamento.

Os testes não executam `apt-get install`: `curl`, `dig` e as demais ferramentas pertencem à imagem `lab-client`.

Endereços publicados no host:

- painel do proxy: http://localhost:8080/
- app1 pelo proxy: http://localhost:8080/app1/
- app2 pelo proxy: http://localhost:8080/app2/
- balanceamento: http://localhost:8080/aleatorio/
- app1 direto: http://localhost:8081/
- app2 direto: http://localhost:8082/

## Comandos do laboratório

```sh
./scripts/lab.sh status       # estado dos containers
./scripts/lab.sh logs         # logs de todos os serviços
./scripts/lab.sh logs app1    # logs de um serviço
./scripts/lab.sh restart      # reinicia sem apagar volumes nem state/
./scripts/lab.sh down         # remove containers, preserva volumes e state/
./scripts/lab.sh reset        # destrutivo: volumes e state/ são apagados
```

`reset_containers.sh` chama o reset destrutivo. `restart_containers.sh` agora executa apenas o reinício normal; ele não usa mais `docker compose down -v`.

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
├── dnsmasq/                 # DHCP, DNS e hook de leases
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

- `state/dnsmasq/dinamic-hosts`: nomes atualizados pelo hook do DHCP;
- `state/bind9/`: cache e zonas gravadas pelo BIND;
- `state/test-results/`: endereços observados e relatórios das execuções.

`dnsmasq/dinamic-hosts.example` é apenas o modelo versionado. Assim, um clone novo não começa anunciando leases antigos.

## Relatórios e histórico

- [Relatório da Fase 0](docs/relatorio-fase-0.md)
- [Roadmap completo](docs/ROADMAP.md)
- [Marco histórico do proxy reverso](https://github.com/pessoa736/redes-de-computadores-2/tree/6bfa49aea15b00d15e37c32372a06a3337a66d00/aulas/aula%202)

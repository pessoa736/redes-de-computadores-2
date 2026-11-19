# Relatório da Fase 0

## Situação final

A Fase 0 está implementada e verificada em execução. O laboratório passou tanto em uma subida limpa quanto depois de `docker compose restart`, com DHCP, DNS, rotas HTTP e balanceamento comprovados por testes reais.

O BIND9 continua fora dos critérios desta fase. Ele ainda apresenta reinicializações e será tratado na Fase 1; esse problema não foi ocultado nem marcado como resolvido.

## Resultado da validação final

Comandos executados na sessão antiga, que ainda não tinha herdado o grupo `docker`:

```sh
newgrp docker -c './scripts/lab.sh reset'
newgrp docker -c './scripts/lab.sh test'
newgrp docker -c './scripts/lab.sh restart && ./scripts/lab.sh test'
```

A subida limpa passou em 2026-11-19T17:49:31Z. A validação final após restart ocorreu em 2026-11-19T18:07:47Z, sem sleep artificial antes dos testes:

| Teste | Resultado | Evidência observada |
| --- | --- | --- |
| Configuração e sintaxe | PASS | 18 scripts, Compose e estado local válidos |
| DHCP em app1 | PASS | lease `172.20.0.110` observado após 18 tentativas |
| DHCP em app2 | PASS | lease `172.20.0.115` observado após 1 tentativa |
| DNS estático | PASS | ns1 = `172.20.0.100`; ns2 = `172.20.0.101` |
| DNS de app1 | PASS | resposta convergiu para `172.20.0.110` |
| DNS de app2 | PASS | resposta convergiu para `172.20.0.115` |
| `/app1/` e `/app2/` | PASS | cada rota identificou o backend correto |
| Portas 8081 e 8082 | PASS | os dois apps responderam pelo namespace de rede do host |
| Balanceamento | PASS | prontidão após 3 tentativas; amostra final: app1 = 10, app2 = 10, falhas = 0 |

Resultado da bateria:

```text
RESULTADO: PASS (Configuração e sintaxe)
RESULTADO: PASS (DHCP nos aplicativos)
RESULTADO: PASS (DNS com os IPs atuais)
RESULTADO: PASS (Rotas HTTP do proxy)
RESULTADO: PASS (Amostra de balanceamento)
Falhas: 0
```

Log integral preservado em:

```text
docs/execucoes/latest.txt
```

## Correções feitas no host

1. `containerd.service` e `docker.service` ficaram ativos; o servidor Docker respondeu com versão `29.10.0`.
2. O usuário `davi` passou a constar no grupo `docker`. A sessão antiga do agente precisou de `newgrp docker -c` porque grupos não são adicionados retroativamente a processos já abertos.
3. O arquivo `~/.docker/config.json` apontava para o helper inexistente `docker-credential-desktop`. A chave global `credsStore: desktop` foi removida, preservando as demais configurações e credenciais.
4. Foi criado um backup antes dessa alteração:

```text
/home/davi/.docker/config.json.backup-20261119T140431
```

Em uma sessão nova, os comandos normais já devem usar o grupo atualizado:

```sh
./scripts/lab.sh up
./scripts/lab.sh test
```

## Correções feitas no laboratório

### Proxy e re-resolução

O proxy usava Nginx `1.26.3` e mantinha os IPs encontrados no startup. Quando os leases mudavam, o DNS convergia, mas o proxy continuava tentando os endereços antigos e retornando 502.

O proxy agora usa Nginx `1.29`:

- o upstream possui zona compartilhada e `resolve` nos dois servidores;
- o resolver usa `valid=5s` e `ipv6=off`;
- `/app1/` e `/app2/` usam variáveis em `proxy_pass`, forçando resolução pelo resolver configurado;
- a imagem é `nginx:1.29`, pois re-resolução dinâmica de upstream no Nginx OSS exige versão >= 1.27.3.

### Hook DHCP → DNS

Foram corrigidos três problemas observados:

- `pkill -HUP dnsmasq` sinalizava também o processo auxiliar de `dhcp-script`; o script agora escolhe somente o processo principal com `pgrep -o dnsmasq`;
- o BusyBox da imagem não retornou PID com `pgrep -x`; essa flag foi removida e falhas de `kill` agora produzem erro explícito;
- eventos com o quarto argumento vazio passaram a usar `DNSMASQ_SUPPLIED_HOSTNAME` como fallback documentado.

O hook registra ação, IP e hostname nos logs do dnsmasq, permitindo separar ausência de evento, hostname vazio e falha de reload.

### Restart dos aplicativos

O entrypoint do Ubuntu Nginx tentava recriar `/etc/nginx/sites-enabled/default.conf` e encerrava com `File exists` no segundo start. O `entrypoint.sh` agora remove esse symlink gerado antes de chamar o entrypoint original. O restart completo dos apps foi executado com sucesso.

Também foi observado que o `dhclient` podia remover o IP atribuído pelo Docker durante o restart, deixando as portas 8081/8082 sem destino. O entrypoint agora guarda o CIDR Docker antes de configurar o lease e o restaura se ele desaparecer. As duas famílias de endereço permanecem presentes, e as portas publicadas passaram no teste.

### Prontidão dos testes

Os testes agora esperam convergência real, com limites explícitos:

- DHCP: até 45 tentativas por app;
- DNS: até 15 tentativas por nome;
- rotas HTTP: até 15 tentativas;
- balanceamento: primeiro exige observar os dois backends em até 30 tentativas de prontidão; depois executa 20 requisições medidas sem retry.

As esperas não transformam timeout em PASS: se a convergência não ocorrer dentro do limite, o teste falha.

## Material implementado anteriormente e mantido

- topologia e tabela de serviços em `docs/topologia-fase-0.md`;
- README com estrutura e comandos atuais;
- `scripts/lab.sh` com preparação, ciclo de vida e testes;
- reset destrutivo separado do restart normal;
- cliente `lab-client` com ferramentas instaladas no build;
- estado gravável isolado em `state/` e ignorado pelo Git;
- modelo `dnsmasq/dinamic-hosts.example` sem leases antigos;
- testes separados por camada e relatório agregado sem parar no primeiro erro.

## Histórico e limitações

As 15 execuções com falha e sucesso foram preservadas em `docs/execucoes/historico.tar.gz`. A execução mais recente também está disponível diretamente em `docs/execucoes/latest.txt`. Elas mostram o bloqueio inicial do daemon, os 502 por IP obsoleto, as corridas de prontidão e as mudanças feitas até a convergência.

Um teste invasivo com `dhclient -r` mostrou que liberar o lease manualmente também pode remover o IP atribuído pelo Docker. Esse procedimento não faz parte da bateria nem do ciclo normal do laboratório; o estado contaminado foi descartado com reset antes da validação final.

Também foi observado que editores que substituem arquivos atomicamente podem deixar um bind mount de arquivo único apontando para o inode antigo. Depois de editar `dnsmasq/order.sh`, o serviço precisa ser reiniciado para receber a nova versão com esse tipo de mount.

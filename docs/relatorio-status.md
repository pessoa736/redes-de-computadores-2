# Relatório — status e detalhes dos serviços

## Objetivo e resultado

A instrumentação pendente foi implementada para responder, em tempo real, se os serviços estão vivos, prontos ou degradados e com qual configuração estão operando.

O resultado não é uma página estática de "OK": cada consulta executa verificações novas de processo, DNS, DHCP e HTTP.

## Arquitetura

Um adaptador em Python, usando somente a biblioteca padrão, escuta na porta interna 91 dos containers de app1, app2 e proxy. O Nginx publica essas medições na porta 90:

- `/status`: estado atual e resumo das verificações;
- `/details`: endereços, leases, upstreams, respostas DNS, URLs verificadas e histórico de falhas.

O proxy lê `state/dnsmasq/dnsmasq.leases` como somente leitura e mede diretamente `172.20.0.100` e `172.20.0.101`. Não foi necessário montar o socket do Docker nem instalar uma stack de monitoramento.

`./scripts/lab.sh status` combina os endpoints com `docker inspect`:

- `CORE`: app1, app2, proxy e dnsmasq;
- `GLOBAL`: inclui também o BIND9, que permanece um experimento separado e atualmente quebrado.

`./scripts/lab.sh status --details` produz o JSON completo.

## Estados medidos

- `READY`: as verificações do papel do serviço passaram.
- `DEGRADED`: o serviço ainda responde, mas uma dependência ou backend falhou.
- `DOWN`: processo parado ou função principal indisponível.
- `UNKNOWN`: o processo existe, mas não foi possível obter uma medida funcional confiável.

Durante a inicialização, uma conexão recusada pode produzir `DOWN` antes que o serviço fique pronto. O teste aguarda convergência real em vez de transformar processo criado em prontidão.

## Dados expostos

### Aplicativos

- identidade e FQDN;
- IP Docker e IP DHCP;
- escopo e tempo de vida dos endereços;
- último lease ISC e datas de renovação/expiração;
- resposta A do próprio nome;
- HTTP local do Nginx.

### Proxy

- respostas DNS atuais dos dois upstreams;
- acesso HTTP direto a cada backend;
- acesso às rotas `/app1/` e `/app2/` pelo próprio Nginx;
- leases ativos, nome, IP e expiração no dnsmasq;
- coerência entre cada lease e seu registro A;
- consulta SOA ao BIND9;
- falhas anteriores separadas por caminho de verificação.

O histórico por caminho evita que o erro contínuo do BIND9 apague a evidência anterior de uma falha de app1.

## Teste de falha real

O teste executa:

1. medição inicial de todos os endpoints e do agregado;
2. `docker compose stop app1`, sem parar proxy ou app2;
3. espera pela transição real;
4. `docker compose start app1`;
5. espera pela recuperação e confirmação do histórico.

Resultado observado:

| Momento | app1 | app2 | proxy | CORE |
| --- | --- | --- | --- | --- |
| Inicial | READY | READY | READY | READY |
| app1 parado | DOWN | READY | DEGRADED | DEGRADED |
| app1 recuperado | READY | READY | READY | READY |

O BIND9 permaneceu `DOWN`, portanto o estado global final ficou `DEGRADED` mesmo com o núcleo `READY`.

## Evidências

- `status-20261120T032417Z.txt`: bateria formal, dois grupos PASS.
- `fase-0-20261120T032456Z.txt`: regressão, cinco grupos PASS.
- `status-20261120T032641Z.txt`: aceitação após reset limpo, dois grupos PASS.
- `fase-0-20261120T032726Z.txt`: regressão após reset, cinco grupos PASS.
- `status-20261120T032959Z.txt`: execução final, dois grupos PASS.

A execução final validou 26 scripts shell, 3 scripts Python, o Compose e os diretórios de estado. A amostra de balanceamento continuou com 10 respostas de cada app em 20 requisições, sem falhas.

## Problemas encontrados e corrigidos

- O primeiro teste de falha usou timeout de 4 segundos no cliente e 3 no agregador. Durante a parada, a medição do proxy levava 4,2–5,1 segundos. O cliente foi ajustado para 15 segundos, sem remover os limites internos de DNS/HTTP.
- O histórico inicial guardava somente o erro mais recente do serviço. Foi separado por caminho para preservar a falha de app1 mesmo com o BIND9 continuamente quebrado.
- O item individual de um registro divergente do lease passou a receber `DEGRADED`, não apenas o resumo do dnsmasq.

## Limitações

- O histórico fica na memória do adaptador e é perdido ao recriar o container.
- O proxy mede a resposta DNS atual e testa suas próprias rotas; não lê uma API interna inexistente do Nginx para afirmar qual IP está em cada entrada interna do upstream.
- O BIND9 é consultado por SOA e inspecionado como processo, mas sua zona e correção pertencem à Fase 2.
- O comando de status retorna sucesso quando consegue medir o laboratório, mesmo que encontre serviços `DOWN`; o estado observado é dado do relatório, não erro da própria medição.

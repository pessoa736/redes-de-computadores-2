# Relatório da Fase 1 — DDNS funcional

## Pergunta e resultado

**Pergunta:** um cliente DHCP consegue obter um nome DNS automaticamente, sem mapeamento manual específico para esse cliente, e manter esse nome coerente durante renovação, mudança de IP, liberação e expiração?

**Resultado:** sim. A fase foi validada em execução com a integração nativa DHCP → DNS do dnsmasq. Não foi necessário usar `nsupdate` nem RFC 2136.

Execução final: `fase-1-20261119T233530Z.txt`, preservada em `docs/execucoes/historico.tar.gz`. A mesma execução está em `docs/execucoes/latest.txt`.

## Descoberta principal: o hook duplicava o mecanismo nativo

O laboratório chegou a esta fase com este caminho:

1. evento do DHCP;
2. `dnsmasq/order.sh`;
3. escrita em `state/dnsmasq/dinamic-hosts`;
4. leitura desse arquivo por `addn-hosts`;
5. SIGHUP no dnsmasq.

A primeira execução mostrou que um cliente novo retornava **dois registros A idênticos**. A consulta crua em app1 confirmou o mesmo problema. O `sort -u` usado pelo teste anterior escondia a duplicidade.

O dnsmasq já publica no DNS os hostnames dos leases DHCP ativos. O hook criava uma segunda origem para o mesmo nome e endereço.

## Arquitetura adotada

O caminho ativo ficou mais simples:

1. o cliente informa seu hostname no DHCP;
2. o dnsmasq atribui o lease no pool `172.20.0.110–150`;
3. as opções `domain=DomainExpansion.com` e `expand-hosts` formam o nome completo;
4. o próprio dnsmasq publica o registro enquanto o lease é válido;
5. mudanças, liberação e expiração são refletidas sem um arquivo `addn-hosts` paralelo.

O lease file foi direcionado para:

  state/dnsmasq/dnsmasq.leases

Esse diretório é montado em `/var/lib/dnsmasq` e permanece fora do Git.

`dnsmasq/order.sh` e `dnsmasq/dinamic-hosts.example` foram preservados como artefatos históricos, mas não são montados nem executados pelo Compose atual.

## Alterações de implementação

- Remoção de `addn-hosts` e `dhcp-script` da configuração ativa.
- Configuração explícita de `dhcp-leasefile=/var/lib/dnsmasq/dnsmasq.leases`.
- Substituição dos mounts de arquivos dinâmicos por um mount do diretório de estado do dnsmasq.
- `lab.sh prepare` deixou de criar um arquivo de hosts redundante.
- A imagem `lab-client` passou a incluir `isc-dhcp-client`.
- Os testes de DNS passaram a exigir exatamente um registro A, sem usar `sort -u` para esconder duplicidade.
- Criação de clientes DHCP descartáveis para testes de ciclo de vida.
- Criação de uma rede isolada com lease de dois minutos para renovação periódica e expiração.
- Criação do comando `./scripts/lab.sh test-ddns`.

## Cenários executados

### 1. Registro e concorrência

Dois clientes com hostnames diferentes foram iniciados em paralelo. Cada um recebeu um IP distinto e seu próprio nome `hostname.DomainExpansion.com`, com exatamente um registro A.

Não houve edição manual de DNS para nenhum dos clientes.

### 2. Reaquisição do mesmo endereço

Um segundo processo `dhclient` no cliente A obteve novamente o mesmo IP. O registro permaneceu único e correto.

Esse cenário usa um novo DHCPDISCOVER e não foi confundido com a renovação periódica. A mensagem `Address already assigned` ocorre porque o segundo processo tenta configurar um endereço que o primeiro já possui; o DHCPACK e a estabilidade do DNS foram observados.

### 3. Renovação periódica real

Na rede isolada, o dnsmasq anunciou lease de 2 minutos e T1 de 1 minuto. Um novo DHCPREQUEST/DHCPACK foi observado antes da expiração.

Na execução final, a renovação apareceu aproximadamente 47 segundos depois do início da espera, manteve `172.30.0.109` e não alterou o nome.

> Nota (2026-11-26): a rede isolada deste teste passou de `172.30.0.0/24` para `172.31.250.0/24`, porque outro projeto no mesmo host já usa `172.30.0.0/24` e o `docker network create` falhava com `Pool overlaps`.

### 4. Substituição de IP e DELETE atrasado

Um cliente C recebeu outro IP usando o mesmo hostname de A, enquanto A continuava ativo. O DNS passou a responder somente pelo endereço de C.

A liberação posterior do lease antigo de A não removeu o registro novo de C. Um segundo hostname, usado por B, permaneceu inalterado durante todo o cenário.

### 5. Liberação e expiração

Os leases de A, B e C foram liberados com `dhclient -r`; os nomes deixaram de responder e não restaram leases dos clientes de teste.

Para expiração, o cliente da rede isolada foi morto sem DHCPRELEASE. O nome desapareceu aproximadamente 118 segundos depois, na execução final.

O primeiro teste usou 20 segundos e esperou 60 segundos, mas o dnsmasq 2.80 aplicou seu mínimo de dois minutos. Isso foi corrigido no harness, não apresentado como sucesso prematuro.

### 6. Hostname inválido

Um cliente enviou `bad host`, contendo espaço. O lease ficou com `*` no campo de hostname e o hostname Docker válido não foi publicado como substituto.

### 7. Cadeia completa até o proxy

Na execução final:

- app1 começou em `172.20.0.112`;
- apenas app1 foi recriado, com o proxy no mesmo processo;
- app1 passou para `172.20.0.141`;
- app2 permaneceu em `172.20.0.148`;
- DNS, `/app1/`, `/app2/` e as portas publicadas continuaram corretos;
- `/aleatorio/` retornou 10 respostas de cada app em 20 requisições, sem falhas;
- o timestamp de início do proxy não mudou.

Depois, somente o dnsmasq foi reiniciado. Os registros continuaram únicos e corretos, e todas as rotas HTTP voltaram a responder.

## Evidências de aceitação

| Execução | Condição | Resultado |
| --- | --- | --- |
| `fase-1-20261119T225455Z` | hook antigo | FAIL real: dois A por cliente; mudança de IP/proxy passou |
| `fase-1-20261119T232431Z` | reset limpo, implementação nativa | PASS nos 6 grupos |
| `fase-0-20261119T232813Z` | restart completo da stack | PASS nos 5 grupos de regressão |
| `fase-1-20261119T233530Z` | bateria final com renovação periódica | PASS nos 6 grupos, zero falhas |

A execução final validou 23 scripts shell, o Compose com perfil de teste e os diretórios de estado.

## Limitações

- O lease principal é de 12 horas; sua expiração não foi esperada. A expiração foi medida na mesma versão do daemon, em rede isolada com lease de 2 minutos.
- A colisão deliberada de hostname é um teste de substituição, não uma recomendação de nomenclatura para produção.
- A renovação periódica foi observada no lease curto; a renovação de 12 horas do laboratório principal não foi esperada.
- O BIND9 continua reiniciando e não participa deste caminho. Sua correção pertence à Fase 2.
- O experimento não implementa DNS UPDATE/RFC 2136; ele atende ao DDNS funcional definido para o laboratório.

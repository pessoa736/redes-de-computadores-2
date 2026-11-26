# Relatório da Fase 3 — mDNS e descoberta de serviços

## Pergunta e resultado

**Pergunta:** clientes conseguem descobrir os serviços por multicast em `.local`, sem consultar o DNS unicast do laboratório?

**Resultado:** sim. app1 e app2 anunciam `app-super-fodastico-N.local` e o serviço DNS-SD `_http._tcp` (porta 90) por multicast. Um cliente na mesma rede descobre os dois serviços, resolve os nomes `.local`, acessa o endpoint descoberto — e tudo continua funcionando com **ns1 (dnsmasq) e ns2 (BIND9) desligados**.

Validação: `./scripts/lab.sh test-mdns` (Data: 2026-11-26).

## Como o mDNS difere do DNS do laboratório

| | DNS unicast (ns1/ns2) | mDNS |
| --- | --- | --- |
| Quem responde | um servidor configurado | o próprio dono do nome |
| Transporte | UDP 53 para um IP conhecido | UDP 5353 para o grupo `224.0.0.251` |
| Domínio | `DomainExpansion.com` | `.local` |
| Configuração central | zona, servidor, DHCP | nenhuma |
| Alcance | qualquer rede roteada | só o enlace local (TTL 255, não roteia) |

DNS-SD (RFC 6763) usa os mesmos tipos de registro do DNS para descrever serviços:

```text
PTR  _http._tcp.local                     -> app-super-fodastico-1 (lab RC2)._http._tcp.local
SRV  app-super-fodastico-1 (lab RC2)...   -> app-super-fodastico-1.local porta 90
TXT  app-super-fodastico-1 (lab RC2)...   -> path=/ lab=redes-de-computadores-2
A    app-super-fodastico-1.local          -> IPs da eth0
```

## Arquitetura

- **Escopo escolhido:** containers da rede `rede-do-balacobaco`. A bridge do Docker repassa multicast entre os containers da mesma rede, então não foi necessário `network_mode: host`.
- **Anunciantes:** um `avahi-daemon` dentro de cada app (pacote `avahi-daemon` em `dockerfile-app-setup`), iniciado pelo `entrypoint.sh` **depois** do DHCP para anunciar todos os IPs da `eth0`.
- **Configuração:** `mdns/avahi-daemon.conf` (só IPv4, só `eth0`, sem D-Bus) e `mdns/http.service` (o mesmo arquivo para os dois apps; `%h` vira o hostname).
- **Cliente:** a imagem `lab-client` ganhou `avahi-daemon`, `avahi-utils` e `dbus`. O teste sobe D-Bus + Avahi no cliente e usa `avahi-browse` / `avahi-resolve`.

Por que sem D-Bus nos apps: o D-Bus só é necessário para programas locais pedirem coisas ao Avahi (navegar, publicar dinamicamente). Os apps apenas publicam o próprio nome e um serviço estático de `/etc/avahi/services`, o que o daemon faz sozinho.

## Status

Cada app ganhou o check `mdns` em `/status`, feito por `mdns_query` em `status/server.py`: uma consulta mDNS real, escrita só com a biblioteca padrão do Python. Ela envia uma pergunta A ao grupo `224.0.0.251:5353` a partir de uma porta efêmera ("legacy unicast", RFC 6762 §6.7); o dono do nome responde diretamente.

```json
"mdns": {"name": "app-super-fodastico-1.local", "group": "224.0.0.251:5353",
         "answers": ["172.20.0.123", "172.20.0.2"], "responders": ["172.20.0.123"],
         "state": "READY"}
```

- `DOWN`: `avahi-daemon` não está rodando;
- `DEGRADED`: o daemon roda, mas ninguém respondeu o nome por multicast;
- `READY`: o nome foi respondido.

## Cenários executados

| Cenário | Resultado |
| --- | --- |
| `avahi-browse -r _http._tcp` lista app1 e app2 com nome, endereço e porta 90 | PASS |
| `avahi-resolve -n app-super-fodastico-N.local` | PASS |
| `curl` no endereço:porta **vindos do mDNS** retorna `<h1>appN</h1>` | PASS |
| `stop app2`: app2 some da descoberta, app1 continua | PASS |
| `start app2`: o anúncio volta (medido: ~15–26 s) | PASS |
| `stop dnsmasq bind9`: descoberta e resolução continuam | PASS |

## Observações e limitações

- **Dois IPs por nome:** cada app tem o IP do Docker e o IP do DHCP na mesma `eth0`, então `app-super-fodastico-N.local` tem dois registros A. Os dois funcionam. Isso evidencia que o mDNS anuncia o que está na interface, não o que um servidor decidiu.
- **Tempo de recuperação:** no restart, o `dhclient` (INIT-REBOOT) leva a maior parte dos ~15–26 s; o probing do Avahi leva ~1–2 s. O teste espera ativamente pelo `/status` em vez de usar um `sleep` fixo — com `sleep 6` a primeira versão do teste falhava.
- **Não roteia:** `.local` usa TTL 255 em link-local e não sai da rede `rede-do-balacobaco`. Acesso a partir do host Linux não foi verificado.
- **Dispositivo físico da LAN:** não testado (não havia um segundo aparelho na sessão). Ver a extensão abaixo, que simula outro segmento.

## Extensão 1 — descoberta a partir de outro segmento (refletor)

`./scripts/lab.sh test-mdns`, cenário 5, com o profile `lan-sim` do Compose:

- `lan-simulada` (`172.31.251.0/24`) é uma segunda rede Docker. O `lan-client` só está nela, como um aparelho de outra rede.
- `mdns-reflector` está nas **duas** redes e roda Avahi com `enable-reflector=yes` (`mdns/reflector.conf`): repete os pacotes mDNS de uma interface na outra.

| Cenário | Resultado |
| --- | --- |
| 5a. sem refletor: a `lan-simulada` não vê nenhum dos apps | PASS — multicast link-local não atravessa redes |
| 5b. com refletor: `avahi-browse` lista app1 e app2 e `avahi-resolve` resolve os `.local` | PASS |
| GET no endereço descoberto | não se aplica: `172.20.0.x` não tem rota a partir da `lan-simulada` |

O refletor resolve a **descoberta**, não o **acesso**. Os anúncios carregam IPs da rede do lab, e o Docker isola redes bridge diferentes. Num celular na LAN de casa aconteceria o mesmo: ele veria os nomes, mas `172.20.0.x` só existe dentro do host. Para um aparelho físico acessar, o caminho certo seria anunciar, a partir do host (`network_mode: host`), um serviço apontando para o IP do host e para as portas publicadas (`192.168.x.x:8081/8082`). Fica documentado como próximo passo; não foi verificado.

## Extensão 2 — estudo: o proxy consegue usar nomes `.local`?

`./scripts/lab.sh test-mdns-proxy` sobe um Nginx descartável (a imagem do proxy mais Avahi e `libnss-mdns`) e testa quatro hipóteses:

| Tentativa | Resultado |
| --- | --- |
| A. `resolver 224.0.0.251:5353` no Nginx | **falha**: `app-super-fodastico-1.local could not be resolved (110: Operation timed out)` → 502 |
| B. `getent hosts app-super-fodastico-1.local` (NSS → `mdns4_minimal` → Avahi) | resolve |
| C. `upstream { server app-super-fodastico-1.local:90; }` estático | 200 com `<h1>app1</h1>` |
| D. o mesmo upstream, com o app1 parado quando o Nginx sobe | o Nginx **não sobe**: `host not found in upstream` |

Por quê:

- O `resolver` do Nginx é um cliente DNS **unicast**. Ele manda a pergunta ao endereço configurado e só aceita resposta vinda desse mesmo endereço. No mDNS, quem responde é o dono do nome, a partir do próprio IP unicast, e não o grupo `224.0.0.251`. A resposta é descartada e a consulta expira.
- Upstreams **estáticos** são resolvidos uma única vez, no carregamento da configuração, via `getaddrinfo()`, que passa pelo NSS. Com `nss-mdns` + Avahi no container, isso funciona.
- Por isso o resultado é frágil: não há re-resolução (se o app mudar de IP, o proxy não acompanha até um reload), e se o nome não existir no momento do start o proxy inteiro não sobe.

**Conclusão:** para o proxy, o DNS unicast com DDNS (Fases 1–2) é a ferramenta certa. O mDNS serve para descoberta na borda (clientes e aparelhos); um backend de proxy depende de re-resolução e não deveria impedir a subida.

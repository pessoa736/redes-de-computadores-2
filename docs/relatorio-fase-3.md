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
- **Outro dispositivo da LAN:** não testado. Exigiria Avahi com `network_mode: host` ou um refletor (`enable-reflector`).
- **Proxy com `.local`:** fora do escopo desta fase (o roadmap pede estudar só depois).

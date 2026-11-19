# Topologia da Fase 0

## Diagrama lógico

```text
                                     rede Docker bridge
                                  172.20.0.0/16

 host                                                                              lab-client
   |                                                                              (perfil test)
   |                                                                                  |
   |--- localhost:8080 ----------------------+                                       |
   |--- localhost:8081 ----------+           |                                       |
   |--- localhost:8082 ------+   |           |                                       |
                             |   |           |                                       |
                             v   |           v                                       v
                          app1   |      proxy-rev <----------------------------- curl/dig
                       :90/8081  |           :90
                       DHCP IP   |          /app1/ ----> app1:90
                       dinâmico  |          /app2/ ----> app2:90
                             |   |          /aleatorio/ -> upstream app1 + app2
                             |   |
                             |   +------ app2
                             |          :90/8082
                             |          DHCP IP dinâmico
                             |
                             +---------- dnsmasq/ns1
                                        172.20.0.100
                                        DHCP: 172.20.0.110–150
                                        DNS: UDP/TCP 53

                                        bind9/ns2
                                        172.20.0.101
                                        DNS: UDP/TCP 53
                                        secundário da zona do dnsmasq
```

Os aplicativos entram na bridge com um endereço atribuído pelo Docker e executam `dhclient` em `eth0`. O teste de DHCP procura especificamente o endereço dentro do pool do dnsmasq, em vez de confundir o endereço inicial do Docker com o lease estudado.

## Serviços, nomes e portas

| Serviço | Hostname/nome DNS | Endereço | Porta interna | Porta no host |
| --- | --- | --- | --- | --- |
| dnsmasq | `ns1.DomainExpansion.com` | fixo: `172.20.0.100` | 53 UDP/TCP | não publicada |
| BIND9 | `ns2.DomainExpansion.com` | fixo: `172.20.0.101` | 53 UDP/TCP | não publicada |
| proxy | `proxy-reverso-super-fodastico` | atribuído pelo Docker | 90 TCP | `8080` |
| app1 | `app-super-fodastico-1.DomainExpansion.com` | Docker + lease no pool `172.20.0.110–150` | 90 TCP | `8081` |
| app2 | `app-super-fodastico-2.DomainExpansion.com` | Docker + lease no pool `172.20.0.110–150` | 90 TCP | `8082` |
| lab-client | serviço Compose `lab-client` | atribuído pelo Docker | nenhuma publicada | nenhuma |

O domínio usado nos testes da Fase 0 é `DomainExpansion.com`. Os endereços DHCP reais não são fixados neste documento: cada execução de `./scripts/lab.sh test` grava os valores observados em `state/test-results/dhcp.env` e no relatório correspondente.

## Fluxos testados

1. **DHCP:** `dhclient` nos apps → dnsmasq → lease no pool configurado.
2. **DNS dinâmico por hook:** lease → `dnsmasq/order.sh` → `state/dnsmasq/dinamic-hosts` → SIGHUP no dnsmasq.
3. **Resolução:** lab-client → `dig @172.20.0.100` → comparação com o endereço encontrado dentro de cada app.
4. **Proxy reverso:** lab-client → `proxy-rev:90/app1/` e `/app2/`.
5. **Balanceamento:** lab-client → `proxy-rev:90/aleatorio/` → amostra de 20 requisições por padrão.

## Limites desta fase

A Fase 0 não declara o BIND9 corrigido e não testa DDNS por RFC 2136 nem mDNS. O objetivo é criar uma base capaz de revelar o estado atual desses experimentos sem misturar suas falhas.

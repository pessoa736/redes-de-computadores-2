# Conteúdo didático, prática e dissertações

## Como a disciplina funciona

O relato do Davi descreve duas atividades complementares:

1. **Prática de laboratório:** desafios criados pelo professor durante a aula, adaptados a cada aluno e sem um enunciado fixo. O caminho percorrido precisa ser registrado pelos próprios alunos.
2. **Dissertações semanais:** estudo de um tópico da bibliografia, conectado ao que foi feito no laboratório, com desenvolvimento em nível superior.

A bibliografia é importante para a parte conceitual e argumentativa, mas não substitui o roadmap prático nem define a ordem dos desafios improvisados.

## Prioridade prática da segunda unidade

Esta é a segunda de três unidades. A sequência relatada é:

1. **DDNS com dnsmasq:** automatizar o registro de nomes a partir dos clientes DHCP, sem mapeamento manual por cliente.
2. **Segundo DNS com BIND9:** demonstrar a implementação com outra ferramenta, incluindo DHCP ou outro desafio extra quando couber.
3. **mDNS:** estudar descoberta multicast de serviços.

Antes desses desafios, o laboratório já passou por um resolver com CoreDNS/Corefile e depois migrou o resolver para o dnsmasq ao integrar DHCP.

A conclusão anterior de que BIND9, DDNS e mDNS seriam apenas uma trilha complementar estava incorreta e foi substituída por esta prioridade.

## DDNS no sentido usado pelo laboratório

DDNS significa Dynamic DNS/DNS dinâmico no sentido funcional: o servidor deve registrar nomes automaticamente a partir dos clientes DHCP.

- DHCP distribui IPs automaticamente.
- DDNS automatiza o mapeamento de nomes/domínios correspondentes.
- Não deve ser necessário editar manualmente uma entrada para cada cliente.

RFC 2136/DNS UPDATE é um protocolo específico para atualizações dinâmicas, mas não é uma exigência do desafio. A Fase 1 comprovou o objetivo com a integração nativa DHCP → DNS do dnsmasq. O experimento anterior por hook e `addn-hosts` foi preservado como histórico: ele duplicava os registros que o dnsmasq já criava. Detalhes em `docs/relatorio-fase-1.md`.

## Formato das dissertações semanais

Cada semana é necessária uma dissertação sobre um tópico da bibliografia:

- normalmente, no mínimo duas páginas;
- nível superior, não apenas resumo superficial;
- relação explícita entre conceito e prática de laboratório;
- texto manuscrito em papel/canjeta ou tablet;
- digitalização em PDF para entrega.

Os relatórios deste repositório podem fornecer evidências, diagramas, comandos e observações para a parte prática da dissertação. A bibliografia fornece fundamentos, comparações e vocabulário para a parte conceitual.

## Mapa da bibliografia para as dissertações

| Tópico | Ideias centrais | Ligação possível com o laboratório |
| --- | --- | --- |
| 1.1 — CDN | origem, edge/POP, cache, proximidade, disponibilidade e redução de tráfego na origem | Explicar o papel do proxy como origem intermediária e distinguir balanceamento de cache; se houver experimento futuro, medir HIT/MISS |
| 1.2 — TLS | certificados, PKI, CA, handshake, TLS 1.2/1.3 e ACME | Comparar o HTTP atual do laboratório com um fluxo HTTPS e discutir validação de domínio |
| 2.1 — Proxy reverso e balanceamento | intermediação, round-robin, least-connected, persistência, pesos e health checks | Relacionar diretamente ao proxy Nginx, às amostras 10/10 e à re-resolução dos backends |
| 2.2 — Mensageria | pub/sub, produtores, consumidores, filas, exchanges e acknowledgments | Comparar comunicação síncrona HTTP com entrega assíncrona por broker |
| 3.1 — RIP, OSPF e IS-IS | roteamento interno, adjacências, custo e convergência | Relacionar endereçamento e caminhos da rede de laboratório a protocolos IGP |
| 3.2 — BGP | sistemas autônomos, anúncio de prefixos, políticas e peering | Conectar DNS, disponibilidade e seleção de caminhos entre redes |

Essas conexões são possibilidades de estudo, não novas exigências para implementar todos os tópicos imediatamente.

## Referências estruturantes

### CDN

- https://www.cloudflare.com/learning/cdn/what-is-a-cdn/
- https://aws.amazon.com/what-is/cdn/
- https://www.fastly.com/learning/cdn/what-is-a-cdn
- https://www.akamai.com/glossary/what-is-a-cdn
- https://fly.io/blog/the-5-hour-content-delivery-network/

### TLS e ACME

- https://www.cloudflare.com/learning/ssl/what-is-ssl/
- https://cheatsheetseries.owasp.org/cheatsheets/Transport_Layer_Security_Cheat_Sheet.html
- https://letsencrypt.org/how-it-works/
- https://letsencrypt.org/docs/challenge-types/

### Proxy reverso e balanceamento

- https://www.cloudflare.com/learning/cdn/glossary/reverse-proxy/
- https://nginx.org/en/docs/http/load_balancing.html
- https://aosabook.org/en/v2/nginx.html

### Mensageria

- https://aws.amazon.com/what-is/pub-sub-messaging/
- https://www.rabbitmq.com/tutorials/amqp-concepts
- https://kafka.apache.org/documentation/#introduction
- https://www.hivemq.com/mqtt/

### Roteamento

- https://www.juniper.net/documentation/us/en/software/junos/rip/topics/topic-map/rip-and-ripng-overview.html
- https://www.juniper.net/documentation/us/en/software/junos/ospf/topics/topic-map/ospf-overview.html
- https://www.juniper.net/documentation/us/en/software/junos/is-is/topics/concept/is-is-routing-overview.html
- https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-overview.html

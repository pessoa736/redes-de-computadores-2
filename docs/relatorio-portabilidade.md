# Portabilidade — rodar o lab nas máquinas do laboratório (lab3-4)

## Pergunta e resultado

**Pergunta:** o laboratório, desenvolvido num Arch Linux, sobe e passa em todos os testes numa máquina Ubuntu do laboratório da ECT (lab3-4: Ryzen 7 5700G, 16 GB de RAM)?

**Resultado:** sim, numa **simulação fiel** de um Ubuntu limpo. Todas as 7 baterias passaram, assim como `reset` e `doctor`. A simulação também revelou e corrigiu quatro problemas de portabilidade. A máquina física do lab3-4 **não** foi testada: isso continua pendente e leva um único comando (`./scripts/lab.sh doctor`).

Data: 2026-11-26.

## Como foi simulado

Um container privilegiado `ubuntu:24.04` com Docker dentro (*Docker-in-Docker*), configurado para reproduzir o que muda de verdade numa máquina do laboratório:

| Aspecto | Desenvolvimento (Arch) | Simulação do lab3-4 |
| --- | --- | --- |
| Sistema | Arch Linux | Ubuntu 24.04.5 LTS |
| Docker | 29.10.1 | **29.1.3 (`docker.io` do Ubuntu)** |
| Compose | 5.8.0 | **2.40.3 (`docker-compose-v2` do Ubuntu)** |
| Python | 3.14 | 3.12.3 |
| Usuário | davi, uid 1000 | **aluno, uid 1001**, no grupo `docker`, sem root |
| Ferramentas no host | curl, column... | **sem curl e sem column** |
| Pasta do clone | `redes-de-computadores-2` | **`rc2`** (nome diferente) |
| Imagens | já em cache | **baixadas do zero** |

O kernel é o do host (7.3.6): a simulação não reproduz um kernel Ubuntu diferente. CPU e RAM também são as do host (Ryzen de 12 threads, 32 GB). O lab usa menos de 1 GB de RAM, então os 16 GB do lab3-4 sobram.

## Resultado na simulação

| Etapa | Saída | Tempo |
| --- | --- | --- |
| `lab.sh doctor` | PRONTO | — |
| `lab.sh up` (imagens do zero) | 0 | 53 s |
| `test` (Fase 0) | 0 | 30 s |
| `test-ddns` | 0 | 242 s |
| `test-status` | 0 | 50 s |
| `test-bind9` | 0 | 30 s |
| `test-mdns` | 0 | 47 s |
| `test-mdns-proxy` | 0 | 33 s |
| `test-falhas` (83 verificações) | 0 | 319 s |
| `lab.sh reset` como usuário comum | 0 | — |
| `lab.sh status` final | 5 serviços READY | — |

## Problemas encontrados e corrigidos

1. **`curl` exigido no host.** O projeto original evitava isso de propósito, mas `test-mdns` e `test-falhas` (escritos nesta unidade) usavam `curl localhost:...`. Uma instalação Ubuntu pode vir sem `curl`, e numa máquina do laboratório o aluno não costuma ter `sudo` para instalar. Agora usam `python3`, que já era requisito. O `column` (pacote `bsdextrautils`) também saiu.
2. **Nome do projeto dependia da pasta.** Clonado como `rc2`, os containers viravam `rc2-app1-1` e as redes `rc2_*`. Os testes funcionavam, mas sobras de clones diferentes não eram reconhecidas como do próprio lab. Agora o `docker-compose.yml` fixa `name: redes-de-computadores-2`.
3. **Rede `lan-simulada` sobrava após `lab.sh down`.** O `down` só incluía o profile `test`. Uma rede sobrando com `172.31.251.0/24` faz o próximo `test-mdns` falhar com *Pool overlaps*. O `down` e o `reset` agora incluem o profile `lan-sim`.
4. **Sem verificação prévia.** Novo `./scripts/lab.sh doctor` (`scripts/doctor.py`, só a biblioteca padrão). Ele confere sistema, Python, Docker acessível (e explica o grupo `docker`), Compose v2, disco, imagens, portas 8080–8082 e colisão das sub-redes do lab com as rotas do host. Foi ele que detectou o problema 3.

## O que o `doctor` não consegue garantir

- **Rede física da UFRN:** se a rede do laboratório usar algo dentro de `172.20.0.0/16`, o `doctor` acusa FALHA. Nesse caso o Docker roubaria a rota e a máquina perderia acesso a essa parte da rede. O endereçamento do lab é fixo em vários arquivos, e mudá-lo seria uma alteração grande.
- **Internet:** o primeiro `up` baixa imagens do Docker Hub e roda `apt-get` nos builds. Proxy ou firewall da UFRN podem bloquear. Para isso, o `doctor` só avisa que as imagens não estão presentes.
- **Permissão:** sem `sudo` e fora do grupo `docker`, nada roda. É uma decisão da administração das máquinas, não do projeto.
- **Avahi do host:** o Ubuntu desktop costuma vir com `avahi-daemon` ativo, que também enxerga a rede do lab. Os testes procuram nomes específicos, então isso não interfere (raciocínio, não testado com um Avahi de host).

## Roteiro no lab3-4

```sh
git clone https://github.com/pessoa736/redes-de-computadores-2.git
cd redes-de-computadores-2
./scripts/lab.sh doctor     # tudo OK? segue
./scripts/lab.sh up
./scripts/lab.sh test
```

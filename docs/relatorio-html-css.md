# Relatório — organização de HTML e CSS

## Escopo

Os HTML e CSS dos dois apps e do proxy foram reorganizados sem implementar o painel dinâmico de status previsto no roadmap. Os endpoints `/status` e `/details` foram adicionados à navegação, mas os dados ainda são apresentados em JSON.

## Estrutura adotada

- `shared/static/styles.css`: tokens, layout, cartões, tabelas responsivas, foco visível e suporte a `prefers-reduced-motion`.
- `app1/static/index.html` e `app2/static/index.html`: HTML semântico, idioma `pt-BR`, seções e tabelas acessíveis.
- `rev-proxy/static/index.html`: navegação por links reais, cartões dos apps e informações SSI organizadas.
- `app1/static/styles.css`, `app2/static/styles.css` e `rev-proxy/static/style.scss`: somente imports de compatibilidade, sem duplicação das regras.
- `rev-proxy/static/hatkid-dance.gif`: nome curto de asset, sem espaços e texto longo.
- `app*/static/shared/.gitkeep` e `rev-proxy/static/shared/.gitkeep`: mountpoints para o CSS compartilhado.

O Compose monta `shared/static` como `/var/www/html/shared` nos três serviços. O CSS existe em um único diretório versionado.

## Correções relevantes

- Referências inconsistentes de `style.css`, `styles.css` e `style.scss` foram substituídas por `./shared/styles.css` nos documentos.
- Tags personalizadas como `header-box`, `timeline`, `info-do-balacobaco`, `grid`, `item` e `button2` foram substituídas por elementos semânticos.
- Estilos inline e `onclick` foram removidos; a navegação usa `<a href>`.
- Tabelas deixaram atributos `border`/`cellpadding` e passaram a usar `<th scope="row">`, `<caption>` e um wrapper responsivo.
- O texto foi organizado em português, com títulos e descrições coerentes.
- O GIF ganhou `alt`, nome curto e carregamento lazy.
- O CSS deixou de depender do Google Fonts e de `transition: all`.

## Problema de proxy encontrado no navegador

A validação inicial mostrou que `/app1/shared/styles.css` retornava HTML em vez de CSS. O `proxy_pass` com variável encaminhava o prefixo `/app1/` ao backend, fazendo assets e `/app1/status` caírem no `index.html`.

As rotas `/app1/` e `/app2/` passaram a capturar o restante do caminho e removê-lo explicitamente antes do encaminhamento.

Depois da correção:

- os dois CSS respondem como `text/css` nos acessos diretos e pelo proxy;
- `/app1/status` e `/app2/status` retornam o JSON do app correto;
- o navegador carrega 40 regras compartilhadas e aplica o fundo `rgb(9, 11, 16)` nas duas rotas;
- a GIF carrega corretamente no proxy.

## Testes adicionados

`tests/test-static.sh` verifica:

- doctype, idioma e identidade de cada app;
- ausência de tags antigas, estilos inline e `onclick`;
- referência ao CSS compartilhado e existência dos assets;
- processamento de SSI pelo Nginx;
- MIME do CSS e da GIF;
- compatibilidade dos endereços antigos de CSS;
- CSS pelos caminhos `/app1/shared/styles.css` e `/app2/shared/styles.css`.

O teste foi incorporado à bateria `./scripts/lab.sh test`.

## Evidências finais

- `fase-0-20261120T043203Z.txt`: reset limpo e seis grupos PASS, incluindo HTML/CSS.
- `status-20261120T043212Z.txt`: dois grupos PASS, incluindo JSON pelos caminhos do proxy e transição real de falha/recuperação.
- Balanceamento preservado: 10 respostas de cada app em 20 requisições, sem falhas.
- Sintaxe: 27 scripts shell e 3 scripts Python.

## Limite desta etapa

Os painéis dinâmicos em HTML continuam pendentes no roadmap. Esta entrega organiza documentos, estilos, navegação e compatibilidade; não marca como concluída a apresentação dinâmica dos dados de status em HTML.

## Painel dinâmico de status (adicionado depois)

- `shared/static/status-panel.js` consome `/status` e `/details` (no proxy, também `/app1/*` e `/app2/*`) a cada 5 s, sem estado fixo no HTML; os dados são inseridos com `textContent`.
- Proxy: `GLOBAL`, `CORE`, cartões de app1, app2, dnsmasq e BIND9, e tabela de rotas/upstreams com timestamp e última falha. Apps: estado próprio, IP Docker, IP DHCP, FQDN, DNS e validade do lease.
- Sem JavaScript, permanecem os links diretos para `/status` e `/details`.
- Verificado no Chromium headless: com `app2` parado o cartão mostra `DOWN` ("sem resposta JSON (HTTP 502)"), `CORE` fica `DEGRADED` e `GLOBAL` `DOWN`; após `start`, volta para `READY`.
- Limitação: o painel mede a partir do navegador; se o próprio proxy cair, a página também deixa de ser servida.

#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
export ROOT

printf '%s\n' '--- estrutura dos HTML e referências de estilo ---'
python3 - <<'PY'
import os
import re
from html.parser import HTMLParser
from pathlib import Path

root = Path(os.environ['ROOT'])
expected = {
    root / 'app1/static/index.html': '<h1>app1</h1>',
    root / 'app2/static/index.html': '<h1>app2</h1>',
    root / 'rev-proxy/static/index.html': '<h1>Proxy Admin</h1>',
}
forbidden = re.compile(
    r'<(?:header-box|header-texture|timeline|info-do-balacobaco|grid|item|button2|center)\b'
    r'|\sstyle=|\sonclick=', re.IGNORECASE)

class Inspector(HTMLParser):
    def __init__(self):
        super().__init__()
        self.styles = []
        self.images = []

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == 'link' and attrs.get('rel') == 'stylesheet':
            self.styles.append(attrs.get('href'))
        if tag == 'img':
            self.images.append(attrs)

for path, marker in expected.items():
    text = path.read_text()
    assert text.lower().startswith('<!doctype html>'), path
    assert '<html lang="pt-BR">' in text, path
    assert marker in text, (path, marker)
    assert not forbidden.search(text), f'marcação antiga em {path}'
    parser = Inspector()
    parser.feed(text)
    assert parser.styles == ['./shared/styles.css'], (path, parser.styles)
    for image in parser.images:
        assert image.get('alt'), f'imagem sem alt em {path}'
        assert (path.parent / image['src'].removeprefix('./')).is_file(), image['src']
    print(f'OK: {path.relative_to(root)} usa HTML semântico e CSS compartilhado.')

css = (root / 'shared/static/styles.css').read_text()
assert '--background:' in css
assert '@media (prefers-reduced-motion: reduce)' in css
assert 'transition: all' not in css
print('OK: CSS compartilhado contém tokens, responsividade e reduced motion.')
PY

printf '%s\n' '--- HTML, CSS e imagem servidos pelo Nginx ---'
python3 - <<'PY'
import time
import urllib.request


def fetch(url, timeout=10):
    for attempt in range(20):
        try:
            with urllib.request.urlopen(url, timeout=timeout) as response:
                return response.read(), response.headers.get_content_type()
        except Exception:
            if attempt == 19:
                raise
            time.sleep(1)


cases = [
    ('http://localhost:8081/', '<h1>app1</h1>'),
    ('http://localhost:8082/', '<h1>app2</h1>'),
    ('http://localhost:8080/', '<h1>Proxy Admin</h1>'),
]
for url, marker in cases:
    payload, _ = fetch(url)
    body = payload.decode()
    assert marker in body, url
    assert '<!--#' not in body, f'SSI não processado em {url}'
    print(f'OK: {url} preserva identidade e processa SSI.')

for url in (
    'http://localhost:8080/shared/styles.css',
    'http://localhost:8081/shared/styles.css',
    'http://localhost:8082/shared/styles.css',
    'http://localhost:8080/app1/shared/styles.css',
    'http://localhost:8080/app2/shared/styles.css',
):
    payload, content_type = fetch(url)
    body = payload.decode()
    assert '--background:' in body, url
    assert content_type == 'text/css', (url, content_type)
    print(f'OK: {url} retorna o CSS compartilhado como text/css.')

for port in (8081, 8082):
    body, _ = fetch(f'http://localhost:{port}/styles.css')
    assert b'/shared/styles.css' in body
    print(f'OK: porta {port} mantém compatibilidade do endereço styles.css.')

payload, content_type = fetch('http://localhost:8080/hatkid-dance.gif')
assert payload.startswith(b'GIF8'), payload[:6]
assert content_type == 'image/gif', content_type
print('OK: GIF organizado responde como image/gif.')

for url in (
    'http://localhost:8080/shared/status-panel.js',
    'http://localhost:8081/shared/status-panel.js',
    'http://localhost:8082/shared/status-panel.js',
    'http://localhost:8080/app1/shared/status-panel.js',
    'http://localhost:8080/app2/shared/status-panel.js',
):
    payload, content_type = fetch(url)
    assert b'data-status-panel' in payload, url
    assert content_type in ('application/javascript', 'text/javascript'), (url, content_type)
    print(f'OK: {url} entrega o painel de status.')

for url in ('http://localhost:8080/', 'http://localhost:8081/', 'http://localhost:8082/'):
    body, _ = fetch(url)
    text = body.decode()
    assert 'data-status-panel' in text and 'status-panel.js' in text, url
    assert 'href="./status"' in text and 'href="./details"' in text, f'fallback sem JS ausente em {url}'
    print(f'OK: {url} inclui o painel e mantém links /status e /details sem JavaScript.')
PY

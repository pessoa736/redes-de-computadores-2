/* Painel de status: consome /status e /details já existentes; não guarda estado fixo. */
(function () {
    "use strict";

    var REFRESH_MS = 5000;
    var TIMEOUT_MS = 8000;
    var SEVERITY = { READY: 0, STARTING: 1, UNKNOWN: 2, DEGRADED: 3, DOWN: 4 };
    var LABEL = {
        READY: "Pronto", STARTING: "Iniciando", UNKNOWN: "Desconhecido",
        DEGRADED: "Degradado", DOWN: "Fora do ar"
    };

    function el(tag, className, text) {
        var node = document.createElement(tag);
        if (className) node.className = className;
        if (text !== undefined && text !== null) node.textContent = text;
        return node;
    }

    function normalize(state) {
        return SEVERITY.hasOwnProperty(state) ? state : "UNKNOWN";
    }

    function worst(states) {
        return states.reduce(function (acc, state) {
            state = normalize(state);
            return SEVERITY[state] > SEVERITY[acc] ? state : acc;
        }, "READY");
    }

    function badge(state) {
        state = normalize(state);
        var node = el("span", "badge badge-" + state.toLowerCase());
        node.appendChild(el("span", "badge-dot"));
        node.appendChild(document.createTextNode(state));
        node.title = LABEL[state];
        return node;
    }

    async function getJSON(url) {
        var controller = new AbortController();
        var timer = setTimeout(function () { controller.abort(); }, TIMEOUT_MS);
        try {
            var response = await fetch(url, { cache: "no-store", signal: controller.signal });
            var type = response.headers.get("content-type") || "";
            if (type.indexOf("json") === -1) {
                // Ex.: 502 do proxy com página HTML quando o backend está parado.
                throw new Error("sem resposta JSON (HTTP " + response.status + ")");
            }
            return { ok: true, data: await response.json() };
        } catch (error) {
            // Endpoint inacessível também é uma medição: o serviço não respondeu.
            return {
                ok: false,
                data: {
                    state: "DOWN",
                    checked_at: new Date().toISOString(),
                    error: error.name === "AbortError" ? "tempo esgotado" : String(error.message || error)
                }
            };
        } finally {
            clearTimeout(timer);
        }
    }

    function rows(pairs) {
        var list = el("dl", "kv");
        pairs.forEach(function (pair) {
            if (pair[1] === undefined || pair[1] === null || pair[1] === "") return;
            list.appendChild(el("dt", null, pair[0]));
            list.appendChild(el("dd", null, Array.isArray(pair[1]) ? pair[1].join(", ") : String(pair[1])));
        });
        return list;
    }

    function formatTime(iso) {
        if (!iso) return "—";
        var date = new Date(iso);
        return isNaN(date) ? String(iso) : date.toLocaleTimeString("pt-BR");
    }

    // O dhclient grava "<dia-da-semana> AAAA/MM/DD hh:mm:ss"; o prefixo numérico é ruído.
    function leaseTime(value) {
        return value ? String(value).replace(/^\d\s+/, "") + " UTC" : value;
    }

    function card(title, data, body) {
        var node = el("article", "status-card state-" + normalize(data.state).toLowerCase());
        var head = el("header", "status-card-head");
        head.appendChild(el("h3", null, title));
        head.appendChild(badge(data.state));
        node.appendChild(head);
        if (body) node.appendChild(body);
        if (data.error) node.appendChild(el("p", "status-error", "Erro: " + data.error));
        return node;
    }

    function lastFailure(data) {
        var failure = data && data.last_failure;
        if (!failure) return null;
        return failure.check + " — " + failure.error + " (" + formatTime(failure.checked_at) + ")";
    }

    function appCard(name, status, details) {
        var d = (details && details.details) || {};
        var lease = d.lease || {};
        var checks = (status && status.checks) || {};
        var body = rows([
            ["FQDN", d.fqdn],
            ["IP Docker", d.docker_ips],
            ["IP DHCP", d.dhcp_ips],
            ["DNS (A)", checks.dns && checks.dns.answers],
            ["Lease expira", leaseTime(lease.expire)],
            ["Renovação", leaseTime(lease.renew)],
            ["HTTP", checks.nginx && checks.nginx.state],
            ["Medido às", formatTime(status && status.checked_at)],
            ["Última falha", lastFailure(status)]
        ]);
        return card(name, status, body);
    }

    function dnsmasqCard(info) {
        var leases = (info.active_leases || []).map(function (lease) {
            return lease.hostname + " → " + lease.ip;
        });
        var records = (info.records || []).map(function (record) {
            return record.name + " → " + (record.answers || []).join(", ");
        });
        return card("dnsmasq", info, rows([
            ["Servidor", info.server],
            ["Pool DHCP", info.pool],
            ["Leases ativos", info.lease_count],
            ["Leases", leases],
            ["Registros", records]
        ]));
    }

    function bindCard(info) {
        var soa = info.soa || {};
        var records = (info.records || []).map(function (item) {
            return item.name + " → " + ((item.answers && item.answers.length) ? item.answers.join(", ") : "sem resposta");
        });
        return card("BIND9", info, rows([
            ["Servidor", info.server],
            ["Papel", info.role],
            ["Serial ns2 / ns1", (info.serial_ns2 || "?") + " / " + (info.serial_ns1 || "?")],
            ["Registros", records.length ? records : "sem resposta"],
            ["Erro", info.error || soa.error]
        ]));
    }

    function routeTable(upstreams) {
        var wrapper = el("div", "table-wrapper");
        var table = el("table");
        table.appendChild(el("caption", "sr-only", "Rotas e upstreams do proxy"));
        var head = el("tr");
        ["Rota", "Hostname", "DNS", "Backend / rota", "Estado"].forEach(function (label) {
            var th = el("th", null, label);
            th.scope = "col";
            head.appendChild(th);
        });
        var thead = el("thead");
        thead.appendChild(head);
        table.appendChild(thead);
        var tbody = el("tbody");
        Object.keys(upstreams).forEach(function (name) {
            var up = upstreams[name];
            var tr = el("tr");
            var th = el("th", null, "/" + name + "/");
            th.scope = "row";
            tr.appendChild(th);
            tr.appendChild(el("td", null, up.hostname));
            tr.appendChild(el("td", null, ((up.dns && up.dns.answers) || []).join(", ") || "sem resposta"));
            tr.appendChild(el("td", null, (up.backend && up.backend.state) + " / " +
                (up.proxy_route && up.proxy_route.state)));
            var cell = el("td");
            cell.appendChild(badge(up.state));
            tr.appendChild(cell);
            tbody.appendChild(tr);
        });
        table.appendChild(tbody);
        wrapper.appendChild(table);
        return wrapper;
    }

    function summary(label, state, hint) {
        var node = el("div", "summary state-" + normalize(state).toLowerCase());
        node.appendChild(el("span", "summary-label", label));
        node.appendChild(badge(state));
        node.appendChild(el("span", "summary-hint", hint));
        return node;
    }

    function setBusy(root, busy) {
        root.setAttribute("aria-busy", busy ? "true" : "false");
    }

    async function renderApp(root, content) {
        var status = await getJSON(root.dataset.statusUrl);
        var details = await getJSON(root.dataset.detailsUrl);
        var data = status.data;
        var grid = el("div", "summary-grid");
        grid.appendChild(summary("ESTADO", data.state, "medido em " + formatTime(data.checked_at)));
        var cards = el("div", "status-grid");
        cards.appendChild(appCard(root.dataset.name || data.service || "app", data, details.data));
        content.replaceChildren(grid, cards);
    }

    async function renderProxy(root, content) {
        var results = await Promise.all([
            getJSON(root.dataset.statusUrl),
            getJSON(root.dataset.detailsUrl),
            getJSON("/app1/status"),
            getJSON("/app1/details"),
            getJSON("/app2/status"),
            getJSON("/app2/details")
        ]);
        var proxyStatus = results[0].data;
        var proxyDetails = results[1].data;
        var infra = (proxyDetails.details && proxyDetails.details.infrastructure) ||
            proxyStatus.infrastructure || {};
        var upstreams = (proxyDetails.details && proxyDetails.details.upstreams) || {};
        var dnsmasq = infra.dnsmasq || { state: "UNKNOWN" };
        var bind9 = infra.bind9 || { state: "UNKNOWN" };

        // CORE: o que a demonstração principal precisa (proxy e DNS/DHCP).
        // GLOBAL: pior estado de tudo; o BIND9 é redundância do DNS e, se
        // cair, rebaixa o global no máximo para DEGRADED (o ns1 segue servindo).
        var core = worst([proxyStatus.state, dnsmasq.state]);
        var bindForGlobal = bind9.state === "DOWN" ? "DEGRADED" : bind9.state;
        var global = worst([core, results[2].data.state, results[4].data.state, bindForGlobal]);

        var grid = el("div", "summary-grid");
        grid.appendChild(summary("GLOBAL", global, "pior estado entre todos os componentes"));
        grid.appendChild(summary("CORE", core, "proxy + dnsmasq"));

        var cards = el("div", "status-grid");
        cards.appendChild(appCard("app1", results[2].data, results[3].data));
        cards.appendChild(appCard("app2", results[4].data, results[5].data));
        cards.appendChild(dnsmasqCard(dnsmasq));
        cards.appendChild(bindCard(bind9));

        var routes = el("div", "status-routes");
        routes.appendChild(el("h3", null, "Rotas e upstreams"));
        routes.appendChild(routeTable(upstreams));
        var failure = lastFailure(proxyStatus);
        routes.appendChild(el("p", "muted", "Medido às " + formatTime(proxyStatus.checked_at) +
            (failure ? " · Última falha: " + failure : " · Nenhuma falha registrada")));

        content.replaceChildren(grid, cards, routes);
    }

    async function refresh(root, content) {
        setBusy(root, true);
        try {
            await (root.dataset.role === "proxy" ? renderProxy : renderApp)(root, content);
        } catch (error) {
            content.replaceChildren(el("p", "status-error", "Não foi possível montar o painel: " + error.message));
        }
        setBusy(root, false);
    }

    function start(root) {
        var content = root.querySelector(".status-content");
        if (!content) return;
        var fallback = root.querySelector(".status-fallback");
        if (fallback) fallback.hidden = true;
        content.hidden = false;
        var running = false;
        function tick() {
            if (running || document.hidden) return;
            running = true;
            refresh(root, content).finally(function () { running = false; });
        }
        tick();
        setInterval(tick, REFRESH_MS);
        document.addEventListener("visibilitychange", tick);
    }

    document.querySelectorAll("[data-status-panel]").forEach(start);
})();

'use strict';
'require view';
'require rpc';
'require poll';
'require ui';
'require dom';

// SPDX-License-Identifier: EUPL-1.2
// Services → Pi-hole → Overview: what Pi-hole is doing, blocking controls,
// today's numbers, allowing or blocking a domain (checked first), today's
// activity, recent blocks, devices and DNS answers, and the service.
// All data comes from the rpcd backend /usr/libexec/rpcd/luci.pihole.

const callStatus = rpc.declare({ object: 'luci.pihole', method: 'status' });
const callInsights = rpc.declare({ object: 'luci.pihole', method: 'insights' });
const callCheck = rpc.declare({ object: 'luci.pihole', method: 'check', params: [ 'domain' ] });
const callBlocking = rpc.declare({ object: 'luci.pihole', method: 'blocking', params: [ 'enable', 'seconds' ] });
const callRestart = rpc.declare({ object: 'luci.pihole', method: 'restart' });
const callGravity = rpc.declare({ object: 'luci.pihole', method: 'gravity' });
const callDomain = rpc.declare({ object: 'luci.pihole', method: 'domain', params: [ 'domain', 'list' ] });
const callPower = rpc.declare({ object: 'luci.pihole', method: 'power', params: [ 'on' ] });

const PAUSE_CHOICES = [
	[ '30', _('30 seconds') ],
	[ '300', _('5 minutes') ],
	[ '900', _('15 minutes') ],
	[ '3600', _('1 hour') ],
	[ 'custom', _('Custom…') ],
	[ '0', _('Until I turn it back on') ]
];
const MAX_PAUSE_MINUTES = 1440;

const CSS = `
.ph-banner { display:flex; flex-wrap:wrap; gap:1em; align-items:center; justify-content:space-between;
	padding:1em 1.2em; margin-bottom:1em; border-radius:6px; border-left:6px solid; }
.ph-banner h3 { margin:0 0 .25em 0; padding:0; border:0; }
.ph-banner p { margin:0; }
.ph-ok { border-color:#2e9d4b; background:rgba(46,157,75,.12); }
.ph-warn { border-color:#d9a000; background:rgba(217,160,0,.15); }
.ph-bad { border-color:#d0342c; background:rgba(208,52,44,.12); }
.ph-off { border-color:#888; background:rgba(128,128,128,.14); }
.ph-cards { display:grid; grid-template-columns:repeat(auto-fit, minmax(160px, 1fr)); gap:.8em; margin-bottom:1em; }
.ph-card { padding:.8em 1em; border-radius:6px; border:1px solid rgba(128,128,128,.35); }
.ph-num { font-size:1.6em; font-weight:bold; line-height:1.3; }
.ph-label, .ph-muted { opacity:.75; font-size:.9em; }
.ph-row { display:flex; flex-wrap:wrap; gap:.5em; align-items:center; }
.ph-cols { display:flex; flex-wrap:wrap; gap:1.5em; }
.ph-cols > div { flex:1; min-width:280px; }
.ph-log { max-height:22em; overflow:auto; white-space:pre-wrap; font-size:.85em; }
.ph-hidden { display:none !important; }
.ph-tabs { display:flex; flex-wrap:wrap; gap:.3em; margin-bottom:.8em; border-bottom:1px solid rgba(128,128,128,.35); }
.ph-tab { padding:.4em .9em; cursor:pointer; border:0; background:none; color:inherit; border-bottom:3px solid transparent; }
.ph-tab.active { border-bottom-color:#2e9d4b; font-weight:bold; }
.ph-panel { min-height:16em; }
.ph-chart { width:100%; height:11em; display:block; }
.ph-axis { display:flex; justify-content:space-between; font-size:.8em; opacity:.7; }
.ph-key { display:inline-block; width:.8em; height:.8em; border-radius:2px; margin:0 .3em 0 .8em; vertical-align:middle; }
.ph-bar { height:1.1em; border-radius:3px; background:rgba(128,128,128,.2); overflow:hidden; }
.ph-bar > div { height:100%; }
.ph-check li { margin:.3em 0; }
.ph-good { color:#2e9d4b; } .ph-alert { color:#c47f00; } .ph-stop { color:#d0342c; }
`;

function fmtNumber(n) {
	return (n != null) ? Number(n).toLocaleString() : '–';
}

function fmtDuration(s) {
	s = Math.max(0, Math.round(s));
	const h = Math.floor(s / 3600);
	const m = Math.floor(s / 60) % 60;
	const sec = String(s % 60).padStart(2, '0');
	return h ? h + ':' + String(m).padStart(2, '0') + ':' + sec : m + ':' + sec;
}

function notify(text, isError) {
	const msg = E('p', text);
	if (!isError && ui.addTimeLimitedNotification)
		ui.addTimeLimitedNotification(null, msg, 5000, 'info');
	else
		ui.addNotification(null, msg, isError ? 'danger' : 'info');
}

function result(res, okText) {
	if (res && res.ok)
		notify(okText);
	else
		notify((res && res.error) || _('The request failed'), true);
	return !!(res && res.ok);
}

function button(label, cls, handler) {
	return E('button', { 'class': 'cbi-button ' + cls, 'click': handler }, label);
}

// A dialog with Cancel and one confirming button; resolves to true or false
function confirmAction(title, text, okLabel, okClass) {
	return new Promise(resolve => {
		const close = answer => { ui.hideModal(); resolve(answer); };
		ui.showModal(title, [
			E('p', text),
			E('div', { 'class': 'right' }, [
				button(_('Cancel'), 'cbi-button-neutral', () => close(false)), ' ',
				button(okLabel, okClass, () => close(true))
			])
		]);
	});
}

// "https://Ads.Example.com:443/path" → "ads.example.com"
function cleanDomain(text) {
	return String(text || '').trim().toLowerCase()
		.replace(/^[a-z][a-z0-9+.-]*:\/\//, '')
		.replace(/[\/?#].*$/, '')
		.replace(/:\d+$/, '')
		.replace(/\.$/, '');
}

function show(node, visible) {
	node.classList.toggle('ph-hidden', !visible);
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	load() {
		return Promise.all([
			callStatus().catch(() => ({})),
			callInsights().catch(() => ({}))
		]);
	},

	/* ---- status banner and blocking control ---- */

	buildBanner() {
		this.bannerTitle = E('h3');
		this.bannerText = E('p');

		this.pauseSelect = E('select', { 'class': 'cbi-input-select', 'change': () => this.updatePauseInput() },
			PAUSE_CHOICES.map(([ v, label ]) => E('option', { 'value': v }, label)));
		this.pauseSelect.value = '300';
		this.pauseMinutes = E('input', {
			'class': 'cbi-input-text', 'type': 'number', 'min': 1, 'max': MAX_PAUSE_MINUTES,
			'placeholder': _('minutes'), 'style': 'width:7em'
		});
		this.pauseBox = E('div', { 'class': 'ph-row' }, [
			E('label', {}, _('Pause for')), this.pauseSelect, this.pauseMinutes,
			button(_('Pause blocking'), 'cbi-button-negative', ui.createHandlerFn(this, 'handlePause'))
		]);
		this.updatePauseInput();

		this.onButton = button(_('Turn blocking on'), 'cbi-button-positive', ui.createHandlerFn(this, 'handleBlockingOn'));
		this.powerOnButton = button(_('Turn Pi-hole on'), 'cbi-button-positive', ui.createHandlerFn(this, 'handlePower', true));
		this.recoverButton = button(_('Restart Pi-hole'), 'cbi-button-action', ui.createHandlerFn(this, 'handleRestart'));

		this.banner = E('div', { 'class': 'ph-banner' }, [
			E('div', {}, [ this.bannerTitle, this.bannerText ]),
			E('div', { 'class': 'ph-row' }, [ this.pauseBox, this.onButton, this.powerOnButton, this.recoverButton ])
		]);
		return this.banner;
	},

	updatePauseInput() {
		show(this.pauseMinutes, this.pauseSelect.value == 'custom');
	},

	// What Pi-hole is doing, in words, and the one control that fits
	updateBanner() {
		const st = this.st;
		let cls, title, text, control;
		const remaining = this.pauseEnds ? (this.pauseEnds - Date.now()) / 1000 : 0;

		if (!st.enabled) {
			cls = 'ph-off'; control = 'power';
			title = _('Pi-hole is off');
			text = _('The router answers DNS itself, so nothing is blocked.');
		}
		else if (st.failsafe_active) {
			cls = 'ph-bad'; control = 'recover';
			title = _('Pi-hole is not answering');
			text = _('The router answers DNS for now (nothing is blocked) and hands it back as soon as Pi-hole recovers.');
		}
		else if (!st.running) {
			cls = 'ph-bad'; control = 'recover';
			title = _('Pi-hole is not running');
			text = _('Restart it, or check the system log (Status → System Log) for "pihole".');
		}
		else if (st.blocking == 'enabled') {
			cls = 'ph-ok'; control = 'pause';
			title = _('Blocking is on');
			text = _('Ads and trackers are blocked for every device on your network.');
		}
		else if (st.blocking == 'disabled' && this.pauseEnds) {
			cls = 'ph-warn'; control = 'on';
			title = remaining > 0
				? _('Blocking is paused: back on in %s').format(fmtDuration(remaining))
				: _('Blocking is turning back on…');
			text = _('Nothing is blocked until then.');
		}
		else if (st.blocking == 'disabled') {
			cls = 'ph-warn'; control = 'on';
			title = _('Blocking is off');
			text = _('Nothing is blocked until you turn it back on.');
		}
		else {
			cls = 'ph-warn'; control = 'none';
			title = _('Pi-hole is starting');
			text = _('This takes a few seconds.');
		}

		this.banner.className = 'ph-banner ' + cls;
		this.bannerTitle.textContent = title;
		this.bannerText.textContent = text;
		show(this.pauseBox, control == 'pause');
		show(this.onButton, control == 'on');
		show(this.powerOnButton, control == 'power');
		show(this.recoverButton, control == 'recover');
	},

	/* ---- number cards ---- */

	renderCards() {
		const st = this.st;
		const up = st.enabled && st.running && st.queries != null;
		const card = (num, label, sub) => E('div', { 'class': 'ph-card' }, [
			E('div', { 'class': 'ph-num' }, num),
			E('div', { 'class': 'ph-label' }, label),
			sub ? E('div', { 'class': 'ph-muted' }, sub) : ''
		]);
		const mb = kb => Math.round((kb || 0) / 1024);

		return E('div', { 'class': 'ph-cards' }, [
			card(up ? fmtNumber(st.queries) : '–', _('DNS queries today')),
			card(up ? Number(st.percent_blocked || 0).toFixed(1) + ' %' : '–', _('Blocked today'),
				up ? _('%s queries').format(fmtNumber(st.blocked)) : null),
			card(st.domains != null ? fmtNumber(st.domains) : '–', _('Domains on blocklists')),
			card(st.mem_total_kb ? _('%d MB').format(mb(st.mem_available_kb)) : '–', _('Free memory'),
				st.mem_total_kb ? _('of %d MB').format(mb(st.mem_total_kb)) : null)
		]);
	},

	/* ---- allow / block a domain, blocklist update ---- */

	buildDomains() {
		this.domainInput = E('input', {
			'class': 'cbi-input-text', 'type': 'text', 'style': 'min-width:18em',
			'placeholder': 'ads.example.com'
		});
		this.gravityButton = button(_('Update blocklists now'), 'cbi-button-action', ui.createHandlerFn(this, 'handleGravity'));
		this.gravityRunning = E('span', { 'class': 'ph-muted' }, [
			_('An update is running.') + ' ',
			E('a', { 'href': '#', 'click': ev => { ev.preventDefault(); this.showGravity(); } }, _('Show progress'))
		]);

		return E('div', { 'class': 'cbi-section' }, [
			E('h3', _('Domains and blocklists')),
			E('div', { 'class': 'ph-row' }, [
				this.domainInput,
				button(_('Allow'), 'cbi-button-positive', ui.createHandlerFn(this, 'handleDomain', 'allow')),
				button(_('Block'), 'cbi-button-negative', ui.createHandlerFn(this, 'handleDomain', 'deny'))
			]),
			E('p', { 'class': 'ph-muted' },
				_('One exact domain, e.g. ads.example.com. Allowed domains are never blocked; manage both lists in the Pi-hole dashboard.')),
			E('div', { 'class': 'ph-row', 'style': 'margin-top:1em' }, [ this.gravityButton, this.gravityRunning ]),
			E('p', { 'class': 'ph-muted' }, _('Blocklists also update automatically every Sunday night.'))
		]);
	},

	/* ---- today: four views in the space of one ---- */

	buildInsights() {
		const views = [
			[ 'activity', _('Activity') ],
			[ 'recent', _('Recently blocked') ],
			[ 'devices', _('Devices') ],
			[ 'answers', _('How DNS was answered') ]
		];
		this.view = this.view || 'activity';
		this.tabButtons = {};
		this.panel = E('div', { 'class': 'ph-panel' });
		const tabs = E('div', { 'class': 'ph-tabs', 'role': 'tablist' }, views.map(([ id, label ]) => {
			this.tabButtons[id] = E('button', {
				'class': 'ph-tab', 'type': 'button', 'role': 'tab',
				'click': () => { this.view = id; this.renderInsights(); }
			}, label);
			return this.tabButtons[id];
		}));
		return E('div', { 'class': 'cbi-section' }, [ E('h3', _('Today')), tabs, this.panel ]);
	},

	renderInsights() {
		const ins = this.insights || {};
		for (const id in this.tabButtons)
			this.tabButtons[id].classList.toggle('active', id == this.view);
		const render = {
			activity: () => this.renderActivity(ins.history || []),
			recent: () => this.renderRecent(ins.recent || []),
			devices: () => this.renderDevices(ins.clients || [], ins.clients_blocked || []),
			answers: () => this.renderAnswers(ins.upstreams || [])
		}[this.view];
		dom.content(this.panel, (this.st.enabled && this.st.running) ? render()
			: E('p', { 'class': 'ph-muted' }, _('Shown while Pi-hole is running.')));
	},

	// Queries per 10 minutes over the last 24 hours, blocked part in red
	renderActivity(history) {
		const slots = history.filter(h => h && h.timestamp);
		if (!slots.some(h => h.total > 0))
			return E('p', { 'class': 'ph-muted' }, _('No queries yet.'));

		const max = Math.max.apply(null, slots.map(h => h.total)) || 1;
		const w = 4, height = 100, svgNS = 'http://www.w3.org/2000/svg';
		const svg = document.createElementNS(svgNS, 'svg');
		svg.setAttribute('class', 'ph-chart');
		svg.setAttribute('viewBox', '0 0 %d %d'.format(slots.length * w, height));
		svg.setAttribute('preserveAspectRatio', 'none');
		const time = ts => new Date(ts * 1000).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
		const rect = (x, y, h, color, tip) => {
			const r = document.createElementNS(svgNS, 'rect');
			r.setAttribute('x', x); r.setAttribute('y', y);
			r.setAttribute('width', w - 1); r.setAttribute('height', h);
			r.setAttribute('fill', color);
			const t = document.createElementNS(svgNS, 'title');
			t.textContent = tip;
			r.appendChild(t);
			svg.appendChild(r);
		};
		let peak = slots[0];
		slots.forEach((h, i) => {
			if (h.total > peak.total) peak = h;
			const tip = _('%s: %s queries, %s blocked').format(time(h.timestamp), fmtNumber(h.total), fmtNumber(h.blocked));
			const hAll = height * h.total / max, hBlocked = height * h.blocked / max;
			rect(i * w, height - hAll, hAll - hBlocked, '#2e9d4b', tip);
			rect(i * w, height - hBlocked, hBlocked, '#d0342c', tip);
		});
		const marks = [ 0, 0.25, 0.5, 0.75, 1 ].map(f => slots[Math.min(slots.length - 1, Math.round(f * (slots.length - 1)))]);

		return E([], [
			E('div', { 'class': 'ph-muted' }, [
				_('Queries per 10 minutes, last 24 hours.'),
				E('span', { 'class': 'ph-key', 'style': 'background:#2e9d4b' }), _('allowed'),
				E('span', { 'class': 'ph-key', 'style': 'background:#d0342c' }), _('blocked')
			]),
			svg,
			E('div', { 'class': 'ph-axis' }, marks.map(h => E('span', time(h.timestamp)))),
			E('p', {}, _('Busiest 10 minutes: %s, with %s queries (%s blocked). Point at a bar for its numbers.')
				.format(time(peak.timestamp), fmtNumber(peak.total), fmtNumber(peak.blocked)))
		]);
	},

	// The last domains Pi-hole blocked, newest first
	renderRecent(recent) {
		if (!recent.length)
			return E('p', { 'class': 'ph-muted' }, _('Nothing blocked yet.'));
		return E([], [
			E('p', { 'class': 'ph-muted' }, _('If a website or app stopped working, its domain is often here. Allow checks it first.')),
			E('table', { 'class': 'table' }, recent.map(d => E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'style': 'word-break:break-all' }, d),
				E('td', { 'class': 'td right', 'width': '1%' },
					button(_('Allow'), 'cbi-button-neutral', ui.createHandlerFn(this, 'handleDomain', 'allow', d)))
			])))
		]);
	},

	// Every device: all its queries and how many Pi-hole blocked
	renderDevices(clients, blockedClients) {
		if (!clients.length)
			return E('p', { 'class': 'ph-muted' }, _('No devices yet.'));
		const blocked = {};
		blockedClients.forEach(c => { blocked[c.ip] = c.count; });
		const rows = clients.slice(0, 8).map(c => {
			const b = blocked[c.ip] || 0;
			const share = c.count ? 100 * b / c.count : 0;
			return E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left' }, c.name ? [ c.name, ' ', E('span', { 'class': 'ph-muted' }, c.ip) ] : c.ip),
				E('td', { 'class': 'td right' }, fmtNumber(c.count)),
				E('td', { 'class': 'td right' }, fmtNumber(b)),
				E('td', { 'class': 'td right' }, share.toFixed(0) + ' %')
			]);
		});
		return E([], [
			E('table', { 'class': 'table' }, [
				E('tr', { 'class': 'tr table-titles' }, [
					E('th', { 'class': 'th' }, _('Device')),
					E('th', { 'class': 'th right' }, _('Queries')),
					E('th', { 'class': 'th right' }, _('Blocked')),
					E('th', { 'class': 'th right' }, _('Share blocked'))
				])
			].concat(rows)),
			E('p', { 'class': 'ph-muted' }, _('A device with a high share blocked (often a smart TV or an app) is sending a lot of ads or tracking.'))
		]);
	},

	// Blocked, answered from the router's memory, or asked on the internet;
	// and how fast the internet servers answer
	renderAnswers(upstreams) {
		const st = this.st;
		const total = st.queries || 0;
		if (!total)
			return E('p', { 'class': 'ph-muted' }, _('No queries yet.'));
		const pct = n => 100 * (n || 0) / total;
		const bar = (label, n, color, note) => E('div', { 'style': 'margin-bottom:.7em' }, [
			E('div', { 'class': 'ph-row', 'style': 'justify-content:space-between' }, [
				E('span', {}, label), E('span', {}, '%s · %s %%'.format(fmtNumber(n || 0), pct(n).toFixed(1)))
			]),
			E('div', { 'class': 'ph-bar' }, E('div', { 'style': 'width:%s%%;background:%s'.format(pct(n).toFixed(1), color) })),
			note ? E('div', { 'class': 'ph-muted' }, note) : ''
		]);
		const encrypted = { '127.0.0.1#5053': 'Quad9', '127.0.0.1#5054': 'Cloudflare' };
		const servers = upstreams.filter(u => u.port > 0).map(u => {
			const id = '%s#%d'.format(u.ip, u.port);
			const name = encrypted[id] ? _('%s (encrypted)').format(encrypted[id]) : (u.name || id);
			const ms = (u.statistics && u.statistics.response) ? (u.statistics.response * 1000).toFixed(0) + ' ms' : '–';
			return E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left' }, name),
				E('td', { 'class': 'td right' }, fmtNumber(u.count)),
				E('td', { 'class': 'td right' }, ms)
			]);
		});

		return E([], [
			bar(_('Blocked'), st.blocked, '#d0342c'),
			bar(_('Answered from the router\'s memory'), st.cached, '#2e7bcf', _('Fast: no internet lookup needed.')),
			bar(_('Asked on the internet'), st.forwarded, '#2e9d4b'),
			servers.length ? E('table', { 'class': 'table' }, [
				E('tr', { 'class': 'tr table-titles' }, [
					E('th', { 'class': 'th' }, _('Internet DNS server')),
					E('th', { 'class': 'th right' }, _('Queries')),
					E('th', { 'class': 'th right' }, _('Average answer time'))
				])
			].concat(servers)) : ''
		]);
	},

	/* ---- service ---- */

	buildService() {
		this.dashLink = E('a', {
			'class': 'cbi-button cbi-button-neutral', 'target': '_blank', 'rel': 'noopener'
		}, _('Open Pi-hole dashboard'));
		this.powerOffButton = button(_('Turn Pi-hole off'), 'cbi-button-negative', ui.createHandlerFn(this, 'handlePower', false));
		this.versionNode = E('p', { 'class': 'ph-muted' });

		return E('div', { 'class': 'cbi-section' }, [
			E('h3', _('Pi-hole service')),
			E('div', { 'class': 'ph-row' }, [
				this.dashLink,
				button(_('Restart Pi-hole'), 'cbi-button-action', ui.createHandlerFn(this, 'handleRestart')),
				this.powerOffButton
			]),
			this.versionNode
		]);
	},

	updateService() {
		const st = this.st;
		const v = st.versions || {};
		this.dashLink.href = st.dashboard || '#';
		show(this.dashLink, st.enabled && st.running);
		show(this.powerOffButton, !!st.enabled);
		this.versionNode.textContent = _('Pi-hole Core %s · Web %s · FTL %s').format(v.core || '?', v.web || '?', v.ftl || '?') +
			(st.update_available ? ' · ' + _('A newer version is available: see the README for how to update.') : '');
	},

	/* ---- refresh ---- */

	refresh(st) {
		this.st = st || {};
		this.pauseEnds = (this.st.blocking == 'disabled' && this.st.timer) ? Date.now() + this.st.timer * 1000 : 0;
		this.updateBanner();
		dom.content(this.cardsNode, this.renderCards());
		show(this.gravityRunning, !!this.st.gravity_running);
		this.gravityButton.disabled = !!this.st.gravity_running || !this.st.running;
		this.updateService();
		// Redraw only what depends on this status, so a chart being read stays put
		const up = !!(this.st.enabled && this.st.running);
		if (this.panel && (up != this.lastUp || this.view == 'answers'))
			this.renderInsights();
		this.lastUp = up;
	},

	refreshStatus() {
		return callStatus().then(st => this.refresh(st)).catch(() => {});
	},

	refreshInsights() {
		return callInsights().then(ins => { this.insights = ins; this.renderInsights(); }).catch(() => {});
	},

	/* ---- actions ---- */

	handlePause() {
		let seconds = Number(this.pauseSelect.value);
		if (this.pauseSelect.value == 'custom') {
			const minutes = Number(this.pauseMinutes.value);
			if (!Number.isInteger(minutes) || minutes < 1 || minutes > MAX_PAUSE_MINUTES) {
				notify(_('Enter a whole number of minutes from 1 to %d.').format(MAX_PAUSE_MINUTES), true);
				this.pauseMinutes.focus();
				return Promise.resolve();
			}
			seconds = minutes * 60;
		}
		return callBlocking(false, seconds).then(res => {
			result(res, seconds ? _('Blocking is paused for %s').format(fmtDuration(seconds)) : _('Blocking is off'));
			return this.refreshStatus();
		});
	},

	handleBlockingOn() {
		return callBlocking(true, 0).then(res => {
			result(res, _('Blocking is on'));
			return this.refreshStatus();
		});
	},

	// Allow or block: look the domain up, show what was found, then confirm.
	// fromList is set when the domain comes from a list on this page.
	handleDomain(list, fromList) {
		const domain = cleanDomain(fromList || this.domainInput.value);
		if (!domain) {
			notify(_('Enter a domain first, e.g. ads.example.com.'), true);
			this.domainInput.focus();
			return Promise.resolve();
		}
		if (!fromList)
			this.domainInput.value = domain;

		return callCheck(domain).then(res => {
			if (!res || !res.ok)
				return notify((res && res.error) || _('Could not check %s').format(domain), true);
			const plan = this.checkAdvice(res, list);
			const actions = [ button(plan.go ? _('Cancel') : _('Close'), 'cbi-button-neutral', () => ui.hideModal()) ];
			if (plan.go)
				actions.push(' ', button(plan.go, list == 'allow' ? 'cbi-button-positive' : 'cbi-button-negative', () => {
					ui.hideModal();
					return callDomain(domain, list).then(r => {
						if (result(r, list == 'allow' ? _('%s is allowed').format(domain) : _('%s is blocked').format(domain)) && !fromList)
							this.domainInput.value = '';
						return this.refreshInsights();
					});
				}));
			ui.showModal(list == 'allow' ? _('Allow %s?').format(domain) : _('Block %s?').format(domain), [
				E('ul', { 'class': 'ph-check' }, plan.facts),
				E('p', {}, E('strong', plan.advice)),
				E('div', { 'class': 'right' }, actions)
			]);
		});
	},

	// What the check found, what allowing/blocking would change, and the
	// confirm button's label (none when the change would do nothing)
	checkAdvice(res, list) {
		const entries = res.lists || [];
		const has = (type, kind) => entries.some(e => e.type == type && (!kind || e.kind == kind));
		const allowExact = has('allow', 'exact'), allowRegex = has('allow', 'regex');
		const denyExact = has('deny', 'exact'), denyRegex = has('deny', 'regex');
		const blocklists = entries.filter(e => e.kind == 'list' && e.type == 'block').map(e => e.address);
		const allowed = allowExact || allowRegex;	// the allowlist wins over every block
		const blocked = !allowed && (denyExact || denyRegex || blocklists.length > 0);
		const li = (cls, text) => E('li', { 'class': cls }, text);
		const facts = [];

		if (res.exists == 'exists')
			facts.push(li('ph-good', (res.addresses || []).length
				? _('Exists on the internet (%s)').format(res.addresses.slice(0, 2).join(', '))
				: _('Exists on the internet')));
		else if (res.exists == 'missing')
			facts.push(li('ph-alert', _('Not found on the internet. Check the spelling: Pi-hole only matches this exact name.')));
		else
			facts.push(li('ph-muted', _('Could not check whether it exists (the DNS server did not answer).')));

		if (blocklists.length)
			facts.push(li('', _('On %d blocklist(s): %s').format(blocklists.length,
				blocklists.slice(0, 3).join(', ') + (blocklists.length > 3 ? ' …' : ''))));
		if (denyExact) facts.push(li('', _('On your own blocklist')));
		if (denyRegex) facts.push(li('', _('Matches one of your block patterns')));
		if (allowExact) facts.push(li('', _('On your allowlist')));
		if (allowRegex) facts.push(li('', _('Matches one of your allow patterns')));
		if (!entries.length) facts.push(li('', _('Not on any list')));
		facts.push(li(blocked ? 'ph-stop' : 'ph-good', blocked ? _('Pi-hole blocks it today') : _('Pi-hole does not block it today')));

		const anyway = res.exists == 'missing' ? ' ' + _('anyway') : '';
		if (list == 'allow') {
			if (allowExact)
				return { facts, advice: _('It is already allowed. Nothing to do.') };
			if (blocked)
				return { facts, go: _('Allow') + anyway, advice: _('Allowing it lets every device on your network reach it again.') };
			return { facts, go: _('Allow anyway'), advice: allowRegex
				? _('An allow pattern already lets it through; adding it changes nothing today.')
				: _('It is not blocked, so allowing it changes nothing today. It only stops blocklists from blocking it later.') };
		}
		if (denyExact)
			return { facts, advice: _('It is already on your blocklist. Nothing to do.') };
		if (allowed)
			return { facts, advice: _('Your allowlist always wins, so blocking it would have no effect. Remove it from the allowlist first (Pi-hole dashboard → Domains).') };
		if (blocked)
			return { facts, go: _('Block anyway'), advice: _('A blocklist already blocks it. Adding it to your own list keeps it blocked even if that list changes.') };
		return { facts, go: _('Block') + anyway, advice: _('No device on your network will be able to reach it.') };
	},

	handleRestart() {
		return confirmAction(_('Restart Pi-hole?'),
			_('DNS stops for a few seconds while Pi-hole restarts, so websites may not load briefly.'),
			_('Restart'), 'cbi-button-action').then(ok => {
			if (!ok) return;
			return callRestart().then(res => {
				result(res, _('Pi-hole is restarting'));
				window.setTimeout(() => this.refreshStatus(), 6000);
			});
		});
	},

	handlePower(on) {
		const go = () => callPower(on).then(res => {
			result(res, on ? _('Pi-hole is starting') : _('Pi-hole is off; the router answers DNS'));
			window.setTimeout(() => this.refreshStatus(), 6000);
		});
		if (on)
			return go();
		return confirmAction(_('Turn Pi-hole off?'),
			_('The router answers DNS itself, so nothing is blocked until you turn Pi-hole back on. DNS stops for a few seconds while it switches.'),
			_('Turn off'), 'cbi-button-negative').then(ok => ok ? go() : null);
	},

	handleGravity() {
		return callGravity().then(res => {
			if (!result(res, _('Updating the blocklists…')))
				return;
			return this.refreshStatus().then(() => this.showGravity());
		});
	},

	// Progress of the blocklist update in a dialog, until it finishes
	showGravity() {
		const log = E('pre', { 'class': 'ph-log' }, _('Starting…'));
		const state = E('p', { 'class': 'spinning' }, _('Updating the blocklists. This takes a minute or two; it keeps running if you close this.'));
		let open = true;
		const close = () => { open = false; ui.hideModal(); this.refreshStatus(); this.refreshInsights(); };

		ui.showModal(_('Updating blocklists'), [
			state, log,
			E('div', { 'class': 'right' }, button(_('Close'), 'cbi-button-neutral', close))
		]);

		const step = () => {
			if (!open) return;
			callStatus().then(st => {
				const lines = st.gravity_log || [];
				if (lines.length) {
					log.textContent = lines.join('\n');
					log.scrollTop = log.scrollHeight;
				}
				if (st.gravity_running)
					return window.setTimeout(step, 2000);
				state.classList.remove('spinning');
				if (lines.some(l => /\bDone\.?$/.test(l)))
					state.textContent = _('Done: %s domains on the blocklists.').format(fmtNumber(st.domains));
				else
					state.textContent = _('The update did not finish. The log above shows where it stopped.');
				this.refresh(st);
			}).catch(() => window.setTimeout(step, 4000));
		};
		window.setTimeout(step, 1000);
	},

	render([ status, insights ]) {
		document.head.appendChild(E('style', {}, CSS));

		this.cardsNode = E('div');
		this.insights = insights;
		const page = E([], [
			E('h2', _('Pi-hole')),
			E('div', { 'class': 'cbi-map-descr' }, _('Blocks ads and trackers for every device on your network.')),
			this.buildBanner(),
			this.cardsNode,
			this.buildDomains(),
			this.buildInsights(),
			this.buildService()
		]);
		this.refresh(status);

		poll.add(() => this.refreshStatus(), 10);
		poll.add(() => this.refreshInsights(), 60);
		// The pause countdown ticks every second between status updates
		window.setInterval(() => { if (this.pauseEnds) this.updateBanner(); }, 1000);
		return page;
	}
});

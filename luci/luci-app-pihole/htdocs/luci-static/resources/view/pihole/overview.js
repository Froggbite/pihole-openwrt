'use strict';
'require view';
'require rpc';
'require poll';
'require ui';
'require dom';

// SPDX-License-Identifier: EUPL-1.2
// Services → Pi-hole → Overview: what Pi-hole is doing, blocking controls,
// today's numbers, allowing or blocking a domain, top lists and the service.
// All data comes from the rpcd backend /usr/libexec/rpcd/luci.pihole.

const callStatus = rpc.declare({ object: 'luci.pihole', method: 'status' });
const callTop = rpc.declare({ object: 'luci.pihole', method: 'top' });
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
			callTop().catch(() => ({ domains: [], clients: [] }))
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

	/* ---- top lists ---- */

	renderTop(top) {
		const empty = () => E('tr', { 'class': 'tr placeholder' }, E('td', { 'class': 'td' }, E('em', _('No data yet'))));
		const domains = (top.domains || []).map(d => E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left', 'style': 'word-break:break-all' }, d.domain),
			E('td', { 'class': 'td right' }, fmtNumber(d.count)),
			E('td', { 'class': 'td right', 'width': '1%' },
				button(_('Allow'), 'cbi-button-neutral', ui.createHandlerFn(this, 'handleAllowTop', d.domain)))
		]));
		const clients = (top.clients || []).map(c => E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left' }, c.name ? [ c.name, ' ', E('span', { 'class': 'ph-muted' }, c.ip) ] : c.ip),
			E('td', { 'class': 'td right' }, fmtNumber(c.count))
		]));

		return E('div', { 'class': 'ph-cols' }, [
			E('div', {}, [
				E('h4', _('Most blocked domains')),
				E('table', { 'class': 'table' }, domains.length ? domains : [ empty() ])
			]),
			E('div', {}, [
				E('h4', _('Busiest devices')),
				E('table', { 'class': 'table' }, clients.length ? clients : [ empty() ])
			])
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
	},

	refreshStatus() {
		return callStatus().then(st => this.refresh(st)).catch(() => {});
	},

	refreshTop() {
		return callTop().then(t => dom.content(this.topNode, this.renderTop(t))).catch(() => {});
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

	handleDomain(list) {
		const domain = cleanDomain(this.domainInput.value);
		if (!domain) {
			notify(_('Enter a domain first, e.g. ads.example.com.'), true);
			this.domainInput.focus();
			return Promise.resolve();
		}
		this.domainInput.value = domain;
		return callDomain(domain, list).then(res => {
			if (result(res, list == 'allow' ? _('%s is allowed').format(domain) : _('%s is blocked').format(domain)))
				this.domainInput.value = '';
			return this.refreshTop();
		});
	},

	handleAllowTop(domain) {
		return confirmAction(_('Allow %s?').format(domain),
			_('Devices on your network can reach %s again. You can undo this in the Pi-hole dashboard (Domains).').format(domain),
			_('Allow'), 'cbi-button-positive').then(ok => {
			if (!ok) return;
			return callDomain(domain, 'allow').then(res => {
				result(res, _('%s is allowed').format(domain));
				return this.refreshTop();
			});
		});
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
		const close = () => { open = false; ui.hideModal(); this.refreshStatus(); this.refreshTop(); };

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

	render([ status, top ]) {
		document.head.appendChild(E('style', {}, CSS));

		this.cardsNode = E('div');
		this.topNode = E('div', {}, this.renderTop(top));
		const page = E([], [
			E('h2', _('Pi-hole')),
			E('div', { 'class': 'cbi-map-descr' }, _('Blocks ads and trackers for every device on your network.')),
			this.buildBanner(),
			this.cardsNode,
			this.buildDomains(),
			E('div', { 'class': 'cbi-section' }, [ E('h3', _('Today')), this.topNode ]),
			this.buildService()
		]);
		this.refresh(status);

		poll.add(() => this.refreshStatus(), 10);
		poll.add(() => this.refreshTop(), 60);
		// The pause countdown ticks every second between status updates
		window.setInterval(() => { if (this.pauseEnds) this.updateBanner(); }, 1000);
		return page;
	}
});

'use strict';
'require view';
'require form';
'require rpc';
'require poll';
'require ui';
'require dom';

// SPDX-License-Identifier: EUPL-1.2
// Services → Pi-hole: status, blocking controls, top lists and settings.
// All data comes from the rpcd backend /usr/libexec/rpcd/luci.pihole.

const callStatus = rpc.declare({ object: 'luci.pihole', method: 'status' });
const callTop = rpc.declare({ object: 'luci.pihole', method: 'top' });
const callBlocking = rpc.declare({
	object: 'luci.pihole',
	method: 'blocking',
	params: [ 'enable', 'seconds' ]
});
const callRestart = rpc.declare({ object: 'luci.pihole', method: 'restart' });
const callGravity = rpc.declare({ object: 'luci.pihole', method: 'gravity' });

const PAUSE_CHOICES = [
	[ 30, _('30 seconds') ],
	[ 300, _('5 minutes') ],
	[ 3600, _('1 hour') ],
	[ 0, _('until turned on') ]
];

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

function stateText(st) {
	if (!st.enabled)
		return _('Off: the router answers DNS (no blocking)');
	if (st.failsafe_active)
		return _('Failsafe: the router answers DNS (no blocking) until Pi-hole recovers');
	return st.running ? _('Running') : _('Stopped');
}

function blockingText(st) {
	if (!st.running || st.blocking == null)
		return '–';
	if (st.blocking == 'enabled')
		return _('On');
	if (st.blocking == 'disabled')
		return st.timer ? _('Paused, back on in %s').format(fmtDuration(st.timer)) : _('Off');
	return st.blocking;
}

function row(label, value) {
	return E('tr', { 'class': 'tr' }, [
		E('td', { 'class': 'td left', 'width': '33%' }, label),
		E('td', { 'class': 'td left' }, value)
	]);
}

function notify(res, okText) {
	if (res && res.ok)
		ui.addNotification(null, E('p', okText), 'info');
	else
		ui.addNotification(null, E('p', (res && res.error) || _('The request failed')), 'danger');
}

return view.extend({
	load() {
		return Promise.all([
			callStatus().catch(() => ({})),
			callTop().catch(() => ({ domains: [], clients: [] }))
		]);
	},

	renderStatus(st) {
		const v = st.versions || {};
		const blocked = (st.blocked != null)
			? '%s (%s %%)'.format(fmtNumber(st.blocked), Number(st.percent_blocked || 0).toFixed(1))
			: '–';
		const mem = st.mem_total_kb
			? _('%d MB of %d MB').format(Math.round(st.mem_available_kb / 1024), Math.round(st.mem_total_kb / 1024))
			: '–';
		const version = 'Core %s · Web %s · FTL %s'.format(v.core || '?', v.web || '?', v.ftl || '?') +
			(st.update_available ? ' · ' + _('update available') : '');

		return E('table', { 'class': 'table' }, [
			row(_('State'), stateText(st)),
			row(_('Blocking'), blockingText(st)),
			row(_('Queries today'), fmtNumber(st.queries)),
			row(_('Blocked today'), blocked),
			row(_('Domains on blocklists'), fmtNumber(st.domains)),
			row(_('Free memory'), mem),
			row(_('Version'), version)
		]);
	},

	renderTop(top) {
		const domains = (top.domains || []).map(d =>
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left' }, d.domain),
				E('td', { 'class': 'td right' }, fmtNumber(d.count))
			]));
		const clients = (top.clients || []).map(c =>
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left' }, c.name ? '%s (%s)'.format(c.name, c.ip) : c.ip),
				E('td', { 'class': 'td right' }, fmtNumber(c.count))
			]));
		const empty = E('tr', { 'class': 'tr placeholder' },
			E('td', { 'class': 'td' }, E('em', _('No data yet'))));

		return E('div', { 'style': 'display:flex; flex-wrap:wrap; gap:1em' }, [
			E('div', { 'style': 'flex:1; min-width:280px' }, [
				E('h3', _('Top blocked domains today')),
				E('table', { 'class': 'table' }, domains.length ? domains : [ empty.cloneNode(true) ])
			]),
			E('div', { 'style': 'flex:1; min-width:280px' }, [
				E('h3', _('Busiest clients today')),
				E('table', { 'class': 'table' }, clients.length ? clients : [ empty.cloneNode(true) ])
			])
		]);
	},

	renderLog(st) {
		const lines = st.gravity_log || [];
		if (!st.gravity_running && !this.showLog)
			return E('div');
		return E('div', {}, [
			E('h4', st.gravity_running ? _('Updating blocklists…') : _('Last blocklist update')),
			E('pre', { 'style': 'max-height:15em; overflow:auto; white-space:pre-wrap' }, lines.join('\n'))
		]);
	},

	refresh(st) {
		dom.content(this.statusNode, this.renderStatus(st));
		dom.content(this.logNode, this.renderLog(st));
		this.dashLink.href = st.dashboard || '#';
		this.gravityBtn.disabled = !!st.gravity_running;
	},

	handleBlocking(enable) {
		const seconds = enable ? 0 : Number(this.pauseSelect.value);
		return callBlocking(enable, seconds).then(res => {
			notify(res, enable ? _('Blocking is on') : _('Blocking is paused'));
			return callStatus().then(st => this.refresh(st));
		});
	},

	handleGravity() {
		return callGravity().then(res => {
			notify(res, _('Blocklist update started'));
			this.showLog = true;
			return callStatus().then(st => this.refresh(st));
		});
	},

	handleRestart() {
		return callRestart().then(res => notify(res, _('Pi-hole is restarting')));
	},

	render([ status, top ]) {
		this.statusNode = E('div', {}, this.renderStatus(status));
		this.topNode = E('div', {}, this.renderTop(top));
		this.logNode = E('div', {}, this.renderLog(status));
		this.showLog = false;

		this.pauseSelect = E('select', { 'class': 'cbi-input-select' },
			PAUSE_CHOICES.map(([ s, label ]) => E('option', { 'value': s }, label)));
		this.pauseSelect.value = '300';

		this.gravityBtn = E('button', {
			'class': 'cbi-button cbi-button-action',
			'click': ui.createHandlerFn(this, 'handleGravity')
		}, _('Update blocklists'));
		this.gravityBtn.disabled = !!status.gravity_running;

		this.dashLink = E('a', {
			'class': 'cbi-button cbi-button-neutral',
			'href': status.dashboard || '#',
			'target': '_blank',
			'rel': 'noopener'
		}, _('Open Pi-hole dashboard'));

		const controls = E('div', { 'style': 'display:flex; flex-wrap:wrap; gap:.5em; align-items:center' }, [
			E('button', {
				'class': 'cbi-button cbi-button-negative',
				'click': ui.createHandlerFn(this, 'handleBlocking', false)
			}, _('Pause blocking for')),
			this.pauseSelect,
			E('button', {
				'class': 'cbi-button cbi-button-positive',
				'click': ui.createHandlerFn(this, 'handleBlocking', true)
			}, _('Turn blocking on')),
			this.gravityBtn,
			E('button', {
				'class': 'cbi-button cbi-button-reset',
				'click': ui.createHandlerFn(this, 'handleRestart')
			}, _('Restart Pi-hole')),
			this.dashLink
		]);

		poll.add(() => callStatus().then(st => this.refresh(st)), 10);
		poll.add(() => callTop().then(t => dom.content(this.topNode, this.renderTop(t))), 60);

		const m = new form.Map('pihole', _('Settings'),
			_('Save & Apply restarts Pi-hole with the new settings.'));
		const s = m.section(form.NamedSection, 'main', 'pihole');
		s.tab('general', _('General'));
		s.tab('security', _('Security'));
		s.tab('dashboard', _('Dashboard'));

		const flag = (tab, name, title, descr) => {
			const o = s.taboption(tab, form.Flag, name, title, descr);
			o.default = '1';
			o.rmempty = false;
			return o;
		};

		flag('general', 'enabled', _('Pi-hole on'),
			_('Off: the router answers DNS itself, without blocking.'));
		flag('general', 'failsafe', _('DNS failsafe'),
			_('If Pi-hole stops answering, the router answers DNS until it recovers.'));
		let o = s.taboption('general', form.Value, 'query_db_days', _('Days of query history'),
			_('Kept in RAM, cleared on reboot.'));
		o.datatype = 'range(1,365)';
		o.placeholder = '1';
		flag('general', 'update_notice', _('Update notice'),
			_('Check daily for newer Pi-hole packages and show it in the dashboard.'));

		flag('security', 'force_dns', _('All LAN DNS through Pi-hole'),
			_('Redirect DNS from LAN devices to the router, block DNS over TLS and known DNS-over-HTTPS servers.'));
		flag('security', 'encrypted_dns', _('Encrypted upstream DNS'),
			_('Ask Quad9 and Cloudflare over HTTPS.'));
		flag('security', 'dnssec', _('DNSSEC'),
			_('Check DNSSEC signatures.'));

		flag('dashboard', 'web_lan_only', _('LAN only'),
			_('The dashboard answers only on the LAN address and on the router itself.'));
		flag('dashboard', 'web_https', _('HTTPS'),
			_('Serve the dashboard over HTTPS on port 8443; the HTTP port redirects to it.'));
		o = s.taboption('dashboard', form.Value, 'web_port', _('HTTP port'));
		o.datatype = 'port';
		o.placeholder = '8080';

		return m.render().then(mapNode => E([], [
			E('h2', _('Pi-hole')),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', _('Status')),
				this.statusNode,
				controls,
				this.logNode
			]),
			E('div', { 'class': 'cbi-section' }, this.topNode),
			mapNode
		]));
	}
});

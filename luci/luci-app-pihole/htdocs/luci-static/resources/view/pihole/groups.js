'use strict';
'require view';
'require rpc';
'require ui';
'require dom';

// SPDX-License-Identifier: EUPL-1.2
// Services → Pi-hole → Groups: devices (or whole networks) in a group get
// their own blocking. Saved to /etc/config/pihole ("config group") and
// applied to Pi-hole by /usr/libexec/pihole/groups through the rpcd backend.

const callInfo = rpc.declare({ object: 'luci.pihole', method: 'groups_info' });
const callSave = rpc.declare({ object: 'luci.pihole', method: 'groups_save', params: [ 'groups' ] });
const callStatus = rpc.declare({ object: 'luci.pihole', method: 'status' });

const NAME_RE = /^[A-Za-z0-9 _.,()+-]{1,40}$/;
const URL_RE = /^https?:\/\/[A-Za-z0-9._~:\/?#@!&*+,;=%-]+$/;
const MAC_RE = /^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$/;

const EXTRA_LABELS = {
	adult: _('Adult content'),
	gambling: _('Gambling'),
	social: _('Social media'),
	pro: _('More ads and trackers (HaGeZi Pro)')
};

const CSS = `
.ph-group { border:1px solid rgba(128,128,128,.35); border-radius:6px; padding:.8em 1em; margin-bottom:1em; }
.ph-group.off { opacity:.65; }
.ph-group h4 { margin:.8em 0 .3em 0; }
.ph-row { display:flex; flex-wrap:wrap; gap:.6em; align-items:center; }
.ph-muted { opacity:.75; font-size:.9em; }
.ph-warn { padding:.4em .8em; border-left:4px solid #d9a000; background:rgba(217,160,0,.15); border-radius:4px; margin:.4em 0; }
.ph-members { max-height:18em; overflow:auto; }
.ph-members td { padding:.2em .6em; }
.ph-taken { opacity:.5; }
.ph-log { max-height:22em; overflow:auto; white-space:pre-wrap; font-size:.85em; }
`;

/* ---- pure helpers (no DOM) ---- */

// "Kids' tablets" → "kids_tablets", unique among ids
function makeId(name, ids) {
	let base = String(name || '').toLowerCase().replace(/[^a-z0-9]+/g, '_')
		.replace(/^_+|_+$/g, '').slice(0, 16) || 'group';
	if (base == 'main') base = 'group';
	let id = base, n = 2;
	while (ids.indexOf(id) >= 0)
		id = base + '_' + n++;
	return id;
}

// A new group from a ready-made starting point
function presetGroup(kind, ids, networks) {
	const g = { name: '', enabled: true, normal_lists: true, extra: [], url: [], device: [], network: [] };
	if (kind == 'strict') {
		g.name = _('Strict');
		g.extra = [ 'adult', 'gambling' ];
	}
	else if (kind == 'unfiltered') {
		g.name = _('Unfiltered');
		g.normal_lists = false;
	}
	else if (kind == 'guest') {
		g.name = _('Guests');
		const guest = (networks || []).filter(n => n.id != 'lan' && !n.group)[0];
		if (guest) g.network = [ guest.id ];
	}
	else
		g.name = _('New group');
	g.id = makeId(g.name, ids);
	return g;
}

// One URL per line; blank lines dropped
function urlsFromText(text) {
	return String(text || '').split(/\s*\n\s*/).map(s => s.trim()).filter(s => s.length);
}

// The first problem with the groups, or null
function validateGroups(groups) {
	const seen = {}, names = {};
	for (const g of groups) {
		if (!NAME_RE.test(g.name || ''))
			return _('"%s": a name needs 1-40 letters, digits, spaces or . , ( ) + - _').format(g.name || '');
		if (names[g.name.toLowerCase()])
			return _('Two groups are called "%s"').format(g.name);
		names[g.name.toLowerCase()] = true;
		for (const u of g.url)
			if (!URL_RE.test(u))
				return _('%s: "%s" is not a usable blocklist address (http or https, no spaces or quotes)').format(g.name, u);
		for (const m of g.device) {
			if (!MAC_RE.test(m))
				return _('%s: "%s" is not a MAC address').format(g.name, m);
			const key = m.toUpperCase();
			if (seen[key])
				return _('%s is in both "%s" and "%s"; a device can be in one group').format(m, seen[key], g.name);
			seen[key] = g.name;
		}
		for (const n of g.network) {
			if (seen['@' + n])
				return _('The network %s is in both "%s" and "%s"').format(n, seen['@' + n], g.name);
			seen['@' + n] = g.name;
		}
	}
	return null;
}

function fmtNumber(n) {
	return Number(n || 0).toLocaleString();
}

function button(label, cls, handler) {
	return E('button', { 'class': 'cbi-button ' + cls, 'click': handler }, label);
}

function checkbox(checked, onchange, disabled) {
	const c = E('input', { 'type': 'checkbox', 'change': ev => onchange(ev.target.checked) });
	c.checked = !!checked;
	c.disabled = !!disabled;
	return c;
}

return view.extend({
	handleSave: null,
	handleReset: null,

	load() {
		return callInfo().catch(() => ({}));
	},

	setInfo(info) {
		info = info || {};
		this.groups = (info.groups || []).map(g => ({
			id: g.id, name: g.name, enabled: g.enabled !== false, normal_lists: g.normal_lists !== false,
			extra: (g.extra || []).slice(), url: (g.url || []).slice(),
			device: (g.device || []).map(m => m.toUpperCase()), network: (g.network || []).slice()
		}));
		this.devices = info.devices || [];
		this.networks = info.networks || [];
		this.presets = info.presets || [];
		this.usbActive = !!info.usb_active;
	},

	// Which group (name) holds a device or network, other than this one
	takenBy(group, key) {
		for (const g of this.groups)
			if (g !== group && (key[0] == '@' ? g.network.indexOf(key.slice(1)) >= 0 : g.device.indexOf(key) >= 0))
				return g.name;
		return null;
	},

	toggle(list, value, on) {
		const i = list.indexOf(value);
		if (on && i < 0) list.push(value);
		if (!on && i >= 0) list.splice(i, 1);
	},

	renderMembers(g) {
		const rows = [];
		const known = {};
		for (const d of this.devices) {
			known[d.mac] = true;
			const taken = this.takenBy(g, d.mac);
			rows.push(E('tr', { 'class': taken ? 'ph-taken' : '' }, [
				E('td', checkbox(g.device.indexOf(d.mac) >= 0, on => { this.toggle(g.device, d.mac, on); this.redraw(); }, !!taken)),
				E('td', d.name || _('(no name)')),
				E('td', { 'class': 'ph-muted' }, [ d.ip || '', ' ', d.mac ]),
				E('td', { 'class': 'ph-muted' }, taken ? _('in %s').format(taken) : '')
			]));
		}
		// Members that are offline and not in any lease
		for (const m of g.device.filter(m => !known[m]))
			rows.push(E('tr', [
				E('td', checkbox(true, on => { this.toggle(g.device, m, on); this.redraw(); })),
				E('td', _('(not connected now)')),
				E('td', { 'class': 'ph-muted' }, m),
				E('td')
			]));
		for (const n of this.networks) {
			const taken = this.takenBy(g, '@' + n.id);
			rows.push(E('tr', { 'class': taken ? 'ph-taken' : '' }, [
				E('td', checkbox(g.network.indexOf(n.id) >= 0, on => { this.toggle(g.network, n.id, on); this.redraw(); }, !!taken)),
				E('td', _('Whole network: %s').format(n.id)),
				E('td', { 'class': 'ph-muted' }, n.device),
				E('td', { 'class': 'ph-muted' }, taken ? _('in %s').format(taken)
					: (n.id == 'lan' ? _('all devices on your main network') : ''))
			]));
		}

		const mac = E('input', { 'class': 'cbi-input-text', 'type': 'text', 'placeholder': 'AA:BB:CC:DD:EE:FF', 'style': 'width:14em' });
		const addMac = () => {
			const v = mac.value.trim().toUpperCase();
			if (!MAC_RE.test(v))
				return ui.addNotification(null, E('p', _('"%s" is not a MAC address').format(mac.value)), 'warning');
			const taken = this.takenBy(g, v);
			if (taken)
				return ui.addNotification(null, E('p', _('%s is already in %s').format(v, taken)), 'warning');
			this.toggle(g.device, v, true);
			this.redraw();
		};

		return E([], [
			rows.length
				? E('div', { 'class': 'ph-members' }, E('table', {}, rows))
				: E('p', { 'class': 'ph-muted' }, _('No devices known yet. Devices appear here once they get an address from the router.')),
			E('div', { 'class': 'ph-row', 'style': 'margin-top:.4em' }, [
				E('span', { 'class': 'ph-muted' }, _('Not listed:')), mac,
				button(_('Add by MAC'), 'cbi-button-neutral', addMac)
			])
		]);
	},

	renderGroup(g) {
		const name = E('input', { 'class': 'cbi-input-text', 'type': 'text', 'value': g.name, 'maxlength': 40,
			'change': ev => { g.name = ev.target.value.trim(); this.redraw(); } });

		const extras = this.presets.map(p => E('label', { 'style': 'display:block' }, [
			checkbox(g.extra.indexOf(p.id) >= 0, on => { this.toggle(g.extra, p.id, on); this.redraw(); }), ' ',
			EXTRA_LABELS[p.id] || p.id, ' ',
			E('span', { 'class': 'ph-muted' }, _('(about %s domains)').format(fmtNumber(p.domains)))
		]));

		const urls = E('textarea', { 'class': 'cbi-input-textarea', 'rows': 2, 'style': 'width:100%',
			'placeholder': 'https://example.com/blocklist.txt',
			'change': ev => { g.url = urlsFromText(ev.target.value); } }, g.url.join('\n'));

		const warnings = [];
		if (!g.normal_lists && !g.extra.length && !g.url.length)
			warnings.push(_('Nothing is blocked for these devices, not even encrypted-DNS servers or your own block entries.'));
		if (g.extra.indexOf('pro') >= 0 && !this.usbActive)
			warnings.push(_('HaGeZi Pro adds about 234,000 domains (about 12 MB). Without a USB drive for Pi-hole, it may not fit on the router.'));

		return E('div', { 'class': 'ph-group' + (g.enabled ? '' : ' off') }, [
			E('div', { 'class': 'ph-row' }, [
				name,
				E('label', [ checkbox(g.enabled, on => { g.enabled = on; this.redraw(); }), ' ', _('On') ]),
				E('span', { 'style': 'flex:1' }),
				button(_('Remove group'), 'cbi-button-negative', () => {
					this.groups.splice(this.groups.indexOf(g), 1);
					this.redraw();
				})
			]),
			E('h4', _('Blocking')),
			E('label', { 'style': 'display:block' }, [
				checkbox(g.normal_lists, on => { g.normal_lists = on; this.redraw(); }), ' ',
				_('Normal blocklists'), ' ',
				E('span', { 'class': 'ph-muted' }, _('(everything every device gets; off = no normal blocking)'))
			]),
			E('div', { 'class': 'ph-muted', 'style': 'margin-top:.4em' }, _('Extra blocklists for this group:')),
			E([], extras),
			E('div', { 'class': 'ph-muted', 'style': 'margin-top:.4em' }, _('More blocklists (one address per line):')),
			urls,
			E([], warnings.map(w => E('div', { 'class': 'ph-warn' }, w))),
			E('h4', _('Devices and networks')),
			this.renderMembers(g)
		]);
	},

	redraw() {
		dom.content(this.listNode, this.groups.length
			? this.groups.map(g => this.renderGroup(g))
			: E('p', { 'class': 'ph-muted' }, _('No groups yet. Every device gets the normal blocking.')));
	},

	addGroup(kind) {
		this.groups.push(presetGroup(kind, this.groups.map(g => g.id), this.networks.filter(n =>
			!this.groups.some(g => g.network.indexOf(n.id) >= 0))));
		this.redraw();
	},

	handleSaveApply() {
		const error = validateGroups(this.groups);
		if (error) {
			ui.addNotification(null, E('p', error), 'danger');
			return Promise.resolve();
		}
		return callSave(this.groups).then(res => {
			if (!res || !res.ok) {
				ui.addNotification(null, E('p', (res && res.error) || _('Saving failed')), 'danger');
				return;
			}
			const notes = [ E('p', res.notice || _('Groups saved and applied.')) ]
				.concat((res.warnings || []).map(w => E('p', w)));
			if (res.gravity_error)
				notes.push(E('p', _('The new blocklists block after the next blocklist update. %s').format(res.gravity_error)));
			ui.addNotification(null, notes, res.warnings && res.warnings.length ? 'warning' : 'info');
			if (res.gravity_started)
				this.showGravity();
			return callInfo().then(info => { this.setInfo(info); this.redraw(); });
		});
	},

	// The blocklist update started for new lists, until it finishes
	showGravity() {
		const log = E('pre', { 'class': 'ph-log' }, _('Starting…'));
		const state = E('p', { 'class': 'spinning' }, _('Downloading the new blocklists. This takes a minute or two; it keeps running if you close this.'));
		let open = true;
		ui.showModal(_('Updating blocklists'), [
			state, log,
			E('div', { 'class': 'right' }, button(_('Close'), 'cbi-button-neutral', () => { open = false; ui.hideModal(); }))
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
				state.textContent = lines.some(l => /\bDone\.?$/.test(l))
					? _('Done: the groups\' blocklists are active.')
					: _('The update did not finish. The log above shows where it stopped.');
			}).catch(() => window.setTimeout(step, 4000));
		};
		window.setTimeout(step, 1500);
	},

	render(info) {
		document.head.appendChild(E('style', {}, CSS));
		this.setInfo(info);
		this.listNode = E('div');
		this.redraw();

		const kinds = [
			[ 'strict', _('Strict: normal + adult and gambling lists') ],
			[ 'unfiltered', _('Unfiltered: no blocking') ],
			[ 'blank', _('Empty group') ]
		];
		// Guest only when there is a network besides the main LAN
		if (this.networks.some(n => n.id != 'lan'))
			kinds.splice(2, 0, [ 'guest', _('Guest network: normal blocking for a whole network') ]);
		const kind = E('select', { 'class': 'cbi-input-select' }, kinds.map(k => E('option', { 'value': k[0] }, k[1])));

		return E([], [
			E('h2', _('Pi-hole groups')),
			E('div', { 'class': 'cbi-map-descr' }, _('Give chosen devices their own blocking, for example stricter lists for children\'s tablets, or none for a work laptop. Devices in no group keep the normal blocking. A device can be in one group; it is recognised by its MAC address, which also covers its IPv6 addresses (a phone set to a new private address after a reset needs to be picked again).')),
			E('div', { 'class': 'cbi-section' }, [
				this.listNode,
				E('div', { 'class': 'ph-row' }, [
					kind,
					button(_('Add group'), 'cbi-button-add', () => this.addGroup(kind.value))
				]),
				E('p', { 'class': 'ph-muted' }, _('Save & Apply saves the groups and applies them to Pi-hole straight away, without a restart. New blocklists are downloaded first.'))
			])
		]);
	}
});

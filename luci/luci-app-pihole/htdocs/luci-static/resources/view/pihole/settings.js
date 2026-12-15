'use strict';
'require view';
'require form';
'require rpc';
'require ui';
'require dom';

// SPDX-License-Identifier: EUPL-1.2
// Services → Pi-hole → Settings: USB storage, and the OpenWrt side of Pi-hole
// (/etc/config/pihole). Pi-hole's own settings (blocklists, upstream servers,
// password) are in its dashboard. Save & Apply restarts Pi-hole through the
// package's reload trigger.

const callUsbStatus = rpc.declare({ object: 'luci.pihole', method: 'usb_status' });
const callUsbRun = rpc.declare({ object: 'luci.pihole', method: 'usb_run', params: [ 'action', 'device' ] });
const callStatus = rpc.declare({ object: 'luci.pihole', method: 'status' });
const callHardware = rpc.declare({ object: 'luci.pihole', method: 'hardware' });

const CSS = `
.ph-log { max-height:22em; overflow:auto; white-space:pre-wrap; font-size:.85em; }
.ph-muted { opacity:.75; font-size:.9em; }
.ph-row { display:flex; flex-wrap:wrap; gap:.5em; align-items:center; }
.ph-note { padding:.6em 1em; border-left:5px solid #d9a000; background:rgba(217,160,0,.15); border-radius:4px; margin:.5em 0; }
.ph-note.bad { border-color:#d0342c; background:rgba(208,52,44,.12); }
`;

// "850 MB", "12.3 GB"
function fmtSize(mb) {
	mb = Number(mb) || 0;
	return mb >= 1024 ? (mb / 1024).toFixed(1) + ' GB' : Math.round(mb) + ' MB';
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

const JOB_TITLES = {
	install: _('Installing USB support'),
	setup: _('Setting up the USB drive'),
	release: _('Stopping using the USB drive'),
	eject: _('Stopping using the USB drive')
};

return view.extend({
	load() {
		return Promise.all([
			callUsbStatus().catch(() => ({})),
			callStatus().catch(() => ({})),
			callHardware().catch(() => ({}))
		]);
	},

	/* ---- USB storage ---- */

	// What the section shows depends on the state: not installed, no drive
	// in use (list of drives), or a drive in use (space and how to stop)
	renderUsb(u) {
		this.usb = u = u || {};
		const body = [];
		const note = (text, bad) => E('div', { 'class': 'ph-note' + (bad ? ' bad' : '') }, text);

		if (u.job_running)
			body.push(E('p', {}, [
				E('em', JOB_TITLES[u.job] || _('A change is running')), ' ',
				E('a', { 'href': '#', 'click': ev => { ev.preventDefault(); this.showJob(u.job); } }, _('Show progress'))
			]));

		if (!u.installed) {
			if (u.state && u.state != 'off')
				body.push(note(_('A USB drive is set up for Pi-hole, but USB support is not installed (for example after a firmware upgrade). Install it to use the drive again.')));
			body.push(E('p', _('Keep the blocklists and query history on a USB drive: much larger blocklists fit, and the history survives restarts (30 days by default). Without the drive, Pi-hole falls back to a copy of the blocklists on the router.')));
			body.push(E('div', { 'class': 'ph-row' }, [
				button(_('Install USB support'), 'cbi-button-action', ui.createHandlerFn(this, 'handleInstall'))
			]));
			body.push(E('p', { 'class': 'ph-muted' }, _('Needs about 1.5 MB of the router\'s flash. Downloaded from OpenWrt\'s and this project\'s package repositories.')));
		}
		else if (u.state == 'off') {
			const drives = (u.drives || []);
			body.push(E('p', _('Choose a drive to keep the blocklists and query history on. The drive is erased and used for Pi-hole only.')));
			if (!drives.length)
				body.push(E('p', { 'class': 'ph-muted' }, _('No USB drive found. Plug one in, wait a few seconds, then click Refresh.')));
			else
				body.push(E('table', { 'class': 'table' }, [
					E('tr', { 'class': 'tr table-titles' }, [
						E('th', { 'class': 'th' }, _('Drive')),
						E('th', { 'class': 'th' }, _('Size')),
						E('th', { 'class': 'th' }, _('Contents')),
						E('th', { 'class': 'th' })
					])
				].concat(drives.map(d => E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td' }, [ d.name || _('USB drive'), E('div', { 'class': 'ph-muted' }, '/dev/' + d.device) ]),
					E('td', { 'class': 'td' }, fmtSize(d.size_mb)),
					E('td', { 'class': 'td' }, d.fs ? (d.fs + (d.label ? ' "' + d.label + '"' : '')) : _('Empty or unknown')),
					E('td', { 'class': 'td right' }, button(_('Erase and use for Pi-hole'), 'cbi-button-negative',
						ui.createHandlerFn(this, 'handleSetup', d)))
				])))));
			body.push(E('div', { 'class': 'ph-row' }, [
				button(_('Refresh'), 'cbi-button-neutral', ui.createHandlerFn(this, 'refreshUsb'))
			]));
		}
		else {
			if (u.state == 'ok')
				body.push(E('p', _('Pi-hole keeps its blocklists and query history on the USB drive %s: %s free of %s.')
					.format(u.device || '', fmtSize(u.free_mb), fmtSize(u.total_mb))));
			else if (u.state == 'missing')
				body.push(note(_('The USB drive is missing. Pi-hole uses the flash copy of its blocklists from before the drive was set up, and blocklist updates are paused. Plug the drive back in: Pi-hole switches back to it within a minute.')));
			else if (u.state == 'readonly')
				body.push(note(_('The USB drive turned read-only after errors. Pi-hole uses the flash copy of its blocklists, and blocklist updates are paused. Check or replace the drive.'), true));
			body.push(E('div', { 'class': 'ph-row' }, [
				button(_('Stop using'), 'cbi-button-neutral', ui.createHandlerFn(this, 'handleRelease', false)),
				button(_('Stop using and eject'), 'cbi-button-action', ui.createHandlerFn(this, 'handleRelease', true))
			]));
			body.push(E('p', { 'class': 'ph-muted' }, _('Stop using: the data moves back to the router. Eject also unmounts the drive, so it can be unplugged safely.')));
		}

		dom.content(this.usbNode, [ E('h3', _('USB storage')) ].concat(body));
	},

	refreshUsb() {
		return callUsbStatus().then(u => this.renderUsb(u));
	},

	run(action, device) {
		return callUsbRun(action, device || '').then(res => {
			if (!res || !res.ok) {
				ui.addNotification(null, E('p', (res && res.error) || _('The request failed')), 'danger');
				return;
			}
			this.showJob(action);
		});
	},

	handleInstall() {
		return confirmAction(_('Install USB support?'),
			_('This installs the drivers for USB drives and ext4, and the formatting tool: about 1.5 MB of flash. It takes a minute.'),
			_('Install'), 'cbi-button-action').then(ok => ok ? this.run('install') : null);
	},

	handleSetup(d) {
		return confirmAction(_('Erase %s?').format(d.name || '/dev/' + d.device),
			_('Everything on this %s drive (/dev/%s) is erased, and it is formatted for Pi-hole only (ext4: Windows and macOS cannot read it). Then Pi-hole stops for about a minute while its blocklists and query history move to the drive.')
				.format(fmtSize(d.size_mb), d.device),
			_('Erase and use'), 'cbi-button-negative').then(ok => ok ? this.run('setup', d.device) : null);
	},

	handleRelease(eject) {
		return confirmAction(eject ? _('Stop using and eject the USB drive?') : _('Stop using the USB drive?'),
			_('Pi-hole copies its blocklists back to the router if they fit; otherwise it uses the copy from before the drive was set up (without allow or block entries made since). The query history moves to RAM if it fits. DNS pauses for a few seconds.')
				+ (eject ? ' ' + _('Then the drive is unmounted and can be unplugged.') : ''),
			eject ? _('Stop and eject') : _('Stop using'), 'cbi-button-action')
			.then(ok => ok ? this.run(eject ? 'eject' : 'release') : null);
	},

	// Progress of a USB job in a dialog, until it finishes
	showJob(action) {
		const log = E('pre', { 'class': 'ph-log' }, _('Starting…'));
		const state = E('p', { 'class': 'spinning' }, _('This can take a few minutes. It keeps running if you close this.'));
		let open = true;
		const close = () => { open = false; ui.hideModal(); this.refreshUsb(); };

		ui.showModal(JOB_TITLES[action] || _('USB storage'), [
			state, log,
			E('div', { 'class': 'right' }, button(_('Close'), 'cbi-button-neutral', close))
		]);

		const step = () => {
			if (!open) return;
			callUsbStatus().then(u => {
				const lines = u.job_log || [];
				if (lines.length) {
					log.textContent = lines.join('\n');
					log.scrollTop = log.scrollHeight;
				}
				if (u.job_running)
					return window.setTimeout(step, 2000);
				state.classList.remove('spinning');
				state.textContent = u.job_ok
					? _('Done.')
					: _('This did not finish. The log above shows why; nothing else was changed.');
				this.renderUsb(u);
			}).catch(() => window.setTimeout(step, 4000));
		};
		window.setTimeout(step, 1500);
	},

	/* ---- What the install detected (read-only) ---- */

	renderHardware(h) {
		if (!h || !h.model)
			return E([]);
		const main = h.main_network
			? h.main_network + (h.main_address ? ' (' + h.main_address + ')' : '')
			: _('not clear');
		const others = h.other_networks || [];
		const row = (name, value) => E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left', 'width': '33%' }, name),
			E('td', { 'class': 'td left' }, [ value ])
		]);
		return E('div', { 'class': 'cbi-section' }, [
			E('h3', _('This router')),
			E('table', { 'class': 'table' }, [
				row(_('Model'), h.model + ' (' + h.arch + ')'),
				row(_('Memory'), fmtSize(h.ram_mb)),
				row(_('Profile'), h.profile == 'small'
					? _('Small: a smaller blocklist, for routers with little memory or flash')
					: _('Full')),
				row(_('Main network'), main),
				others.length ? row(_('Other networks'), others.join(', ')) : ''
			])
		].concat(
			(h.unsupported || []).map(reason => E('div', { 'class': 'ph-note bad' }, [ reason ])),
			E('p', { 'class': 'ph-muted' }, _('Detected when Pi-hole was installed or updated. After a hardware or network change, run "/usr/libexec/pihole/detect apply --again" on the router.'))
		));
	},

	render(data) {
		const usb = data[0], status = data[1] || {};
		document.head.appendChild(E('style', {}, CSS));
		this.usbNode = E('div', { 'class': 'cbi-section' });
		this.renderUsb(usb);
		const onUsb = usb && usb.state && usb.state != 'off';

		const m = new form.Map('pihole', _('Pi-hole settings'),
			_('Save & Apply restarts Pi-hole, so DNS pauses for a few seconds. Blocklists, upstream DNS servers and the dashboard password are set in the Pi-hole dashboard.'));

		// Several titled groups of the same "main" section
		const group = (title, descr) => {
			const s = m.section(form.NamedSection, 'main', 'pihole', title, descr);
			s.anonymous = true;
			s.addremove = false;
			return s;
		};
		const flag = (s, name, title, descr) => {
			const o = s.option(form.Flag, name, title, descr);
			o.default = '1';
			o.rmempty = false;
			return o;
		};

		let s = group(_('Pi-hole and failsafe'));
		flag(s, 'enabled', _('Pi-hole on'),
			_('Off: the router answers DNS itself and nothing is blocked. You can also switch this on the Overview page.'));
		flag(s, 'failsafe', _('DNS failsafe'),
			_('If Pi-hole stops answering for 3 minutes, the router answers DNS (without blocking) so the internet keeps working, and hands DNS back once Pi-hole recovers. Recommended.'));

		s = group(_('Privacy and security'));
		flag(s, 'force_dns', _('Send all devices through Pi-hole'),
			_('Devices set to use another DNS server (e.g. 8.8.8.8) are redirected to Pi-hole, and encrypted DNS that would bypass it (DNS over TLS, known DNS-over-HTTPS servers) is blocked.'));
		flag(s, 'encrypted_dns', _('Encrypt DNS to the internet'),
			_('Pi-hole asks Quad9 and Cloudflare over HTTPS, so your internet provider cannot read which sites you look up.'));
		flag(s, 'dnssec', _('DNSSEC'),
			_('Reject DNS answers whose signatures do not check out (protects against forged answers).'));
		// Only where this CPU family has a recorded list of system calls
		if (status.seccomp_available)
			flag(s, 'seccomp', _('Restrict system calls (seccomp)'),
				_('Pi-hole may only make the system calls it was seen to need. If it hits one that is not on the list, it is stopped and the DNS failsafe keeps the internet working; "dmesg | grep type=1326" on the router names the call. Turn this off if Pi-hole keeps stopping, and please report the call.'));

		s = group(_('Dashboard access'));
		flag(s, 'web_https', _('HTTPS'),
			_('Serve the dashboard over HTTPS on port 8443; the HTTP port forwards to it. The certificate is self-signed, so the browser warns once.'));
		let o = s.option(form.Value, 'web_port', _('HTTP port'),
			_('Not 80 or 443: LuCI uses those. Change it only if another service needs 8080.'));
		o.datatype = 'and(port,min(1024))';
		o.placeholder = '8080';
		o.rmempty = true;
		o.validate = (section, value) => (value == '80' || value == '443')
			? _('Ports 80 and 443 belong to LuCI') : true;
		flag(s, 'web_lan_only', _('Only from the LAN'),
			_('The dashboard answers only on the router\'s LAN address. Off: it also answers on the router\'s other addresses (the firewall still blocks the internet side).'));

		s = group(_('History and updates'));
		if (onUsb) {
			o = s.option(form.Value, 'usb_history_days', _('Days of query history'),
				_('Kept on the USB drive. More days need more space and make searches in the dashboard slower.'));
			o.datatype = 'range(1,365)';
			o.placeholder = '30';
			o.rmempty = true;
		}
		o = s.option(form.Value, 'query_db_days', onUsb ? _('Days of query history without the USB drive') : _('Days of query history'),
			_('Kept in RAM and cleared when the router restarts. More days use more memory.'));
		o.datatype = 'range(1,30)';
		o.placeholder = '1';
		o.rmempty = true;
		flag(s, 'update_notice', _('Tell me about updates'),
			_('Check once a day for a newer Pi-hole package and show it on the Overview page and in the dashboard.'));

		// USB storage goes above the option groups, the router's facts below
		return m.render().then(node => {
			node.insertBefore(this.usbNode, node.querySelector('.cbi-section'));
			node.appendChild(this.renderHardware(data[2]));
			return node;
		});
	}
});

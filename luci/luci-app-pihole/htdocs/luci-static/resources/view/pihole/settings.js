'use strict';
'require view';
'require form';

// SPDX-License-Identifier: EUPL-1.2
// Services → Pi-hole → Settings: the OpenWrt side of Pi-hole (/etc/config/pihole).
// Pi-hole's own settings (blocklists, upstream servers, password) are in its
// dashboard. Save & Apply restarts Pi-hole through the package's reload trigger.

return view.extend({
	render() {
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
		o = s.option(form.Value, 'query_db_days', _('Days of query history'),
			_('Kept in RAM and cleared when the router restarts. More days use more memory.'));
		o.datatype = 'range(1,30)';
		o.placeholder = '1';
		o.rmempty = true;
		flag(s, 'update_notice', _('Tell me about updates'),
			_('Check once a day for a newer Pi-hole package and show it on the Overview page and in the dashboard.'));

		return m.render();
	}
});

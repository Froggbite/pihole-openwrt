'use strict';
'require baseclass';
'require ui';

// SPDX-License-Identifier: EUPL-1.2

function button(label, cls, handler) {
	return E('button', { 'class': 'cbi-button ' + cls, 'click': handler }, label);
}

return baseclass.extend({
	button,
	fmtNumber(n) { return n != null ? Number(n).toLocaleString() : '–'; },
	fmtSize(mb) {
		mb = Number(mb) || 0;
		return mb >= 1024 ? (mb / 1024).toFixed(1) + ' GB' : Math.round(mb) + ' MB';
	},
	confirmAction(title, text, okLabel, okClass) {
		return new Promise(resolve => {
			const close = answer => { ui.hideModal(); resolve(answer); };
			ui.showModal(title, [ E('p', text), E('div', { 'class': 'right' }, [
				button(_('Cancel'), 'cbi-button-neutral', () => close(false)), ' ',
				button(okLabel, okClass, () => close(true))
			]) ]);
		});
	},
	progress(load, options) {
		const log = E('pre', { 'class': 'ph-log' }, _('Starting…'));
		const state = E('p', { 'class': 'spinning' }, options.message);
		let open = true;
		const close = () => { open = false; ui.hideModal(); if (options.close) options.close(); };
		const step = () => {
			if (!open) return;
			load().then(st => {
				if (!open) return;
				const lines = st[options.log || 'gravity_log'] || [];
				if (lines.length) {
					log.textContent = lines.join('\n');
					log.scrollTop = log.scrollHeight;
				}
				if (st[options.running || 'gravity_running']) return window.setTimeout(step, 2000);
				state.classList.remove('spinning');
				state.textContent = options.result ? options.result(st) : lines.some(l => /\bDone\.?$/.test(l)) ? options.done(st)
					: _('The update did not finish. The log above shows where it stopped.');
				if (options.finish) options.finish(st);
			}).catch(() => { if (open) window.setTimeout(step, 4000); });
		};
		ui.showModal(options.title || _('Updating blocklists'), [ state, log,
			E('div', { 'class': 'right' }, button(_('Close'), 'cbi-button-neutral', close)) ]);
		window.setTimeout(step, options.delay);
	}
});

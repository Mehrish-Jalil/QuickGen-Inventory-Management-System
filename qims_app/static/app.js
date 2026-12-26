'use strict';
/* QIMS interface. One file, no libraries, so it runs offline. */

// ---------------------------------------------------------------- helpers
const $ = (s, el = document) => el.querySelector(s);
const $$ = (s, el = document) => [...el.querySelectorAll(s)];
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const slug = s => String(s).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
const pad = n => String(n).padStart(2, '0');
const isoDate = d => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const todayISO = () => isoDate(new Date());
const inDays = n => { const d = new Date(); d.setDate(d.getDate() + n); return isoDate(d); };
const money = v => (v === null || v === undefined || v === '') ? '' : 'Rs ' + Number(v).toLocaleString('en-US', { maximumFractionDigits: 2 });
const num = v => Number(v).toLocaleString('en-US');
const debounce = (fn, ms) => { let t; return (...a) => { clearTimeout(t); t = setTimeout(() => fn(...a), ms); }; };

const state = { user: null, caps: [], lookups: null, drawerTag: null, view: null, reload: null };
const can = c => state.caps.includes(c);

class ApiError extends Error { constructor(m, status, data) { super(m); this.status = status; this.data = data; } }

async function api(path, body, method) {
  const init = { method: method || (body !== undefined ? 'POST' : 'GET'), headers: {} };
  if (body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
  let res;
  try { res = await fetch(path, init); }
  catch (e) { throw new ApiError('Cannot reach the QIMS server. Is it still running?', 0); }
  const data = await res.json().catch(() => null);
  if (res.status === 401 && !path.startsWith('/api/login')) { showLogin(); throw new ApiError('Please log in.', 401, data); }
  if (!res.ok) throw new ApiError((data && data.error) || 'Something went wrong.', res.status, data);
  return data;
}

// ---------------------------------------------------------------- formatting
const LABELS = {
  Asset_Tag: 'Asset tag', Serial_No: 'Serial no.', Item_Name: 'Item', Category_Name: 'Category', Current_Location: 'Location',
  Current_Project: 'Project', Current_Holder: 'Held by', Source_Type: 'Source', Employee_Name: 'Employee', Project_Name: 'Project',
  Quantity_Available: 'Available', Quantity_Received: 'Received', Days_Overdue: 'Days overdue', Days_Left: 'Days left',
  Asset_Condition: 'Condition', Return_Condition: 'Condition on return', Return_Notes: 'Notes', Warranty_Date: 'Warranty ends',
  Expected_Return_Date: 'Due back', Receipt_Line_ID: 'Line', Receipt_ID: 'Receipt', Item_Types: 'Item types', Assets_Here: 'Assets here',
  Party_Name: 'Name', Contact_Person: 'Contact person', Room_Name: 'Room', Is_Active: 'Active', Has_Login: 'Has login',
  Role_Name: 'Role', Total_Cost: 'Total cost', Assets_Now: 'Assets now', Stock_Lines: 'Stock lines', Line_Count: 'Lines',
  Action_Time: 'Time', Database_Username: 'Database user', Table_Name: 'Table', Record_ID: 'Record', Log_ID: 'Log',
  Disposition_Type: 'Outcome', Disposition_Date: 'Date', Incident_Type: 'Type', Incident_Date: 'Date', Last_Holder: 'Last holder',
  Reported_By: 'Reported by', Moved_By: 'Moved by', Issued_By: 'Issued by', Assets_Used: 'Assets used', Unit_Acquisition_Cost: 'Unit cost',
  Resale_Allowed: 'Resale', Quantity_Held: 'Held', Repair_Date: 'Date', Line_Type: 'Type', Provider: 'Supplier',
  Usage_Purpose: 'Purpose', Assignment_Date: 'Allocated', Removal_Date: 'Removed', Asset_Status: 'Asset status'
};
const label = k => LABELS[k] || k.replace(/_/g, ' ').replace(/^./, c => c.toUpperCase()).replace(/\bid\b/i, 'ID');
const fmtDate = v => (v ? String(v).slice(0, 10) : '');
const dash = '<span class="dim">&ndash;</span>';
const statusTag = s => s ? `<span class="tag s-${slug(s)}">${esc(s)}</span>` : dash;
const tagBtn = t => t ? `<button type="button" class="taglink" data-asset="${esc(t)}">${esc(t)}</button>` : dash;

function cell(k, v, row) {
  if (v === null || v === undefined || v === '') return dash;
  if (k === 'Asset_Tag') return tagBtn(v);
  if (k === 'Item' && row && row.Line_Type === 'Asset') return tagBtn(v);
  if (k === 'Status' || k === 'Asset_Status' || k === 'Disposition_Type') return statusTag(v);
  if (/(^|_)Date$|^Day$|^Warranty|^Expected_Return|^Start|^Expected_End|^Actual_End/.test(k)) return esc(fmtDate(v));
  if (k === 'Action_Time') return esc(String(v).slice(0, 16));
  if (/Cost|Price|Revenue|Profit/.test(k)) { const n = Number(v); return `<span class="${n < 0 ? 'neg' : ''}">${money(v)}</span>`; }
  if (k === 'Days_Overdue') return Number(v) > 0 ? `<span class="danger">${v} days</span>` : esc(v);
  if (k === 'Days_Left') { const n = Number(v); return `<span class="${n < 0 ? 'danger' : n <= 30 ? 'warn' : ''}">${n < 0 ? Math.abs(n) + ' days late' : n + ' days'}</span>`; }
  if (['Resale_Allowed', 'Is_Active', 'Has_Login'].includes(k)) return Number(v) ? 'Yes' : 'No';
  if (typeof v === 'number') return esc(num(v));
  return esc(v);
}

/** cols: array of key strings or {k, l, f(row)->html, cls}. */
function table(rows, cols, opts = {}) {
  if (!rows || !rows.length) return `<div class="tablewrap"><div class="empty"><strong>${esc(opts.emptyTitle || 'Nothing here yet')}</strong>${esc(opts.empty || '')}</div></div>`;
  const cs = cols.map(c => typeof c === 'string' ? { k: c } : c);
  const head = cs.map(c => `<th class="${c.cls || (typeof rows[0][c.k] === 'number' && !/ID$/.test(c.k) ? 'num' : '')}">${esc(c.l ?? label(c.k))}</th>`).join('');
  const body = rows.map((r, i) => `<tr${opts.rowAttr ? ' class="click" ' + opts.rowAttr(r, i) : ''}>` + cs.map(c => {
    const cls = c.cls || (typeof r[c.k] === 'number' && !/ID$/.test(c.k) ? 'num' : '');
    return `<td class="${cls}">${c.f ? c.f(r, i) : cell(c.k, r[c.k], r)}</td>`;
  }).join('') + '</tr>').join('');
  return `<div class="tablewrap"><table><thead><tr>${head}</tr></thead><tbody>${body}</tbody></table></div>`;
}
const autoCols = rows => rows && rows.length ? Object.keys(rows[0]) : [];

function pager(page, total, size) {
  const pages = Math.max(1, Math.ceil(total / size));
  const from = total ? (page - 1) * size + 1 : 0, to = Math.min(total, page * size);
  return `<div class="pager"><span>${total ? `Showing ${from} to ${to} of ${num(total)}` : 'No results'}</span>
    <span><button class="btn small" data-page="${page - 1}" ${page <= 1 ? 'disabled' : ''}>Previous</button>
    <span style="margin:0 .6rem">Page ${page} of ${pages}</span>
    <button class="btn small" data-page="${page + 1}" ${page >= pages ? 'disabled' : ''}>Next</button></span></div>`;
}

// ---------------------------------------------------------------- toasts
function toast(message, sql, bad) {
  const el = document.createElement('div');
  el.className = 'toast' + (bad ? ' bad' : '');
  el.setAttribute('role', bad ? 'alert' : 'status');
  el.innerHTML = `<div>${esc(message)}</div>` + (sql && sql.length ? `<details><summary>SQL that ran (${sql.length})</summary><pre>${esc(sql.join('\n\n'))}</pre></details>` : '');
  $('#toasts').appendChild(el);
  const t = setTimeout(() => el.remove(), bad ? 8000 : 7000);
  el.addEventListener('click', e => { if (e.target.tagName !== 'SUMMARY' && e.target.tagName !== 'PRE') { clearTimeout(t); el.remove(); } });
}

// ---------------------------------------------------------------- modals and forms
let modalEl = null;
function closeModal() { if (modalEl) { modalEl.remove(); modalEl = null; } }
function openModal(title, bodyHtml, footHtml, wide) {
  closeModal();
  const o = document.createElement('div');
  o.className = 'overlay';
  o.innerHTML = `<div class="modal${wide ? ' wide' : ''}" role="dialog" aria-modal="true" aria-label="${esc(title)}">
    <header><h2>${esc(title)}</h2><button class="x" type="button" aria-label="Close">&times;</button></header>
    <div class="mbody">${bodyHtml}</div>${footHtml ? `<div class="mfoot">${footHtml}</div>` : ''}</div>`;
  o.addEventListener('mousedown', e => { if (e.target === o) closeModal(); });
  $('.x', o).onclick = closeModal;
  $('#modalHost').appendChild(o);
  modalEl = o;
  const first = $('input:not([type=hidden]),select,textarea', o); if (first) first.focus();
  return o;
}
document.addEventListener('keydown', e => {
  if (e.key !== 'Escape') return;
  if (modalEl) closeModal(); else if (state.drawerTag) closeDrawer();
});

function showError(box, e) {
  box.hidden = false;
  const raw = e.data && e.data.db_message && e.data.db_message !== e.message ? `<small>Database said: ${esc(e.data.db_message)}</small>` : '';
  box.innerHTML = esc(e.message) + raw;
}

/** Run a save action from a modal: handles busy state, errors, toast and refresh. */
async function submitFlow(btn, errBox, fn) {
  btn.disabled = true; errBox.hidden = true;
  try {
    const r = await fn();
    closeModal();
    toast((r && r.message) || 'Saved.', r && r.sql);
    await refreshAll();
    return r;
  } catch (e) {
    if (e.status !== 401) showError(errBox, e);
  } finally { btn.disabled = false; }
}

function fieldHtml(f) {
  const id = 'f_' + f.name, req = f.req ? ' required' : '', v = f.value ?? '';
  let ctl;
  if (f.type === 'select') {
    const opts = (f.options || []).map(o => `<option value="${esc(o.v)}"${String(o.v) === String(v) ? ' selected' : ''}>${esc(o.l)}</option>`).join('');
    ctl = `<select id="${id}" name="${f.name}"${req}>${f.blank !== false && !f.req ? '<option value="">None</option>' : ''}${f.req && !v ? '<option value="" disabled selected>Choose...</option>' : ''}${opts}</select>`;
  } else if (f.type === 'textarea') ctl = `<textarea id="${id}" name="${f.name}"${req}>${esc(v)}</textarea>`;
  else if (f.type === 'checkbox') return `<div class="field ${f.full ? 'full' : ''}"><label class="checks" style="font-weight:600"><input type="checkbox" id="${id}" name="${f.name}"${f.value ? ' checked' : ''}> ${esc(f.label)}</label>${f.hint ? `<span class="hint">${esc(f.hint)}</span>` : ''}</div>`;
  else if (f.type === 'checks') {
    return `<div class="field ${f.full ? 'full' : ''}"><span class="lab">${esc(f.label)}</span><div class="checks">${f.options.map(o => `<label><input type="checkbox" name="${f.name}" value="${esc(o.v)}"${(f.value || []).includes(o.v) ? ' checked' : ''}> ${esc(o.l)}</label>`).join('')}</div>${f.hint ? `<span class="hint">${esc(f.hint)}</span>` : ''}</div>`;
  } else ctl = `<input id="${id}" name="${f.name}" type="${f.type || 'text'}" value="${esc(v)}"${req}${f.min !== undefined ? ` min="${f.min}"` : ''}${f.step ? ` step="${f.step}"` : ''}${f.placeholder ? ` placeholder="${esc(f.placeholder)}"` : ''}${f.autocomplete ? ` autocomplete="${f.autocomplete}"` : ''}>`;
  return `<div class="field ${f.full ? 'full' : ''}"><label for="${id}">${esc(f.label)}</label>${ctl}${f.hint ? `<span class="hint">${esc(f.hint)}</span>` : ''}</div>`;
}
function readForm(form, fields) {
  const out = {};
  for (const f of fields) {
    if (f.type === 'checkbox') out[f.name] = form.elements[f.name].checked;
    else if (f.type === 'checks') out[f.name] = $$(`input[name="${f.name}"]:checked`, form).map(i => i.value);
    else out[f.name] = form.elements[f.name].value;
  }
  return out;
}
/** Simple form in a modal. run(values) must return the api() promise. */
function formModal({ title, intro, fields, submit = 'Save', run, wide }) {
  const grid = fields.length > 2 || wide ? 'grid2' : '';
  const o = openModal(title, `<form id="mf" novalidate>${intro ? `<p class="muted" style="margin-bottom:1rem">${intro}</p>` : ''}
      <div class="${grid}" style="display:${grid ? 'grid' : 'flex'};flex-direction:column;gap:.9rem 1rem">${fields.map(fieldHtml).join('')}</div>
      <div class="err" id="merr" hidden style="margin-top:1rem" role="alert"></div></form>`,
    `<button class="btn" type="button" id="mcancel">Cancel</button><button class="btn primary" type="submit" form="mf" id="msave">${esc(submit)}</button>`);
  const form = $('#mf', o);
  $('#mcancel', o).onclick = closeModal;
  form.onsubmit = e => {
    e.preventDefault();
    if (!form.checkValidity()) { form.reportValidity(); return; }
    submitFlow($('#msave', o), $('#merr', o), () => run(readForm(form, fields)));
  };
  return o;
}
function confirmModal({ title, text, confirm = 'Confirm', danger, run }) {
  const o = openModal(title, `<p>${text}</p><div class="err" id="merr" hidden style="margin-top:1rem"></div>`,
    `<button class="btn" id="mcancel">Cancel</button><button class="btn ${danger ? 'danger' : 'primary'}" id="msave">${esc(confirm)}</button>`);
  $('#mcancel', o).onclick = closeModal;
  $('#msave', o).onclick = () => submitFlow($('#msave', o), $('#merr', o), run);
}

// ---------------------------------------------------------------- data and refresh
async function loadLookups() { state.lookups = await api('/api/lookups'); }
async function refreshAll() {
  try { await loadLookups(); } catch (e) { /* the view will show its own error */ }
  if (state.reload) await state.reload();
  if (state.drawerTag) await openAsset(state.drawerTag, true);
}
const L = () => state.lookups;
const optList = (rows, v, l) => rows.map(r => ({ v: r[v], l: typeof l === 'function' ? l(r) : r[l] }));
const employeeOpts = () => optList(L().employees, 'Employee_ID', r => `${r.Employee_Name} (${r.Department})`);
const locationOpts = () => optList(L().locations, 'Location_ID', 'Label');
const projectOpts = (open) => optList(L().projects.filter(p => !open || ['Planned', 'Ongoing', 'On Hold'].includes(p.Status)), 'Project_ID', 'Project_Name');
const partyOpts = role => optList(L().parties.filter(p => !role || (p.Roles || '').split(',').includes(role)), 'Party_ID', 'Party_Name');

// ---------------------------------------------------------------- shell, nav, router
const NAV = [
  { id: 'dashboard', label: 'Dashboard', render: vDashboard },
  { group: 'Daily work' },
  { id: 'assets', label: 'Assets', render: vAssets },
  { id: 'issue', label: 'Issue and return', cap: 'operate', render: vIssue },
  { id: 'moves', label: 'Room moves', cap: 'operate', render: vMoves },
  { id: 'incidents', label: 'Incidents and repairs', cap: 'operate', render: vIncidents },
  { group: 'Stock and projects' },
  { id: 'receiving', label: 'Receiving', cap: 'receive', render: vReceiving },
  { id: 'stock', label: 'Bulk stock', render: vStock },
  { id: 'projects', label: 'Projects', render: vProjects },
  { group: 'Closing out' },
  { id: 'sales', label: 'Sales', cap: 'sell', render: vSales },
  { id: 'returns', label: 'Returns to owner', cap: 'dispose', render: vDispositions },
  { group: 'Insight' },
  { id: 'reports', label: 'Reports', render: vReports },
  { group: 'Setup', cap: 'master' },
  { id: 'master', label: 'Master data', cap: 'master', render: vMaster },
  { group: 'Administration', cap: 'users' },
  { id: 'users', label: 'Users', cap: 'users', render: vUsers },
  { id: 'audit', label: 'Audit log', cap: 'audit', render: vAudit },
  { id: 'console', label: 'SQL console', cap: 'console', render: vConsole },
  { id: 'rules', label: 'Rule tests', cap: 'rules', render: vRules },
];
const visibleNav = () => NAV.filter(n => !n.cap || can(n.cap));

function buildNav() {
  $('#nav').innerHTML = visibleNav().map(n => n.group ? `<div class="nav-group">${esc(n.group)}</div>` : `<a href="#/${n.id}" data-nav="${n.id}">${esc(n.label)}</a>`).join('');
}
function parseHash() {
  const raw = location.hash.replace(/^#\/?/, ''), [path, qs] = raw.split('?');
  const [id, arg] = path.split('/');
  return { id: id || 'dashboard', arg, params: new URLSearchParams(qs || '') };
}
async function route() {
  if (!state.user) return;
  const { id, arg, params } = parseHash();
  const item = visibleNav().find(n => n.id === id) || visibleNav()[0];
  $$('#nav a').forEach(a => a.removeAttribute('aria-current'));
  const link = $(`#nav a[data-nav="${item.id}"]`); if (link) link.setAttribute('aria-current', 'page');
  $('#side').classList.remove('open');
  const view = $('#view');
  const draw = async () => {
    try { await item.render(view, { arg, params }); }
    catch (e) { if (e.status !== 401) view.innerHTML = `<div class="err" role="alert">${esc(e.message)}${e.data && e.data.db_message ? `<small>${esc(e.data.db_message)}</small>` : ''}</div>`; }
  };
  state.view = item.id; state.reload = draw;
  view.innerHTML = '<p class="muted">Loading...</p>';
  await draw();
}
window.addEventListener('hashchange', route);

function head(title, sub, actions) {
  return `<div class="vhead"><div><h1>${esc(title)}</h1>${sub ? `<p class="sub">${esc(sub)}</p>` : ''}</div><div class="vact">${actions || ''}</div></div>`;
}
function tabs(items, current) {
  return `<div class="tabs" role="tablist">${items.map(t => `<button role="tab" data-tab="${t.id}" aria-selected="${t.id === current}">${esc(t.label)}</button>`).join('')}</div>`;
}

// global click handling: asset links, page jumps
document.addEventListener('click', e => {
  const a = e.target.closest('[data-asset]');
  if (a) { e.preventDefault(); openAsset(a.dataset.asset); }
});

// ---------------------------------------------------------------- login / logout
function showLogin() {
  state.user = null; state.caps = []; state.drawerTag = null;
  $('#app').hidden = true; $('#login').hidden = false;
  closeModal(); $('#drawerHost').innerHTML = '';
  api('/api/health').then(h => { $('#dbstate').className = 'dbstate'; $('#dbstate').textContent = `Connected to ${h.database} on ${h.version}`; })
    .catch(e => { $('#dbstate').className = 'dbstate bad'; $('#dbstate').textContent = e.message; });
}
async function enter(me) {
  state.user = me.user; state.caps = me.caps;
  $('#login').hidden = true; $('#app').hidden = false;
  $('#uName').textContent = me.user.name; $('#uRole').textContent = me.user.role;
  buildNav();
  await loadLookups();
  if (!location.hash) location.hash = '#/dashboard';
  await route();
}
$('#loginForm').onsubmit = async e => {
  e.preventDefault();
  const box = $('#loginErr'); box.hidden = true;
  try { await enter(await api('/api/login', { username: $('#lu').value, password: $('#lp').value })); $('#lp').value = ''; }
  catch (err) { showError(box, err); }
};
$$('.demo-list button').forEach(b => b.onclick = () => { $('#lu').value = b.dataset.u; $('#lp').value = 'demo123'; $('#lp').focus(); });
$('#logout').onclick = async () => { await fetch('/api/logout', { method: 'POST' }); location.hash = ''; showLogin(); };
$('#menu').onclick = () => $('#side').classList.toggle('open');
$('#jump').onsubmit = e => { e.preventDefault(); const q = $('#jumpQ').value.trim(); if (q) { location.hash = '#/assets?q=' + encodeURIComponent(q); $('#jumpQ').value = ''; } };

async function boot() {
  try { await enter(await api('/api/me')); }
  catch (e) { if (e.status === 401 || e.status === 0 || e.status === 503) showLogin(); else showLogin(); }
}

// ================================================================ DASHBOARD
const STATUS_ORDER = ['Available', 'Assigned', 'Checked Out', 'Under Maintenance', 'Sold', 'Returned to Owner', 'Retired'];

async function vDashboard(view) {
  const d = await api('/api/dashboard');
  const by = Object.fromEntries(d.status.map(s => [s.Status, s.n]));
  const total = d.kpis.total_assets;
  const segs = STATUS_ORDER.filter(s => by[s]);
  const rows = (items, fn, none) => items.length ? items.map(fn).join('') : `<div class="none">${none}</div>`;
  const maxCat = Math.max(1, ...d.categories.map(c => Number(c.n)));
  view.innerHTML = `
    <section class="hero">
      <h1>Where everything is</h1>
      <p class="sub">${num(total)} assets tracked. ${by['Checked Out'] || 0} are out with staff, ${by['Under Maintenance'] || 0} are in repair and ${by['Available'] || 0} are free to allocate.</p>
      ${total ? `<div class="statusbar" role="list">${segs.map(s => `<a role="listitem" class="seg-${slug(s)}" style="flex:${by[s]}" href="#/assets?status=${encodeURIComponent(s)}" title="${esc(s)}: ${by[s]}">${by[s]}</a>`).join('')}</div>
      <ul class="legend">${segs.map(s => `<li><i class="seg-${slug(s)}"></i><a href="#/assets?status=${encodeURIComponent(s)}">${esc(s)}</a> <b>${by[s]}</b></li>`).join('')}</ul>` : '<div class="empty"><strong>No assets yet</strong>Receive items to start tracking them.</div>'}
    </section>
    <div class="queues">
      <section class="queue"><h3>Overdue items <span>${d.kpis.overdue} not returned on time</span></h3>
        ${rows(d.overdue, r => `<div class="row"><div>${tagBtn(r.Asset_Tag)} ${esc(r.Item_Name)}<small>${esc(r.Employee_Name)}, ${esc(r.Department)}</small></div><div class="r danger">${r.Days_Overdue} days<small>due ${esc(fmtDate(r.Due_Date))}</small></div></div>`, 'Everything issued is back on time.')}
      </section>
      <section class="queue"><h3>Borrowed items going back <span>${d.kpis.borrowed_soon} within 30 days</span></h3>
        ${rows(d.borrowed, r => `<div class="row"><div>${tagBtn(r.Asset_Tag)} ${esc(r.Item_Name)}<small>Owner: ${esc(r.Owner)} (${esc(r.Source_Type)})</small></div><div class="r ${r.Days_Left < 0 ? 'danger' : r.Days_Left <= 30 ? 'warn' : ''}">${r.Days_Left < 0 ? Math.abs(r.Days_Left) + ' days late' : r.Days_Left + ' days'}<small>${esc(fmtDate(r.Expected_Return_Date))}</small></div></div>`, 'Nothing borrowed is due back soon.')}
      </section>
      <section class="queue"><h3>Warranties ending <span>${d.kpis.warranty} in the next 90 days</span></h3>
        ${rows(d.warranty, r => `<div class="row"><div>${tagBtn(r.Asset_Tag)} ${esc(r.Item_Name)}</div><div class="r ${r.Days_Left <= 30 ? 'warn' : ''}">${r.Days_Left} days<small>${esc(fmtDate(r.Warranty_Date))}</small></div></div>`, 'No warranty ends in the next 90 days.')}
      </section>
      <section class="queue"><h3>Bulk stock running low <span>under 30% left</span></h3>
        ${rows(d.low_stock, r => `<div class="row"><div>${esc(r.Item_Name)}<small>${esc(r.Source_Type)}</small></div><div class="r danger">${r.Quantity_Available} of ${r.Quantity_Received}</div></div>`, 'All bulk stock is above 30%.')}
      </section>
      <section class="queue"><h3>Assets by category <span>still with QuickGen</span></h3>
        <div class="bars">${d.categories.map(c => `<div class="bar"><span>${esc(c.Category_Name)}</span><div><i style="width:${Math.round(Number(c.n) / maxCat * 100)}%"></i></div><b>${c.n}</b></div>`).join('') || '<div class="none">No categories yet.</div>'}</div>
      </section>
      ${can('operate') ? `<section class="queue"><h3>Recent activity</h3>
        ${rows(d.activity, r => `<div class="row"><div>${esc(r.What)}<small>${esc(r.Details)}</small></div><div class="r">${esc(fmtDate(r.Day))}</div></div>`, 'No movements recorded yet.')}</section>` : ''}
    </div>`;
}

// ================================================================ ASSETS
async function vAssets(view, { params }) {
  let page = 1;
  const f = { q: params.get('q') || '', status: params.get('status') || '', category: '', location: '' };
  const actions = can('receive') ? '<a class="btn primary" href="#/receiving">Receive items</a>' : '';
  view.innerHTML = head('Assets', 'Every tagged item QuickGen owns, borrows or holds for a client.', actions) + `
    <div class="filters">
      <input type="search" id="fq" placeholder="Search tag, serial, item, project or person" value="${esc(f.q)}" aria-label="Search assets">
      <select id="fs" aria-label="Status"><option value="">All statuses</option>${STATUS_ORDER.map(s => `<option${s === f.status ? ' selected' : ''}>${s}</option>`).join('')}</select>
      <select id="fc" aria-label="Category"><option value="">All categories</option>${L().categories.map(c => `<option>${esc(c.Category_Name)}</option>`).join('')}</select>
      <select id="fl" aria-label="Location"><option value="">All locations</option>${L().locations.map(c => `<option>${esc(c.Label)}</option>`).join('')}</select>
    </div><div id="tbl"></div>`;
  async function load() {
    const r = await api('/api/assets?' + new URLSearchParams({ ...f, page }));
    $('#tbl').innerHTML = table(r.rows, ['Asset_Tag', 'Item_Name', 'Category_Name', 'Status', 'Current_Location', 'Current_Project', 'Current_Holder', 'Source_Type'],
      { rowAttr: row => `data-asset="${esc(row.Asset_Tag)}"`, emptyTitle: 'No assets match', empty: 'Clear a filter or try a different search.' }) + pager(r.page, r.total, r.size);
    $$('[data-page]', view).forEach(b => b.onclick = () => { page = Number(b.dataset.page); load(); });
  }
  const bind = (id, key) => $(id).addEventListener(key === 'q' ? 'input' : 'change', debounce(e => { f[key] = e.target.value; page = 1; load(); }, key === 'q' ? 250 : 0));
  bind('#fq', 'q'); bind('#fs', 'status'); bind('#fc', 'category'); bind('#fl', 'location');
  await load();
}

// ---------------------------------------------------------------- asset drawer
function closeDrawer() { state.drawerTag = null; $('#drawerHost').innerHTML = ''; }
async function openAsset(tag, quiet) {
  state.drawerTag = tag;
  const host = $('#drawerHost');
  if (!quiet) host.innerHTML = `<div class="scrim"></div><aside class="drawer" role="dialog" aria-label="Asset ${esc(tag)}"><div class="body"><p class="muted">Loading ${esc(tag)}...</p></div></aside>`;
  let r;
  try { r = await api('/api/assets/' + encodeURIComponent(tag)); }
  catch (e) { closeDrawer(); if (e.status !== 401) toast(e.message, null, true); return; }
  if (state.drawerTag !== tag) return;
  const a = r.asset, final = ['Sold', 'Returned to Owner', 'Retired'].includes(a.Status);
  const btn = (id, text, cls = '') => `<button class="btn small ${cls}" data-do="${id}">${text}</button>`;
  const acts = [];
  if (can('operate') && a.Status === 'Assigned') acts.push(btn('issue', 'Issue to employee', 'primary'));
  if (can('operate') && a.Status === 'Checked Out') acts.push(btn('return', 'Record return', 'primary'));
  if (can('allocate') && a.Status === 'Available' && !a.Project_ID) acts.push(btn('allocate', 'Allocate to project', 'primary'));
  if (can('operate') && !final) acts.push(btn('move', 'Move to another room'));
  if (can('operate') && !final && a.Status !== 'Checked Out') acts.push(btn('repair', 'Record repair'));
  if (can('operate')) acts.push(btn('incident', 'Report incident'));
  if (can('allocate') && a.Project_ID && a.Status !== 'Checked Out' && !final) acts.push(btn('remove', 'Remove from project'));
  if (can('master')) acts.push(btn('edit', 'Edit details'));
  const fact = (k, v) => `<div><dt>${k}</dt><dd>${v || dash}</dd></div>`;
  host.innerHTML = `<div class="scrim" id="scrim"></div><aside class="drawer" role="dialog" aria-label="Asset ${esc(tag)}">
    <header><div><div class="tagname">${esc(a.Asset_Tag)}</div><div style="margin-top:.2rem">${esc(a.Item_Name)}</div><div style="margin-top:.5rem">${statusTag(a.Status)}</div></div><button class="x" id="dx" aria-label="Close">&times;</button></header>
    <div class="body">
      <div class="actions">${acts.join('') || '<span class="muted">No actions available for your role or this status.</span>'}</div>
      <dl class="facts">
        ${fact('Location', esc(a.Location))}
        ${fact('Project', esc(a.Project_Name))}
        ${fact('Held by', a.Holder ? `${esc(a.Holder)}<br><small class="muted">due ${esc(fmtDate(a.Due_Date))}</small>` : '')}
        ${fact('Category', esc(a.Category_Name))}
        ${fact('Maker', esc(a.Manufacturer))}
        ${fact('Serial no.', esc(a.Serial_No))}
        ${fact('Condition', esc(a.Asset_Condition))}
        ${fact('Warranty ends', esc(fmtDate(a.Warranty_Date)))}
        ${fact('Source', `${esc(a.Source_Type)} from ${esc(a.Provider)}`)}
        ${fact('Owner', a.Owner ? esc(a.Owner) + (a.Expected_Return_Date ? `<br><small class="muted">back by ${esc(fmtDate(a.Expected_Return_Date))}</small>` : '') : 'QuickGen')}
        ${fact('Unit cost', esc(money(a.Unit_Acquisition_Cost)))}
        ${fact('Can be resold', a.Resale_Allowed ? 'Yes' : 'No')}
      </dl>
      <h2>Life story</h2>
      <ol class="timeline">${r.timeline.map(t => `<li><b>${esc(t.Event)}</b>${esc(t.Details || '')}<br><small>${esc(fmtDate(t.Event_Date))}</small></li>`).join('')}</ol>
    </div></aside>`;
  $('#scrim').onclick = closeDrawer; $('#dx').onclick = closeDrawer;
  $$('[data-do]', host).forEach(b => b.onclick = () => assetAction(b.dataset.do, a));
}

function assetAction(kind, a) {
  const tag = a.Asset_Tag, url = '/api/assets/' + encodeURIComponent(tag);
  const post = (path, body) => api(url + path, body);
  if (kind === 'issue') return formModal({ title: `Issue ${tag}`, intro: `${esc(a.Item_Name)} is on ${esc(a.Project_Name || 'a project')}.`, submit: 'Issue asset',
    fields: [{ name: 'employee_id', label: 'Issue to', type: 'select', req: true, options: employeeOpts() }, { name: 'due_date', label: 'Due back', type: 'date', req: true, value: inDays(14) }, { name: 'issue_date', label: 'Issue date', type: 'date', value: todayISO(), req: true }],
    run: v => post('/issue', v) });
  if (kind === 'return') return formModal({ title: `Record return of ${tag}`, intro: `${esc(a.Holder || '')} is returning this asset. A damaged return sends it to repair.`, submit: 'Record return',
    fields: [{ name: 'condition', label: 'Condition', type: 'select', req: true, value: 'Good', options: ['Good', 'Fair', 'Damaged'].map(x => ({ v: x, l: x })) }, { name: 'return_date', label: 'Return date', type: 'date', value: todayISO(), req: true }, { name: 'notes', label: 'Notes', type: 'textarea', full: true }],
    run: v => post('/return', v) });
  if (kind === 'move') return formModal({ title: `Move ${tag}`, intro: `Now in ${esc(a.Location)}.`, submit: 'Move asset',
    fields: [{ name: 'to_location_id', label: 'Move to', type: 'select', req: true, options: locationOpts().filter(o => String(o.v) !== String(a.Location_ID)) }, { name: 'date', label: 'Date', type: 'date', value: todayISO(), req: true }],
    run: v => post('/transfer', v) });
  if (kind === 'repair') return formModal({ title: `Record repair for ${tag}`, submit: 'Save repair',
    fields: [{ name: 'status', label: 'Repair status', type: 'select', req: true, value: 'Open', options: [{ v: 'Open', l: 'Open (sends the asset to maintenance)' }, { v: 'Completed', l: 'Completed' }] }, { name: 'date', label: 'Date', type: 'date', value: todayISO(), req: true }, { name: 'cost', label: 'Cost (Rs)', type: 'number', min: 0, step: '0.01', req: true, value: 0 }, { name: 'notes', label: 'What was done', type: 'textarea', full: true }],
    run: v => post('/maintenance', v) });
  if (kind === 'incident') return formModal({ title: `Report incident for ${tag}`, intro: 'The last holder is found automatically from the issue history.', submit: 'Report incident',
    fields: [{ name: 'type', label: 'What happened', type: 'select', req: true, value: 'Damage', options: ['Lost', 'Stolen', 'Damage'].map(x => ({ v: x, l: x })) }, { name: 'date', label: 'Date', type: 'date', value: todayISO(), req: true }, { name: 'description', label: 'Description', type: 'textarea', req: true, full: true }, { name: 'retire', label: 'If lost or stolen, retire the asset and close its issue', type: 'checkbox', value: true, full: true }],
    run: v => post('/incident', v) });
  if (kind === 'allocate') return formModal({ title: `Allocate ${tag}`, submit: 'Allocate',
    fields: [{ name: 'project_id', label: 'Project', type: 'select', req: true, options: projectOpts(true) }, { name: 'date', label: 'Date', type: 'date', value: todayISO(), req: true }, { name: 'purpose', label: 'Purpose', full: true }],
    run: v => post('/allocate', v) });
  if (kind === 'remove') return confirmModal({ title: 'Remove from project', text: `Take <b>${esc(tag)}</b> off <b>${esc(a.Project_Name)}</b>? It becomes Available again.`, confirm: 'Remove', run: () => post('/remove', {}) });
  if (kind === 'edit') return formModal({ title: `Edit ${tag}`, submit: 'Save details',
    fields: [{ name: 'serial_no', label: 'Serial number', value: a.Serial_No }, { name: 'warranty_date', label: 'Warranty ends', type: 'date', value: fmtDate(a.Warranty_Date) }],
    run: v => post('/update', v) });
}

// ================================================================ ISSUE AND RETURN
async function vIssue(view) {
  let tab = 'open';
  async function draw() {
    const rows = await api('/api/assignments?state=' + tab);
    const cols = tab === 'open'
      ? ['Asset_Tag', 'Item_Name', 'Employee_Name', 'Department', 'Project_Name', 'Issue_Date', 'Due_Date', 'Days_Overdue',
        { k: 'x', l: '', cls: 'act', f: r => `<button class="btn small" data-ret="${esc(r.Asset_Tag)}">Record return</button>` }]
      : ['Asset_Tag', 'Item_Name', 'Employee_Name', 'Issue_Date', 'Return_Date', 'Return_Condition', 'Return_Notes', 'Issued_By'];
    $('#tbl').innerHTML = table(rows, cols, { emptyTitle: tab === 'open' ? 'Nothing is out right now' : 'No returns yet', empty: tab === 'open' ? 'Issue an asset to an employee to see it here.' : '' });
    $$('[data-ret]', view).forEach(b => b.onclick = () => { const r = rows.find(x => x.Asset_Tag === b.dataset.ret); assetAction('return', { Asset_Tag: r.Asset_Tag, Holder: r.Employee_Name }); });
  }
  view.innerHTML = head('Issue and return', 'Who has what, and when it is due back.', '<button class="btn primary" id="newIssue">Issue an asset</button>') +
    tabs([{ id: 'open', label: 'Out now' }, { id: 'closed', label: 'Returned' }], tab) + '<div id="tbl"></div>';
  $$('[data-tab]', view).forEach(b => b.onclick = () => { tab = b.dataset.tab; $$('[data-tab]', view).forEach(x => x.setAttribute('aria-selected', x === b)); draw(); });
  $('#newIssue').onclick = () => {
    const free = L().assets.filter(a => a.Status === 'Assigned');
    if (!free.length) return toast('No asset is allocated to a project and free to issue. Allocate one first.', null, true);
    formModal({ title: 'Issue an asset', intro: 'Only assets already allocated to a project can be issued.', submit: 'Issue asset',
      fields: [{ name: 'tag', label: 'Asset', type: 'select', req: true, options: free.map(a => ({ v: a.Asset_Tag, l: `${a.Asset_Tag}  ${a.Item_Name}` })) },
        { name: 'employee_id', label: 'Issue to', type: 'select', req: true, options: employeeOpts() },
        { name: 'issue_date', label: 'Issue date', type: 'date', req: true, value: todayISO() }, { name: 'due_date', label: 'Due back', type: 'date', req: true, value: inDays(14) }],
      run: v => api(`/api/assets/${encodeURIComponent(v.tag)}/issue`, v) });
  };
  await draw();
}

// ================================================================ ROOM MOVES
async function vMoves(view) {
  const rows = await api('/api/transfers');
  view.innerHTML = head('Room moves', 'Every time an asset changed rooms.', '<button class="btn primary" id="newMove">Move an asset</button>') +
    table(rows, ['Asset_Tag', 'Item_Name', 'From_Location', 'To_Location', 'Transfer_Date', 'Moved_By'].map(k => k === 'From_Location' ? { k, l: 'From' } : k === 'To_Location' ? { k, l: 'To' } : k === 'Transfer_Date' ? { k, l: 'Date' } : k),
      { emptyTitle: 'No moves recorded', empty: 'Move an asset to another room to start the history.' });
  $('#newMove').onclick = () => {
    const movable = L().assets.filter(a => !['Sold', 'Returned to Owner', 'Retired'].includes(a.Status));
    formModal({ title: 'Move an asset', submit: 'Move asset',
      fields: [{ name: 'tag', label: 'Asset', type: 'select', req: true, options: movable.map(a => ({ v: a.Asset_Tag, l: `${a.Asset_Tag}  ${a.Item_Name}` })) },
        { name: 'to_location_id', label: 'Move to', type: 'select', req: true, options: locationOpts() }, { name: 'date', label: 'Date', type: 'date', value: todayISO(), req: true }],
      run: v => api(`/api/assets/${encodeURIComponent(v.tag)}/transfer`, v) });
  };
}

// ================================================================ INCIDENTS AND REPAIRS
async function vIncidents(view) {
  let tab = 'incidents';
  const pick = (title, kind) => {
    const list = L().assets.filter(a => kind === 'repair' ? !['Sold', 'Returned to Owner', 'Retired', 'Checked Out'].includes(a.Status) : true);
    const o = openModal(title, `<div class="field"><label for="ca">Asset</label><select id="ca"><option value="" disabled selected>Choose...</option>${list.map(a => `<option value="${esc(a.Asset_Tag)}">${esc(a.Asset_Tag)}  ${esc(a.Item_Name)} (${esc(a.Status)})</option>`).join('')}</select></div>`,
      '<button class="btn" id="cc">Cancel</button><button class="btn primary" id="cg">Continue</button>');
    $('#cc', o).onclick = closeModal;
    $('#cg', o).onclick = async () => {
      const tag = $('#ca', o).value; if (!tag) return;
      closeModal();
      try { const r = await api('/api/assets/' + encodeURIComponent(tag)); assetAction(kind, r.asset); } catch (e) { toast(e.message, null, true); }
    };
  };
  async function draw() {
    if (tab === 'incidents') {
      const rows = await api('/api/incidents');
      $('#tbl').innerHTML = table(rows, ['Asset_Tag', 'Item_Name', 'Incident_Type', 'Incident_Date', 'Description', 'Last_Holder', 'Reported_By'], { emptyTitle: 'No incidents', empty: 'Lost, stolen or damaged assets show up here.' });
    } else {
      const rows = await api('/api/maintenance');
      $('#tbl').innerHTML = table(rows, ['Asset_Tag', 'Item_Name', 'Repair_Date', 'Cost', 'Notes', 'Status',
        { k: 'x', l: '', cls: 'act', f: r => r.Status === 'Open' ? `<button class="btn small" data-done="${r.Maintenance_ID}">Mark completed</button>` : '' }], { emptyTitle: 'No repairs recorded', empty: 'Record a repair to see its cost and status here.' });
      $$('[data-done]', view).forEach(b => b.onclick = async () => { try { const r = await api(`/api/maintenance/${b.dataset.done}/complete`, {}); toast(r.message, r.sql); await refreshAll(); } catch (e) { toast(e.message, null, true); } });
    }
  }
  view.innerHTML = head('Incidents and repairs', 'Lost, stolen and damaged assets, and what it cost to fix them.',
    `<button class="btn" id="newRepair">Record repair</button><button class="btn primary" id="newInc">Report incident</button>`) +
    tabs([{ id: 'incidents', label: 'Incidents' }, { id: 'repairs', label: 'Repairs' }], tab) + '<div id="tbl"></div>';
  $$('[data-tab]', view).forEach(b => b.onclick = () => { tab = b.dataset.tab; $$('[data-tab]', view).forEach(x => x.setAttribute('aria-selected', x === b)); draw(); });
  $('#newInc').onclick = () => pick('Report incident', 'incident');
  $('#newRepair').onclick = () => pick('Record repair', 'repair');
  await draw();
}

// ================================================================ RECEIVING
async function vReceiving(view) {
  const rows = await api('/api/receipts');
  view.innerHTML = head('Receiving', 'Every delivery, with where it came from and what it cost.', can('receive') ? '<button class="btn primary" id="newRec">Receive items</button>' : '') +
    table(rows, ['Receipt_ID', 'Receipt_Date', 'Source_Type', 'Provider', 'Line_Count', 'Units', 'Total_Cost', 'Remarks'], { rowAttr: r => `data-rec="${r.Receipt_ID}"`, emptyTitle: 'No receipts yet', empty: 'Record the first delivery to start tracking items.' });
  $$('[data-rec]', view).forEach(tr => tr.onclick = e => { if (!e.target.closest('[data-asset]')) receiptModal(tr.dataset.rec); });
  const b = $('#newRec'); if (b) b.onclick = receiveModal;
}

async function receiptModal(id) {
  const r = await api('/api/receipts/' + id);
  const h = r.receipt;
  const lines = r.lines.map(l => {
    const missing = l.Tracking_Method === 'Individual' ? l.Quantity_Received - l.Assets_Registered : 0;
    return `<tr><td>${esc(l.Item_Name)}<br><small class="muted">${l.Tracking_Method === 'Individual' ? 'Tagged one by one' : 'Counted as bulk stock'}</small></td>
      <td class="num">${num(l.Quantity_Received)}</td><td class="num">${esc(money(l.Unit_Acquisition_Cost))}</td><td>${esc(l.Owner || 'QuickGen')}</td>
      <td>${l.Expected_Return_Date ? esc(fmtDate(l.Expected_Return_Date)) : dash}</td><td>${l.Resale_Allowed ? 'Yes' : 'No'}</td>
      <td>${l.Tracking_Method === 'Individual' ? (l.assets.map(a => tagBtn(a.Asset_Tag)).join(' ') || dash) : dash}
        ${missing > 0 && can('receive') ? `<div style="margin-top:.4rem"><button class="btn small" data-reg="${l.Receipt_Line_ID}" data-n="${missing}" data-it="${l.Item_Type_ID}">Register ${missing} missing</button></div>` : ''}</td></tr>`;
  }).join('');
  const o = openModal(`Receipt ${h.Receipt_ID}`, `<dl class="facts"><div><dt>Date</dt><dd>${esc(fmtDate(h.Receipt_Date))}</dd></div><div><dt>Source</dt><dd>${esc(h.Source_Type)}</dd></div><div><dt>From</dt><dd>${esc(h.Provider)}</dd></div><div><dt>Remarks</dt><dd>${esc(h.Remarks) || dash}</dd></div></dl>
    <div class="tablewrap"><table><thead><tr><th>Item</th><th class="num">Qty</th><th class="num">Unit cost</th><th>Owner</th><th>Due back</th><th>Resale</th><th>Assets</th></tr></thead><tbody>${lines}</tbody></table></div>`, '<button class="btn" id="cc">Close</button>', true);
  $('#cc', o).onclick = closeModal;
  $$('[data-reg]', o).forEach(b => b.onclick = () => registerModal(b.dataset.reg, b.dataset.it, Number(b.dataset.n)));
}

async function registerModal(lineId, itemTypeId, n) {
  const t = await api(`/api/next-tags?item_type_id=${itemTypeId}&n=${n}`);
  const rows = t.tags.map((tg, i) => `<tr><td><input data-k="tag" value="${esc(tg)}" aria-label="Tag ${i + 1}"></td><td><input data-k="serial" aria-label="Serial ${i + 1}"></td><td><input type="date" data-k="warranty_date" aria-label="Warranty ${i + 1}"></td></tr>`).join('');
  const o = openModal('Register assets', `<div class="field" style="max-width:320px"><label for="rl">Store them in</label><select id="rl">${locationOpts().map(x => `<option value="${x.v}">${esc(x.l)}</option>`).join('')}</select></div>
    <table class="mini"><thead><tr><th>Asset tag</th><th>Serial number</th><th>Warranty ends</th></tr></thead><tbody id="regrows">${rows}</tbody></table><div class="err" id="merr" hidden style="margin-top:1rem"></div>`,
    '<button class="btn" id="cc">Cancel</button><button class="btn primary" id="msave">Register assets</button>', true);
  $('#cc', o).onclick = closeModal;
  $('#msave', o).onclick = () => submitFlow($('#msave', o), $('#merr', o), () => api(`/api/receipt-lines/${lineId}/assets`, {
    location_id: $('#rl', o).value,
    assets: $$('#regrows tr', o).map(tr => Object.fromEntries($$('input', tr).map(i => [i.dataset.k, i.value])))
  }));
}

function receiveModal() {
  const S = { source: 'Purchased', provider: '', lines: [], seq: 0 };
  const roleFor = { 'Purchased': 'Supplier', 'Borrowed': 'Lending Company', 'Client Provided': 'Client' };
  const provOpts = () => { let p = partyOpts(roleFor[S.source]); if (!p.length) p = partyOpts(); return p; };
  const head = [
    { name: 'source', label: 'Where it came from', type: 'select', req: true, value: 'Purchased', options: Object.keys(roleFor).map(x => ({ v: x, l: x })) },
    { name: 'provider', label: 'Provider', type: 'select', req: true, options: provOpts() },
    { name: 'date', label: 'Receipt date', type: 'date', req: true, value: todayISO() },
    { name: 'location', label: 'Store individual items in', type: 'select', req: true, options: locationOpts(), value: (L().locations.find(l => /store/i.test(l.Room_Name)) || L().locations[0] || {}).Location_ID },
    { name: 'remarks', label: 'Remarks', type: 'textarea', full: true }];
  const o = openModal('Receive items', `<form id="rf" novalidate><div class="grid2">${head.map(fieldHtml).join('')}</div>
      <h3 style="margin-top:1.4rem">Items received</h3><div id="lines"></div>
      <button type="button" class="btn" id="addLine" style="margin-top:.4rem">Add item line</button>
      <div class="err" id="merr" hidden style="margin-top:1rem" role="alert"></div></form>`,
    '<button class="btn" id="cc" type="button">Cancel</button><button class="btn primary" id="msave" type="button">Save receipt</button>', true);
  const form = $('#rf', o), box = $('#lines', o);
  const newLine = () => ({ item_type_id: '', qty: 1, unit_cost: 0, owner_party_id: '', expected_return: '', resale: false, intended_project_id: '', assets: [] });
  const itemOf = ln => L().item_types.find(t => String(t.Item_Type_ID) === String(ln.item_type_id));
  const borrowed = () => S.source !== 'Purchased';

  function lineHtml(ln, i) {
    const it = itemOf(ln), indiv = it && it.Tracking_Method === 'Individual';
    const groups = {}; L().item_types.forEach(t => (groups[t.Category_Name] = groups[t.Category_Name] || []).push(t));
    const itemSel = `<select data-f="item_type_id" aria-label="Item type" required><option value="" disabled ${ln.item_type_id ? '' : 'selected'}>Choose an item...</option>${Object.keys(groups).sort().map(g => `<optgroup label="${esc(g)}">${groups[g].map(t => `<option value="${t.Item_Type_ID}"${String(t.Item_Type_ID) === String(ln.item_type_id) ? ' selected' : ''}>${esc(t.Item_Name)} (${t.Tracking_Method === 'Individual' ? 'tagged' : 'bulk'})</option>`).join('')}</optgroup>`).join('')}</select>`;
    const sel = (f, opts, val, blank) => `<select data-f="${f}">${blank ? `<option value="">${blank}</option>` : ''}${opts.map(x => `<option value="${esc(x.v)}"${String(x.v) === String(val) ? ' selected' : ''}>${esc(x.l)}</option>`).join('')}</select>`;
    return `<div class="lineitem" data-i="${i}"><div class="lhead"><b>Line ${i + 1}</b><button type="button" class="linkish" data-rm="${i}">Remove</button></div>
      <div class="grid2">
        <div class="field full"><label>Item</label>${itemSel}</div>
        <div class="field"><label>Quantity</label><input type="number" min="1" step="1" data-f="qty" value="${esc(ln.qty)}"></div>
        <div class="field"><label>Unit cost (Rs)</label><input type="number" min="0" step="0.01" data-f="unit_cost" value="${borrowed() ? 0 : esc(ln.unit_cost)}" ${borrowed() ? 'disabled' : ''}></div>
        ${borrowed() ? `<div class="field"><label>Owner</label>${sel('owner_party_id', partyOpts(), ln.owner_party_id, 'Choose the owner...')}<span class="hint">Borrowed and client items must say who owns them.</span></div>
        <div class="field"><label>Due back</label><input type="date" data-f="expected_return" value="${esc(ln.expected_return)}"></div>` : ''}
        <div class="field"><label>Intended project</label>${sel('intended_project_id', projectOpts(), ln.intended_project_id, 'None yet')}</div>
        <div class="field"><label class="checks" style="margin-top:1.5rem"><input type="checkbox" data-f="resale" ${ln.resale ? 'checked' : ''}> Can be resold</label></div>
      </div>
      ${indiv ? `<table class="mini"><thead><tr><th>Asset tag</th><th>Serial number</th><th>Warranty ends</th></tr></thead><tbody>${ln.assets.map((a, j) => `<tr data-j="${j}"><td><input data-a="tag" value="${esc(a.tag)}" aria-label="Tag"></td><td><input data-a="serial" value="${esc(a.serial)}" aria-label="Serial"></td><td><input type="date" data-a="warranty_date" value="${esc(a.warranty_date)}" aria-label="Warranty"></td></tr>`).join('')}</tbody></table>` : (it ? '<p class="muted" style="margin-top:.6rem">Bulk items are counted, not tagged.</p>' : '')}
    </div>`;
  }
  const draw = () => { box.innerHTML = S.lines.map(lineHtml).join('') || '<p class="muted">Add the first item line below.</p>'; };

  let token = 0;
  async function retag() {
    const my = ++token, used = {};
    for (const ln of S.lines) {
      const it = itemOf(ln);
      if (!it || it.Tracking_Method !== 'Individual') { ln.assets = []; continue; }
      const n = Math.min(Math.max(parseInt(ln.qty, 10) || 0, 0), 200); if (!n) { ln.assets = []; continue; }
      const off = used[it.Category_ID] || 0; used[it.Category_ID] = off + n;
      try {
        const r = await api(`/api/next-tags?item_type_id=${it.Item_Type_ID}&n=${n}&offset=${off}`);
        if (my !== token) return;
        ln.assets = r.tags.map((tg, j) => ({ tag: tg, serial: (ln.assets[j] || {}).serial || '', warranty_date: (ln.assets[j] || {}).warranty_date || '' }));
      } catch (e) { showError($('#merr', o), e); }
    }
    if (my === token) draw();
  }

  box.addEventListener('change', e => {
    const li = e.target.closest('[data-i]'); if (!li) return;
    const ln = S.lines[li.dataset.i], f = e.target.dataset.f;
    if (e.target.dataset.a) return;
    if (!f) return;
    ln[f] = e.target.type === 'checkbox' ? e.target.checked : e.target.value;
    if (f === 'item_type_id' || f === 'qty') { draw(); retag(); }
  });
  box.addEventListener('input', e => {
    const li = e.target.closest('[data-i]'); if (!li) return;
    const ln = S.lines[li.dataset.i];
    if (e.target.dataset.a) { const tr = e.target.closest('[data-j]'); ln.assets[tr.dataset.j][e.target.dataset.a] = e.target.value; }
    else if (['unit_cost', 'expected_return'].includes(e.target.dataset.f)) ln[e.target.dataset.f] = e.target.value;
  });
  box.addEventListener('click', e => { const rm = e.target.closest('[data-rm]'); if (rm) { S.lines.splice(Number(rm.dataset.rm), 1); draw(); retag(); } });
  $('#addLine', o).onclick = () => { const ln = newLine(); if (borrowed()) ln.owner_party_id = S.provider; S.lines.push(ln); draw(); };
  $('#cc', o).onclick = closeModal;

  const provSel = $('#f_provider', o), srcSel = $('#f_source', o);
  S.provider = provSel.value;
  provSel.onchange = () => { const old = S.provider; S.provider = provSel.value; S.lines.forEach(l => { if (!l.owner_party_id || String(l.owner_party_id) === String(old)) l.owner_party_id = borrowed() ? S.provider : ''; }); draw(); };
  srcSel.onchange = () => {
    S.source = srcSel.value;
    provSel.innerHTML = '<option value="" disabled selected>Choose...</option>' + provOpts().map(x => `<option value="${x.v}">${esc(x.l)}</option>`).join('');
    S.provider = '';
    S.lines.forEach(l => { if (borrowed()) { l.unit_cost = 0; l.owner_party_id = ''; } else { l.owner_party_id = ''; l.expected_return = ''; } });
    draw();
  };
  $('#addLine', o).click();

  $('#msave', o).onclick = () => {
    const err = $('#merr', o);
    if (!form.checkValidity()) { form.reportValidity(); return; }
    if (!S.lines.length || S.lines.some(l => !l.item_type_id)) { showError(err, { message: 'Choose an item on every line, or remove the empty line.' }); return; }
    if (S.lines.some(l => itemOf(l).Tracking_Method === 'Individual' && l.assets.some(a => !a.tag.trim()))) { showError(err, { message: 'Every tagged item needs an asset tag.' }); return; }
    const payload = {
      provider_id: provSel.value, source_type: S.source, date: $('#f_date', o).value, remarks: $('#f_remarks', o).value, location_id: $('#f_location', o).value,
      lines: S.lines.map(l => ({ item_type_id: l.item_type_id, qty: l.qty, unit_cost: borrowed() ? 0 : l.unit_cost, owner_party_id: l.owner_party_id, expected_return: l.expected_return, resale: l.resale, intended_project_id: l.intended_project_id, assets: l.assets }))
    };
    submitFlow($('#msave', o), err, () => api('/api/receipts', payload));
  };
}

// ================================================================ BULK STOCK
async function vStock(view) {
  const rows = await api('/api/stock');
  const cols = ['Item_Name', 'Category_Name', 'Source_Type', 'Receipt_Date',
    { k: 'Quantity_Received', l: 'Received', cls: 'num' },
    { k: 'Quantity_Available', l: 'Available', cls: '', f: r => { const pct = r.Quantity_Received ? Math.max(0, Math.round(r.Quantity_Available / r.Quantity_Received * 100)) : 0; return `<span class="progress" title="${pct}% left"><i class="${pct < 30 ? 'low' : ''}" style="width:${pct}%"></i></span><b>${num(r.Quantity_Available)}</b>`; } },
    'Owner', 'Expected_Return_Date', 'Resale_Allowed'];
  if (can('stock_edit')) cols.push({ k: 'x', l: '', cls: 'act', f: r => `<button class="btn small" data-hist="${r.Receipt_Line_ID}">History</button> <button class="btn small" data-adj="${r.Receipt_Line_ID}">Adjust</button>` });
  view.innerHTML = head('Bulk stock', 'Cables and other items counted by quantity instead of tagged one by one. The count is worked out from receipts, project moves and sales.') + table(rows, cols, { emptyTitle: 'No bulk stock yet', empty: 'Receive a bulk item such as cables to see it here.' });
  $$('[data-hist]', view).forEach(b => b.onclick = async () => {
    const m = await api(`/api/stock/${b.dataset.hist}/movements`);
    const item = rows.find(r => String(r.Receipt_Line_ID) === b.dataset.hist);
    const o = openModal(`Movements: ${item.Item_Name}`, table(m, ['Movement_Date', 'Movement_Type', 'Quantity', 'Project_Name', 'Notes'].map(k => k === 'Movement_Date' ? { k, l: 'Date' } : k === 'Movement_Type' ? { k, l: 'Movement' } : k), { emptyTitle: 'No movements yet' }), '<button class="btn" id="cc">Close</button>', true);
    $('#cc', o).onclick = closeModal;
  });
  $$('[data-adj]', view).forEach(b => b.onclick = () => {
    const item = rows.find(r => String(r.Receipt_Line_ID) === b.dataset.adj);
    formModal({ title: `Adjust stock: ${item.Item_Name}`, intro: `${num(item.Quantity_Available)} available now.`, submit: 'Save adjustment',
      fields: [{ name: 'type', label: 'What happened', type: 'select', req: true, options: [{ v: 'Adjustment Out', l: 'Lost or damaged (take out)' }, { v: 'Adjustment In', l: 'Found or counted extra (add)' }, { v: 'Returned to Owner', l: 'Returned to owner' }] },
        { name: 'qty', label: 'Quantity', type: 'number', min: 1, step: 1, req: true }, { name: 'date', label: 'Date', type: 'date', value: todayISO(), req: true }, { name: 'notes', label: 'Notes', type: 'textarea', full: true }],
      run: v => api(`/api/stock/${item.Receipt_Line_ID}/adjust`, v) });
  });
}

// ================================================================ PROJECTS
const PROJECT_STATUSES = ['Planned', 'Ongoing', 'Completed', 'On Hold', 'Cancelled'];
async function vProjects(view, { arg }) {
  if (arg) return projectDetail(view, arg);
  const rows = await api('/api/projects');
  view.innerHTML = head('Projects', 'Client projects and the items they use.', can('project_edit') ? '<button class="btn primary" id="newProj">New project</button>' : '') +
    table(rows, ['Project_Name', 'Client', 'Status', 'Start_Date', 'Expected_End_Date', 'Assets_Now', 'Stock_Lines'], { rowAttr: r => `data-go="#/projects/${r.Project_ID}"`, emptyTitle: 'No projects yet', empty: 'Create a project to allocate items to it.' });
  const b = $('#newProj'); if (b) b.onclick = () => formModal({ title: 'New project', submit: 'Create project', intro: 'The client must have the Client role (set it under Master data, Parties).',
    fields: [{ name: 'name', label: 'Project name', req: true, full: true }, { name: 'client_id', label: 'Client', type: 'select', req: true, options: partyOpts('Client') }, { name: 'status', label: 'Status', type: 'select', req: true, value: 'Planned', options: ['Planned', 'Ongoing'].map(x => ({ v: x, l: x })) },
      { name: 'start', label: 'Start date', type: 'date', req: true, value: todayISO() }, { name: 'expected_end', label: 'Expected end', type: 'date', req: true, value: inDays(90) }],
    run: v => api('/api/projects', v) });
}

async function projectDetail(view, id) {
  const r = await api('/api/projects/' + id), p = r.project;
  const acts = [];
  if (can('allocate')) acts.push('<button class="btn" id="aStock">Allocate stock</button>', '<button class="btn" id="aAsset">Allocate asset</button>');
  if (can('project_edit')) acts.push('<button class="btn" id="pStatus">Change status</button>');
  view.innerHTML = `<p style="margin-bottom:.8rem"><a href="#/projects">&larr; All projects</a></p>` + head(p.Project_Name, `Client: ${p.Client}. ${fmtDate(p.Start_Date)} to ${fmtDate(p.Actual_End_Date || p.Expected_End_Date)}${p.Actual_End_Date ? '' : ' (expected)'}.`, acts.join('')) +
    `<p style="margin:-.6rem 0 1.4rem">${statusTag(p.Status)}</p>
    <section><h2>Tagged assets</h2>${table(r.assets, ['Asset_Tag', 'Item_Name', 'Status', 'Holder', 'Assignment_Date', 'Removal_Date', 'Usage_Purpose',
      ...(can('allocate') ? [{ k: 'x', l: '', cls: 'act', f: a => !a.Removal_Date && a.Status !== 'Checked Out' ? `<button class="btn small" data-rm="${esc(a.Asset_Tag)}">Remove</button>` : '' }] : [])], { emptyTitle: 'No assets on this project', empty: 'Allocate an available asset to it.' })}</section>
    <section class="section"><h2>Bulk stock</h2>${table(r.stock, ['Item_Name', 'Quantity_Held', 'Allocation_Date', 'Purpose',
      ...(can('allocate') ? [{ k: 'x', l: '', cls: 'act', f: s => Number(s.Quantity_Held) > 0 ? `<button class="btn small" data-rel="${s.Project_Stock_ID}" data-max="${s.Quantity_Held}">Release</button>` : '' }] : [])], { emptyTitle: 'No stock allocated' })}</section>`;
  $$('[data-rm]', view).forEach(b => b.onclick = () => confirmModal({ title: 'Remove from project', text: `Take <b>${esc(b.dataset.rm)}</b> off this project? It becomes Available again.`, confirm: 'Remove', run: () => api(`/api/assets/${encodeURIComponent(b.dataset.rm)}/remove`, {}) }));
  $$('[data-rel]', view).forEach(b => b.onclick = () => formModal({ title: 'Release stock', intro: `${b.dataset.max} currently held by this project.`, submit: 'Release',
    fields: [{ name: 'qty', label: 'Quantity to release', type: 'number', min: 1, max: b.dataset.max, step: 1, req: true }, { name: 'date', label: 'Date', type: 'date', value: todayISO(), req: true }, { name: 'notes', label: 'Notes', type: 'textarea', full: true }],
    run: v => api(`/api/project-stock/${b.dataset.rel}/release`, v) }));
  const aAsset = $('#aAsset'); if (aAsset) aAsset.onclick = () => {
    const free = L().assets.filter(a => a.Status === 'Available' && !a.Project_ID);
    if (!free.length) return toast('No asset is available to allocate right now.', null, true);
    formModal({ title: 'Allocate an asset', submit: 'Allocate',
      fields: [{ name: 'tag', label: 'Asset', type: 'select', req: true, options: free.map(a => ({ v: a.Asset_Tag, l: `${a.Asset_Tag}  ${a.Item_Name}` })) }, { name: 'date', label: 'Date', type: 'date', value: todayISO(), req: true }, { name: 'purpose', label: 'Purpose', full: true }],
      run: v => api(`/api/assets/${encodeURIComponent(v.tag)}/allocate`, { project_id: id, date: v.date, purpose: v.purpose }) });
  };
  const aStock = $('#aStock'); if (aStock) aStock.onclick = () => {
    const lines = L().bulk_lines.filter(b => Number(b.Available) > 0);
    if (!lines.length) return toast('No bulk stock is available.', null, true);
    formModal({ title: 'Allocate bulk stock', submit: 'Allocate',
      fields: [{ name: 'receipt_line_id', label: 'Stock', type: 'select', req: true, options: lines.map(b => ({ v: b.Receipt_Line_ID, l: `${b.Item_Name} (${b.Source_Type}, ${b.Available} left)` })) },
        { name: 'qty', label: 'Quantity', type: 'number', min: 1, step: 1, req: true }, { name: 'date', label: 'Date', type: 'date', value: todayISO(), req: true }, { name: 'purpose', label: 'Purpose', full: true }],
      run: v => api(`/api/projects/${id}/allocate-stock`, v) });
  };
  const pStatus = $('#pStatus'); if (pStatus) pStatus.onclick = () => formModal({ title: 'Change project status', submit: 'Save',
    fields: [{ name: 'status', label: 'Status', type: 'select', req: true, value: p.Status, options: PROJECT_STATUSES.map(x => ({ v: x, l: x })) }, { name: 'actual_end', label: 'Actual end date', type: 'date', value: fmtDate(p.Actual_End_Date), hint: 'Fill in when the project is completed.' }],
    run: v => api(`/api/projects/${id}/update`, v) });
}

// ================================================================ SALES
async function vSales(view) {
  const rows = await api('/api/sales');
  view.innerHTML = head('Sales', 'Surplus items sold, with profit or loss on each.', '<button class="btn primary" id="newSale">Record a sale</button>') +
    table(rows, ['Sale_ID', 'Sale_Date', 'Buyer', 'Project_Name', 'Line_Count', 'Revenue', 'Cost', 'Profit', 'Remarks'], { rowAttr: r => `data-sale="${r.Sale_ID}"`, emptyTitle: 'No sales yet', empty: 'Only items marked as resalable can be sold.' });
  $$('[data-sale]', view).forEach(tr => tr.onclick = async () => {
    const lines = await api('/api/sales/' + tr.dataset.sale);
    const o = openModal(`Sale ${tr.dataset.sale}`, table(lines, ['Line_Type', 'Item', 'Quantity', 'Revenue', 'Cost', 'Profit']), '<button class="btn" id="cc">Close</button>', true);
    $('#cc', o).onclick = closeModal;
  });
  $('#newSale').onclick = saleModal;
}

function saleModal() {
  const assets = L().assets.filter(a => ['Available', 'Assigned'].includes(a.Status) && Number(a.Resale_Allowed));
  const stock = L().bulk_lines.filter(b => Number(b.Resale_Allowed) && Number(b.Available) > 0);
  const S = { al: [], sl: [] };
  const head = [
    { name: 'buyer', label: 'Buyer', type: 'select', req: true, options: partyOpts() },
    { name: 'date', label: 'Sale date', type: 'date', req: true, value: todayISO() },
    { name: 'project', label: 'Related project (optional)', type: 'select', options: projectOpts() },
    { name: 'remarks', label: 'Remarks' }];
  const o = openModal('Record a sale', `<form id="sf" novalidate><div class="grid2">${head.map(fieldHtml).join('')}</div>
    <h3 style="margin-top:1.4rem">Tagged assets</h3><div id="al"></div><button type="button" class="btn small" id="addA">Add asset</button>
    <h3 style="margin-top:1.4rem">Bulk stock</h3><div id="sl"></div><button type="button" class="btn small" id="addS">Add stock</button>
    <div class="err" id="merr" hidden style="margin-top:1rem" role="alert"></div></form>`,
    '<button class="btn" id="cc" type="button">Cancel</button><button class="btn primary" id="msave" type="button">Save sale</button>', true);
  const draw = () => {
    $('#al', o).innerHTML = S.al.length ? `<table class="mini"><tbody>${S.al.map((l, i) => `<tr data-i="${i}"><td><select data-k="tag"><option value="" disabled ${l.tag ? '' : 'selected'}>Choose asset...</option>${assets.map(a => `<option value="${esc(a.Asset_Tag)}"${a.Asset_Tag === l.tag ? ' selected' : ''}>${esc(a.Asset_Tag)}  ${esc(a.Item_Name)}</option>`).join('')}</select></td><td style="width:150px"><input type="number" min="0" step="0.01" data-k="price" placeholder="Price (Rs)" value="${esc(l.price)}"></td><td style="width:70px"><button type="button" class="linkish" data-ra="${i}">Remove</button></td></tr>`).join('')}</tbody></table>` : '<p class="muted">None added.</p>';
    $('#sl', o).innerHTML = S.sl.length ? `<table class="mini"><tbody>${S.sl.map((l, i) => `<tr data-i="${i}"><td><select data-k="line"><option value="" disabled ${l.line ? '' : 'selected'}>Choose stock...</option>${stock.map(b => `<option value="${b.Receipt_Line_ID}"${String(b.Receipt_Line_ID) === String(l.line) ? ' selected' : ''}>${esc(b.Item_Name)} (${b.Available} left)</option>`).join('')}</select></td><td style="width:90px"><input type="number" min="1" step="1" data-k="qty" placeholder="Qty" value="${esc(l.qty)}"></td><td style="width:140px"><input type="number" min="0" step="0.01" data-k="price" placeholder="Unit price" value="${esc(l.price)}"></td><td style="width:70px"><button type="button" class="linkish" data-rs="${i}">Remove</button></td></tr>`).join('')}</tbody></table>` : '<p class="muted">None added.</p>';
  };
  const upd = arr => e => { const tr = e.target.closest('[data-i]'); if (tr && e.target.dataset.k) arr[tr.dataset.i][e.target.dataset.k] = e.target.value; };
  $('#al', o).addEventListener('input', upd(S.al)); $('#sl', o).addEventListener('input', upd(S.sl));
  $('#al', o).addEventListener('click', e => { const r = e.target.closest('[data-ra]'); if (r) { S.al.splice(r.dataset.ra, 1); draw(); } });
  $('#sl', o).addEventListener('click', e => { const r = e.target.closest('[data-rs]'); if (r) { S.sl.splice(r.dataset.rs, 1); draw(); } });
  $('#addA', o).onclick = () => { S.al.push({ tag: '', price: '' }); draw(); };
  $('#addS', o).onclick = () => { S.sl.push({ line: '', qty: '', price: '' }); draw(); };
  $('#cc', o).onclick = closeModal; draw();
  $('#msave', o).onclick = () => {
    const form = $('#sf', o), err = $('#merr', o);
    if (!form.checkValidity()) { form.reportValidity(); return; }
    const al = S.al.filter(l => l.tag), sl = S.sl.filter(l => l.line);
    if (!al.length && !sl.length) return showError(err, { message: 'Add at least one item to sell.' });
    if (al.some(l => l.price === '') || sl.some(l => l.price === '' || !l.qty)) return showError(err, { message: 'Fill in the price and quantity on every line.' });
    submitFlow($('#msave', o), err, () => api('/api/sales', { buyer_id: $('#f_buyer', o).value, date: $('#f_date', o).value, project_id: $('#f_project', o).value, remarks: $('#f_remarks', o).value,
      asset_lines: al.map(l => ({ asset_tag: l.tag, price: l.price })), stock_lines: sl.map(l => ({ receipt_line_id: l.line, qty: l.qty, unit_price: l.price })) }));
  };
}

// ================================================================ RETURNS TO OWNER
async function vDispositions(view) {
  const rows = await api('/api/dispositions');
  view.innerHTML = head('Returns to owner', 'How borrowed and client items left a project: handed back to their owner, or kept by QuickGen.', '<button class="btn primary" id="newDisp">Record outcome</button>') +
    table(rows, ['Asset_Tag', 'Item_Name', 'Project_Name', 'Disposition_Type', 'Disposition_Date', 'Recipient', 'Remarks'], { emptyTitle: 'Nothing recorded yet', empty: 'Record what happens to an item when its project ends.' });
  $('#newDisp').onclick = async () => {
    const list = await api('/api/disposable');
    if (!list.length) return toast('No asset on an open project is waiting for an outcome.', null, true);
    const o = formModal({ title: 'Record outcome', intro: 'An item that is out with an employee must be collected first.', submit: 'Save outcome',
      fields: [{ name: 'project_asset_id', label: 'Asset on a project', type: 'select', req: true, options: list.map(a => ({ v: a.Project_Asset_ID, l: `${a.Asset_Tag}  ${a.Item_Name} (${a.Project_Name})` })) },
        { name: 'type', label: 'Outcome', type: 'select', req: true, value: 'Returned to Owner', options: ['Returned to Owner', 'Retained by QuickGen'].map(x => ({ v: x, l: x })) },
        { name: 'recipient_id', label: 'Returned to', type: 'select', options: partyOpts() }, { name: 'date', label: 'Date', type: 'date', req: true, value: todayISO() },
        { name: 'remarks', label: 'Remarks', type: 'textarea', full: true }],
      run: v => api('/api/dispositions', { project_asset_id: v.project_asset_id, type: v.type, recipient_id: v.recipient_id, date: v.date, remarks: v.remarks }) });
    $('#f_project_asset_id', o).onchange = e => { const a = list.find(x => String(x.Project_Asset_ID) === e.target.value); if (a && a.Owner_ID) $('#f_recipient_id', o).value = a.Owner_ID; };
  };
}

// ================================================================ REPORTS
async function vReports(view, { arg }) {
  const list = await api('/api/reports');
  let cur = arg && list.find(r => r.key === arg) ? arg : list[0].key;
  view.innerHTML = head('Reports', 'Each report is a view in the database, so the numbers always match the data.') +
    `<div class="split"><div class="rlist" role="tablist">${list.map(r => `<button role="tab" data-r="${r.key}" aria-selected="${r.key === cur}">${esc(r.title)}<small>${esc(r.about)}</small></button>`).join('')}</div><div id="rep"></div></div>`;
  async function draw() {
    $$('[data-r]', view).forEach(b => b.setAttribute('aria-selected', b.dataset.r === cur));
    const r = await api('/api/reports/' + cur);
    $('#rep').innerHTML = `<div class="vhead" style="margin-bottom:.3rem"><h2>${esc(r.title)}</h2><a class="btn small" href="/api/reports/${cur}?format=csv">Download CSV</a></div>
      <p class="sqlnote"><code>${esc(r.sql)}</code></p>` + table(r.rows, autoCols(r.rows), { emptyTitle: 'Nothing to report', empty: 'There are no rows in this report right now.' });
  }
  $$('[data-r]', view).forEach(b => b.onclick = () => { cur = b.dataset.r; draw(); });
  await draw();
}

// ================================================================ MASTER DATA
const MASTER_UI = {
  categories: { label: 'Categories', cols: ['Category_Name', 'Description', 'Item_Types'], id: 'Category_ID',
    fields: () => [{ name: 'Category_Name', label: 'Name', req: true }, { name: 'Description', label: 'Description', type: 'textarea', full: true }] },
  'item-types': { label: 'Item types', cols: ['Item_Name', 'Manufacturer', 'Category_Name', 'Tracking_Method'], id: 'Item_Type_ID',
    fields: edit => [{ name: 'Item_Name', label: 'Item name', req: true }, { name: 'Manufacturer', label: 'Manufacturer', req: true },
      { name: 'Category_ID', label: 'Category', type: 'select', req: true, options: optList(L().categories, 'Category_ID', 'Category_Name') },
      ...(edit ? [] : [{ name: 'Tracking_Method', label: 'How it is tracked', type: 'select', req: true, hint: 'Individual items get a tag each. Bulk items are counted.', options: [{ v: 'Individual', l: 'Individual (tagged)' }, { v: 'Bulk', l: 'Bulk (counted)' }] }])] },
  locations: { label: 'Locations', cols: ['Building', 'Room_Name', 'Assets_Here'], id: 'Location_ID',
    fields: () => [{ name: 'Building', label: 'Building', req: true }, { name: 'Room_Name', label: 'Room', req: true }] },
  parties: { label: 'Parties', cols: ['Party_Name', 'Contact_Person', 'Contact', 'Address',
    { k: 'Roles', l: 'Roles', f: r => r.Roles ? r.Roles.split(',').map(x => `<span class="tag s-planned">${esc(x)}</span>`).join(' ') : dash }], id: 'Party_ID',
    fields: () => [{ name: 'Party_Name', label: 'Name', req: true }, { name: 'Contact_Person', label: 'Contact person' }, { name: 'Contact', label: 'Phone or email', req: true }, { name: 'Address', label: 'Address' },
      { name: 'roles', label: 'Roles', type: 'checks', full: true, hint: 'One company can hold several roles, such as client and supplier.', options: ['Client', 'Supplier', 'Lending Company'].map(x => ({ v: x, l: x })) }] },
  employees: { label: 'Employees', cols: ['Employee_Name', 'Department', 'Email', 'Has_Login'], id: 'Employee_ID',
    fields: () => [{ name: 'Employee_Name', label: 'Name', req: true }, { name: 'Department', label: 'Department', req: true }, { name: 'Email', label: 'Email', type: 'email', req: true }] },
};
async function vMaster(view, { arg }) {
  let cur = MASTER_UI[arg] ? arg : 'categories';
  view.innerHTML = head('Master data', 'The lists everything else is built from. Records are never deleted, so history stays intact.', '<button class="btn primary" id="addM">Add</button>') +
    tabs(Object.entries(MASTER_UI).map(([id, m]) => ({ id, label: m.label })), cur) + '<div id="tbl"></div>';
  async function draw() {
    const m = MASTER_UI[cur], rows = await api('/api/master/' + cur);
    $('#addM').textContent = 'Add ' + m.label.toLowerCase().replace(/ies$/, 'y').replace(/s$/, '');
    $('#tbl').innerHTML = table(rows, [...m.cols, { k: 'x', l: '', cls: 'act', f: r => `<button class="btn small" data-edit="${r[m.id]}">Edit</button>` }], { emptyTitle: 'Nothing here yet', empty: 'Use the Add button.' });
    $$('[data-edit]', view).forEach(b => b.onclick = () => {
      const r = rows.find(x => String(x[m.id]) === b.dataset.edit);
      const fields = m.fields(true).map(f => ({ ...f, value: f.name === 'roles' ? (r.Roles || '').split(',').filter(Boolean) : r[f.name] }));
      formModal({ title: `Edit ${m.label.toLowerCase()}`, fields, submit: 'Save changes', run: v => api(`/api/master/${cur}/${r[m.id]}`, v) });
    });
  }
  $$('[data-tab]', view).forEach(b => b.onclick = () => { cur = b.dataset.tab; $$('[data-tab]', view).forEach(x => x.setAttribute('aria-selected', x === b)); draw(); });
  $('#addM').onclick = () => { const m = MASTER_UI[cur]; formModal({ title: `Add ${m.label.toLowerCase()}`, fields: m.fields(false), submit: 'Save', run: v => api('/api/master/' + cur, v) }); };
  await draw();
}

// ================================================================ USERS
async function vUsers(view) {
  const rows = await api('/api/users');
  view.innerHTML = head('Users', 'Who can log in, and what each role may do. Passwords are stored only as SHA-256 hashes.', '<button class="btn primary" id="newUser">Add user</button>') +
    table(rows, ['Username', 'Employee_Name', 'Department', 'Role_Name', 'Is_Active', { k: 'x', l: '', cls: 'act', f: r => `<button class="btn small" data-u="${r.User_ID}">Edit</button>` }]);
  $$('[data-u]', view).forEach(b => b.onclick = () => {
    const u = rows.find(r => String(r.User_ID) === b.dataset.u), self = u.User_ID === state.user.id;
    formModal({ title: `Edit ${u.Username}`, submit: 'Save changes', intro: self ? 'This is your own account, so its role and status are locked.' : '',
      fields: [{ name: 'role_id', label: 'Role', type: 'select', req: true, value: u.Role_ID, options: optList(L().roles, 'Role_ID', 'Role_Name') },
        { name: 'is_active', label: 'Account is active', type: 'checkbox', value: !!u.Is_Active }, { name: 'password', label: 'New password (leave empty to keep)', type: 'password', autocomplete: 'new-password', full: true }],
      run: v => { const body = { role_id: v.role_id, is_active: v.is_active }; if (v.password) body.password = v.password; return api('/api/users/' + u.User_ID, body); } });
  });
  $('#newUser').onclick = async () => {
    const emps = (await api('/api/master/employees')).filter(e => !Number(e.Has_Login));
    if (!emps.length) return toast('Every employee already has a login. Add an employee first.', null, true);
    formModal({ title: 'Add user', submit: 'Create user',
      fields: [{ name: 'employee_id', label: 'Employee', type: 'select', req: true, options: emps.map(e => ({ v: e.Employee_ID, l: `${e.Employee_Name} (${e.Department})` })) },
        { name: 'role_id', label: 'Role', type: 'select', req: true, options: optList(L().roles, 'Role_ID', 'Role_Name') },
        { name: 'username', label: 'Username', req: true, autocomplete: 'off' }, { name: 'password', label: 'Password (6 characters or more)', type: 'password', req: true, autocomplete: 'new-password' }],
      run: v => api('/api/users', v) });
  };
}

// ================================================================ AUDIT LOG
async function vAudit(view) {
  let page = 1; const f = { table: '', action: '' };
  view.innerHTML = head('Audit log', 'Every insert, update and delete is copied here by a trigger. Nobody can edit or delete these rows.') +
    '<div class="filters"><select id="at" aria-label="Table"></select><select id="aa" aria-label="Action"><option value="">All actions</option><option>INSERT</option><option>UPDATE</option><option>DELETE</option></select></div><div id="tbl"></div>';
  async function load() {
    const r = await api('/api/audit?' + new URLSearchParams({ ...f, page }));
    const at = $('#at'); if (at.options.length <= 1) at.innerHTML = '<option value="">All tables</option>' + r.tables.map(t => `<option>${esc(t)}</option>`).join('');
    $('#tbl').innerHTML = table(r.rows, ['Log_ID', 'Action_Time', 'Table_Name', 'Record_ID', 'Action', 'Database_Username'], { emptyTitle: 'No log entries' }) + pager(r.page, r.total, r.size);
    $$('[data-page]', view).forEach(b => b.onclick = () => { page = Number(b.dataset.page); load(); });
  }
  $('#at').onchange = e => { f.table = e.target.value; page = 1; load(); };
  $('#aa').onchange = e => { f.action = e.target.value; page = 1; load(); };
  await load();
}

// ================================================================ SQL CONSOLE
const PRESETS = [
  ['Assets per category and building', "SELECT c.Category_Name, l.Building, COUNT(*) AS Assets\nFROM ASSET a\nJOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID\nJOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID\nJOIN CATEGORY c ON c.Category_ID = it.Category_ID\nJOIN LOCATION l ON l.Location_ID = a.Location_ID\nWHERE a.Status NOT IN ('Sold', 'Returned to Owner', 'Retired')\nGROUP BY c.Category_Name, l.Building\nORDER BY c.Category_Name"],
  ['Projects using more than 3 assets', "SELECT p.Project_Name, cl.Party_Name AS Client, COUNT(*) AS Assets_Used\nFROM PROJECT_ASSET pa\nJOIN PROJECT p ON p.Project_ID = pa.Project_ID\nJOIN PARTY cl ON cl.Party_ID = p.Client_ID\nGROUP BY p.Project_Name, cl.Party_Name\nHAVING COUNT(*) > 3"],
  ['Employees who never returned late', "SELECT e.Employee_Name, e.Department\nFROM EMPLOYEE e\nWHERE EXISTS (SELECT 1 FROM ASSIGNMENT a WHERE a.Employee_ID = e.Employee_ID)\n  AND NOT EXISTS (SELECT 1 FROM ASSIGNMENT a\n                  WHERE a.Employee_ID = e.Employee_ID\n                    AND COALESCE(a.Return_Date, CURDATE()) > a.Due_Date)"],
  ['Parties with more than one role', "SELECT p.Party_Name, GROUP_CONCAT(r.Role_Type ORDER BY r.Role_Type SEPARATOR ', ') AS Roles\nFROM PARTY p JOIN PARTY_ROLE r ON r.Party_ID = p.Party_ID\nGROUP BY p.Party_Name\nHAVING COUNT(*) > 1"],
  ['Who holds what right now', 'SELECT Asset_Tag, Item_Name, Status, Current_Holder, Current_Project FROM v_asset_overview WHERE Current_Holder IS NOT NULL'],
  ['Table list', 'SHOW TABLES'],
];
async function vConsole(view) {
  view.innerHTML = head('SQL console', 'Run read-only queries against the database. Anything that would change data is refused.') +
    `<div class="console"><div class="filters"><select id="pre" aria-label="Example queries"><option value="">Example queries...</option>${PRESETS.map((p, i) => `<option value="${i}">${esc(p[0])}</option>`).join('')}</select></div>
    <textarea id="sq" spellcheck="false" aria-label="SQL query">${esc(PRESETS[4][1])}</textarea>
    <div style="margin:.7rem 0 1rem;display:flex;gap:.8rem;align-items:center"><button class="btn primary" id="run">Run query</button><span class="muted" id="runinfo"></span></div>
    <div class="err" id="cerr" hidden></div><div id="res"></div></div>`;
  $('#pre').onchange = e => { if (e.target.value !== '') $('#sq').value = PRESETS[e.target.value][1]; };
  const run = async () => {
    const err = $('#cerr'); err.hidden = true; $('#res').innerHTML = '';
    try {
      const r = await api('/api/sql', { query: $('#sq').value });
      $('#runinfo').textContent = `${r.rows.length}${r.capped ? '+' : ''} rows in ${r.ms} ms`;
      $('#res').innerHTML = r.columns.length ? table(r.rows, r.columns.map(k => ({ k, l: k })), { emptyTitle: 'No rows returned' }) : '';
    } catch (e) { if (e.status !== 401) showError(err, e); }
  };
  $('#run').onclick = run;
  $('#sq').addEventListener('keydown', e => { if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) { e.preventDefault(); run(); } });
}

// ================================================================ RULE TESTS
async function vRules(view) {
  const tests = await api('/api/rules');
  view.innerHTML = head('Rule tests', 'Each test tries to break one business rule. The database should refuse every one. Nothing is saved, whatever happens.', '<button class="btn primary" id="runAll">Run all 15</button>') +
    '<p class="sqlnote">The tests use the ids in the sample data, so run them on a freshly built database.</p>' +
    tests.map(t => `<div class="rule" id="rule${t.n}"><div class="n">${t.n}</div><div><b>${esc(t.title)}</b><div class="muted" style="font-size:.88rem">Expected: ${esc(t.expected)}</div><pre>${esc(t.sql)}</pre><div class="out"></div></div><div><button class="btn small" data-run="${t.n}">Run</button></div></div>`).join('');
  async function run(n) {
    const out = $(`#rule${n} .out`); out.innerHTML = '<span class="muted">Running...</span>';
    try {
      const r = await api(`/api/rules/${n}/run`, {});
      out.innerHTML = r.refused ? `<div class="verdict good"><b>Refused by the database</b><code>${esc(r.message)}</code></div>` : `<div class="verdict bad"><b>The database accepted this</b> It was rolled back, but this rule is not being enforced.</div>`;
      return r.refused;
    } catch (e) { out.innerHTML = `<div class="verdict bad">${esc(e.message)}</div>`; return false; }
  }
  $$('[data-run]', view).forEach(b => b.onclick = () => run(b.dataset.run));
  $('#runAll').onclick = async () => { let ok = 0; for (const t of tests) if (await run(t.n)) ok++; toast(`${ok} of ${tests.length} rules refused the bad data.`, null, ok !== tests.length); };
}

// ================================================================ row navigation and start
document.addEventListener('click', e => {
  const g = e.target.closest('[data-go]');
  if (g && !e.target.closest('button,a,input,select')) location.hash = g.dataset.go;
});
boot();

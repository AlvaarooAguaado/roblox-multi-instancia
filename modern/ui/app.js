(() => {
  'use strict';

  const $ = (selector, root = document) => root.querySelector(selector);
  const $$ = (selector, root = document) => Array.from(root.querySelectorAll(selector));

  const dom = {
    app: $('#app'),
    busyBar: $('#busyBar'),
    viewTitle: $('#viewTitle'),
    viewSubtitle: $('#viewSubtitle'),
    eyebrowText: $('#eyebrowText'),
    robloxStatus: $('#robloxStatus'),
    robloxCount: $('#robloxCount'),
    robloxLabel: $('#robloxLabel'),
    refreshBtn: $('#refreshBtn'),
    addAccountBtn: $('#addAccountBtn'),
    serverState: $('#serverState'),
    serverUrl: $('#serverUrl'),
    sidebarVersion: $('#sidebarVersion'),
    navAccountCount: $('#navAccountCount'),
    navLiveDot: $('#navLiveDot'),
    navItems: $$('.nav-item'),
    views: $$('.view'),
    searchAccounts: $('#searchAccounts'),
    accountFilters: $('#accountFilters'),
    selectAllBtn: $('#selectAllBtn'),
    openSelectedBtn: $('#openSelectedBtn'),
    selectedCount: $('#selectedCount'),
    accountsGrid: $('#accountsGrid'),
    emptyState: $('#emptyState'),
    emptyAddBtn: $('#emptyAddBtn'),
    multiCount: $('#multiCount'),
    multiMinus: $('#multiMinus'),
    multiPlus: $('#multiPlus'),
    multiQuickPicks: $('#multiQuickPicks'),
    multiPlace: $('#multiPlace'),
    multiMutex: $('#multiMutex'),
    multiLaunchBtn: $('#multiLaunchBtn'),
    instancesPreview: $('#instancesPreview'),
    clearLogsBtn: $('#clearLogsBtn'),
    activityLog: $('#activityLog'),
    terminalEmpty: $('#terminalEmpty'),
    activityMeta: $('#activityMeta'),
    closeOthersToggle: $('#closeOthersToggle'),
    releaseMutexBtn: $('#releaseMutexBtn'),
    openDataBtn: $('#openDataBtn'),
    aboutVersion: $('#aboutVersion'),
    aboutMode: $('#aboutMode'),
    aboutRoblox: $('#aboutRoblox'),
    quitBtn: $('#quitBtn'),
    accountDialog: $('#accountDialog'),
    accountForm: $('#accountForm'),
    accountModalTitle: $('#accountModalTitle'),
    accountModalSubtitle: $('#accountModalSubtitle'),
    closeAccountBtn: $('#closeAccountBtn'),
    cancelAccountBtn: $('#cancelAccountBtn'),
    accountAlias: $('#accountAlias'),
    accountCookie: $('#accountCookie'),
    toggleCookieBtn: $('#toggleCookieBtn'),
    pasteCookieBtn: $('#pasteCookieBtn'),
    accountPlace: $('#accountPlace'),
    accountError: $('#accountError'),
    accountErrorText: $('#accountErrorText'),
    forceBox: $('#forceBox'),
    forceSaveBtn: $('#forceSaveBtn'),
    saveAccountBtn: $('#saveAccountBtn'),
    saveAccountLabel: $('#saveAccountLabel'),
    confirmDialog: $('#confirmDialog'),
    confirmTitle: $('#confirmTitle'),
    confirmText: $('#confirmText'),
    confirmOkBtn: $('#confirmOkBtn'),
    confirmCancelBtn: $('#confirmCancelBtn'),
    confirmIcon: $('#confirmIcon'),
    toasts: $('#toasts'),
    tokenGate: $('#tokenGate'),
    retryTokenBtn: $('#retryTokenBtn')
  };

  const VIEW_META = {
    accounts: {
      title: 'Tus cuentas',
      subtitle: 'Todas tus cuentas de Roblox, cifradas y a un clic.',
      eyebrow: 'PANEL LOCAL'
    },
    multi: {
      title: 'Multi-instancia',
      subtitle: 'Abre varias ventanas de Roblox y elige la cuenta en cada una.',
      eyebrow: 'SIN CUENTA GUARDADA'
    },
    activity: {
      title: 'Actividad',
      subtitle: 'El registro en vivo de todo lo que hace la app.',
      eyebrow: 'EN VIVO'
    },
    settings: {
      title: 'Ajustes',
      subtitle: 'Privacidad, apertura de cuentas y detalles de la app.',
      eyebrow: 'CONFIGURACIÓN'
    }
  };

  const state = {
    token: '',
    accounts: [],
    settings: { closeOthers: true },
    runtime: { busy: false, operation: '', robloxCount: 0, storeDir: '' },
    app: { version: '2.1.1', hasRoblox: false, dryRun: false },
    logs: [],
    lastSeq: 0,
    accountsSig: '',
    selected: new Set(),
    view: 'accounts',
    search: '',
    filter: 'all',
    busy: false,
    saving: false,
    connected: null,
    authFailed: false,
    fetching: false,
    accountsLoaded: false,
    multiCount: 2,
    modal: { mode: 'add', id: null },
    confirmAction: null,
    pollTimer: null,
    quitting: false
  };

  const icon = (name, cls = '') => `<svg class="icon${cls ? ' ' + cls : ''}" aria-hidden="true"><use href="#i-${name}"></use></svg>`;

  const esc = (value) => String(value == null ? '' : value).replace(/[&<>"']/g, (char) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;'
  }[char]));

  const plural = (count, one, many) => count === 1 ? one : many;

  function safeStorageGet(key) {
    try { return localStorage.getItem(key); } catch { return null; }
  }

  function safeStorageSet(key, value) {
    try { localStorage.setItem(key, value); } catch { }
  }

  function readToken() {
    try {
      const url = new URL(window.location.href);
      const queryToken = url.searchParams.get('token');
      if (queryToken) {
        sessionStorage.setItem('rm_token', queryToken);
        url.searchParams.delete('token');
        history.replaceState({}, document.title, url.pathname + url.search + url.hash);
        return queryToken;
      }
      return sessionStorage.getItem('rm_token') || '';
    } catch {
      return '';
    }
  }

  class ApiError extends Error {
    constructor(message, status, data) {
      super(message);
      this.name = 'ApiError';
      this.status = status;
      this.data = data || {};
    }
  }

  async function api(path, options = {}) {
    const method = options.method || 'GET';
    const headers = { 'X-RM-Token': state.token };
    let body;
    if (options.body !== undefined && options.body !== null) {
      headers['Content-Type'] = 'application/json';
      body = JSON.stringify(options.body);
    }

    let response;
    try {
      response = await fetch(path, { method, headers, body, cache: 'no-store' });
    } catch {
      throw new ApiError('No se pudo conectar con el servidor local.', 0, {});
    }

    const text = await response.text();
    let data = {};
    if (text) {
      try { data = JSON.parse(text); } catch { data = { error: text }; }
    }

    if (!response.ok) {
      throw new ApiError(data.error || `Error ${response.status}`, response.status, data);
    }
    return data;
  }

  const send = (path, method, body) => api(path, { method, body });

  function showTokenGate(message) {
    state.authFailed = true;
    dom.tokenGate.hidden = false;
    if (message) {
      const paragraph = $('p', dom.tokenGate);
      if (paragraph) paragraph.textContent = message;
    }
  }

  function hideTokenGate() {
    dom.tokenGate.hidden = true;
  }

  function toast(message, type = 'info', title = '') {
    const titles = {
      success: 'Hecho',
      error: 'Algo salió mal',
      warn: 'Aviso',
      info: 'Roblox Multi'
    };
    const icons = { success: 'check', error: 'alert', warn: 'alert', info: 'wand' };
    const element = document.createElement('div');
    element.className = `toast ${type}`;
    element.innerHTML = `
      <div class="toast-icon">${icon(icons[type] || 'info')}</div>
      <div class="toast-copy">
        <strong>${esc(title || titles[type] || titles.info)}</strong>
        <span>${esc(message)}</span>
      </div>`;
    dom.toasts.appendChild(element);

    while (dom.toasts.children.length > 4) {
      dom.toasts.firstElementChild.remove();
    }

    const remove = () => {
      if (!element.isConnected) return;
      element.classList.add('is-out');
      window.setTimeout(() => element.remove(), 260);
    };
    const timer = window.setTimeout(remove, 4100);
    element.addEventListener('click', () => {
      window.clearTimeout(timer);
      remove();
    });
  }

  function askConfirm({ title, text, okLabel = 'Confirmar', danger = true, onConfirm }) {
    dom.confirmTitle.textContent = title;
    dom.confirmText.textContent = text;
    dom.confirmOkBtn.textContent = okLabel;
    dom.confirmOkBtn.className = `btn ${danger ? 'btn-danger' : 'btn-primary'}`;
    state.confirmAction = typeof onConfirm === 'function' ? onConfirm : null;
    if (dom.confirmDialog.open) dom.confirmDialog.close();
    dom.confirmDialog.showModal();
    window.setTimeout(() => dom.confirmCancelBtn.focus(), 30);
  }

  function setView(view, options = {}) {
    if (!VIEW_META[view]) view = 'accounts';
    state.view = view;
    const meta = VIEW_META[view];
    dom.viewTitle.textContent = meta.title;
    dom.viewSubtitle.textContent = meta.subtitle;
    dom.eyebrowText.textContent = meta.eyebrow;
    dom.addAccountBtn.hidden = view !== 'accounts';
    document.title = `Roblox Multi · ${meta.title}`;

    dom.navItems.forEach((item) => {
      const active = item.dataset.view === view;
      item.classList.toggle('is-active', active);
      item.setAttribute('aria-current', active ? 'page' : 'false');
    });
    dom.views.forEach((section) => {
      section.classList.toggle('is-active', section.id === `view-${view}`);
    });

    if (options.persist !== false) safeStorageSet('rm_view', view);
    if (view === 'multi') renderMultiPreview();
    if (view === 'activity') {
      requestAnimationFrame(() => {
        dom.activityLog.scrollTop = dom.activityLog.scrollHeight;
      });
    }
  }

  function setConnected(ok) {
    const previous = state.connected;
    state.connected = ok;

    const serverCard = dom.serverState ? dom.serverState.closest('.server-card') : null;
    if (serverCard) serverCard.classList.toggle('is-off', !ok);
    dom.serverState.textContent = ok ? 'Servidor local' : 'Sin conexión';
    dom.robloxStatus.classList.toggle('is-off', !ok);

    if (previous === true && !ok) {
      toast('Se perdió la conexión con el servidor local. Reintentando...', 'warn', 'Sin conexión');
    }
    if (previous === false && ok) {
      toast('La conexión con el servidor local se ha restablecido.', 'success', 'Reconectado');
    }
  }

  function formatLastUsed(value) {
    if (!value) return { short: 'Nunca abierta', full: 'Sin abrir todavía', empty: true };
    const date = new Date(value);
    if (Number.isNaN(date.getTime())) return { short: 'Nunca abierta', full: 'Sin abrir todavía', empty: true };

    const now = new Date();
    const startToday = new Date(now.getFullYear(), now.getMonth(), now.getDate());
    const startDate = new Date(date.getFullYear(), date.getMonth(), date.getDate());
    const days = Math.round((startToday - startDate) / 86400000);
    const time = date.toLocaleTimeString('es-ES', { hour: '2-digit', minute: '2-digit' });

    if (days === 0) return { short: `Hoy · ${time}`, full: `Hoy a las ${time}`, empty: false };
    if (days === 1) return { short: `Ayer · ${time}`, full: `Ayer a las ${time}`, empty: false };
    if (days > 1 && days < 7) return { short: `Hace ${days} días`, full: date.toLocaleString('es-ES'), empty: false };

    const sameYear = date.getFullYear() === now.getFullYear();
    const formatted = date.toLocaleDateString('es-ES', sameYear
      ? { day: '2-digit', month: 'short' }
      : { day: '2-digit', month: 'short', year: 'numeric' });
    return { short: formatted, full: date.toLocaleString('es-ES'), empty: false };
  }

  function avatarUrl(account) {
    if (!account.userId || Number(account.userId) <= 0) return '';
    return `https://www.roblox.com/headshot-thumbnail/image?userId=${encodeURIComponent(account.userId)}&width=150&height=150&format=png`;
  }

  function accountsSignature() {
    return JSON.stringify({
      accounts: state.accounts,
      search: state.search,
      filter: state.filter,
      loaded: state.accountsLoaded
    });
  }

  function visibleAccounts() {
    const needle = state.search.trim().toLowerCase();
    let list = state.accounts.filter((account) => {
      if (!needle) return true;
      const haystack = [account.username, account.displayName, account.place, account.userId]
        .map((value) => String(value || '').toLowerCase())
        .join(' ');
      return haystack.includes(needle);
    });

    if (state.filter === 'recent') {
      list = list.filter((account) => Boolean(account.lastUsed));
    }

    return list.slice().sort((a, b) => {
      const aTime = a.lastUsed ? new Date(a.lastUsed).getTime() : 0;
      const bTime = b.lastUsed ? new Date(b.lastUsed).getTime() : 0;
      if (bTime !== aTime) return bTime - aTime;
      return String(a.displayName || a.username || '').localeCompare(String(b.displayName || b.username || ''), 'es');
    });
  }

  function renderSkeletons() {
    dom.emptyState.hidden = true;
    dom.accountsGrid.innerHTML = Array.from({ length: 8 }, () => '<div class="skeleton-card"></div>').join('');
  }

  function accountCardTemplate(account, index) {
    const id = String(account.id);
    const displayName = account.displayName || account.username || 'Cuenta';
    const username = account.username || 'cuenta';
    const initial = (Array.from(displayName)[0] || '?').toUpperCase();
    const avatar = avatarUrl(account);
    const used = formatLastUsed(account.lastUsed);
    const place = account.place ? `Juego ${account.place}` : 'App de Roblox';
    const selected = state.selected.has(id);
    const canOpen = !state.busy;

    return `
      <article class="account-card${selected ? ' is-selected' : ''}" data-id="${esc(id)}" style="--i:${Math.min(index, 14)}">
        <div class="card-top">
          <div class="avatar">
            ${avatar
              ? `<img src="${esc(avatar)}" alt="" loading="lazy" referrerpolicy="no-referrer" data-avatar data-letter="${esc(initial)}">`
              : `<div class="avatar-fallback">${esc(initial)}</div>`}
            <span class="avatar-status" title="Cookie guardada"></span>
          </div>
          <div class="card-top-right">
            <input class="card-check" type="checkbox" data-select aria-label="Seleccionar ${esc(displayName)}"${selected ? ' checked' : ''}>
            <div class="card-menu-wrap">
              <button class="card-menu-btn" type="button" data-menu aria-label="Opciones de ${esc(displayName)}">${icon('more')}</button>
              <div class="card-menu">
                <button type="button" data-action="edit">${icon('edit')}<span>Editar</span></button>
                <button type="button" data-action="delete" class="danger">${icon('trash')}<span>Eliminar</span></button>
              </div>
            </div>
          </div>
        </div>
        <div class="card-identity">
          <strong title="${esc(displayName)}">${esc(displayName)}</strong>
          <span class="card-username" title="@${esc(username)}">@${esc(username)}</span>
        </div>
        <div class="card-meta">
          <span class="chip${account.place ? ' place' : ' no-place'}" title="${esc(place)}">${icon('gamepad')}<span>${esc(place)}</span></span>
        </div>
        <div class="card-footer">
          <span class="last-used" title="${esc(used.full)}">${icon('clock')}<span>${esc(used.short)}</span></span>
          <button class="btn-open" type="button" data-action="open"${canOpen ? '' : ' disabled'}>${icon('play')}<span>Abrir</span></button>
        </div>
      </article>`;
  }

  function attachAvatarFallbacks() {
    $$('img[data-avatar]', dom.accountsGrid).forEach((image) => {
      const fail = () => {
        if (!image.isConnected) return;
        const fallback = document.createElement('div');
        fallback.className = 'avatar-fallback';
        fallback.textContent = image.dataset.letter || '?';
        image.replaceWith(fallback);
      };
      image.addEventListener('error', fail, { once: true });
      if (image.complete && image.naturalWidth === 0) fail();
    });
  }

  function renderAccounts() {
    if (!state.accountsLoaded) {
      renderSkeletons();
      return;
    }

    const known = new Set(state.accounts.map((account) => String(account.id)));
    Array.from(state.selected).forEach((id) => {
      if (!known.has(id)) state.selected.delete(id);
    });

    dom.emptyState.hidden = state.accounts.length > 0;
    if (!state.accounts.length) {
      dom.accountsGrid.innerHTML = '';
      state.accountsSig = accountsSignature();
      updateSelectionUI();
      return;
    }

    const list = visibleAccounts();
    dom.accountsGrid.classList.toggle('no-anim', Boolean(state.search) || state.filter !== 'all');
    if (!list.length) {
      const query = state.search.trim();
      dom.accountsGrid.innerHTML = `
        <div class="no-results">
          <div class="icon-badge">${icon('search')}</div>
          <h3>Sin resultados</h3>
          <p>${query ? `No hay cuentas que coincidan con “${esc(query)}”.` : 'No hay cuentas recientes todavía.'}</p>
          <button class="btn btn-ghost btn-sm" type="button" data-clear-search>Limpiar búsqueda</button>
        </div>`;
    } else {
      dom.accountsGrid.innerHTML = list.map(accountCardTemplate).join('');
      attachAvatarFallbacks();
    }

    state.accountsSig = accountsSignature();
    updateSelectionUI();
  }

  function updateSelectionUI() {
    const visible = visibleAccounts();
    const selectedVisible = visible.filter((account) => state.selected.has(String(account.id))).length;
    const count = state.selected.size;

    dom.selectedCount.textContent = String(count);
    dom.openSelectedBtn.disabled = state.busy || count === 0;
    dom.selectAllBtn.textContent = visible.length > 0 && selectedVisible === visible.length ? 'Quitar selección' : 'Seleccionar';
    dom.selectAllBtn.disabled = visible.length === 0 || state.busy;

    $$('.account-card', dom.accountsGrid).forEach((card) => {
      const selected = state.selected.has(String(card.dataset.id));
      card.classList.toggle('is-selected', selected);
      const checkbox = $('[data-select]', card);
      if (checkbox) checkbox.checked = selected;
    });
  }

  function renderRuntime() {
    const count = Number(state.runtime.robloxCount) || 0;
    const busy = Boolean(state.runtime.busy);
    state.busy = busy;

    dom.robloxCount.textContent = String(count);
    dom.robloxLabel.textContent = plural(count, 'cliente', 'clientes');
    dom.robloxStatus.classList.toggle('is-busy', busy);
    dom.robloxStatus.title = busy && state.runtime.operation ? state.runtime.operation : 'Clientes de Roblox abiertos';
    dom.busyBar.classList.toggle('is-active', busy);
    dom.multiLaunchBtn.disabled = busy;
    dom.releaseMutexBtn.disabled = busy;
    dom.addAccountBtn.disabled = false;
    $$('.btn-open[data-action="open"]', dom.accountsGrid).forEach((button) => { button.disabled = busy; });

    dom.navAccountCount.textContent = String(state.accounts.length);
    dom.sidebarVersion.textContent = `v${state.app.version || '2.1.1'}`;
    dom.serverUrl.textContent = window.location.host || '127.0.0.1';
    dom.aboutVersion.textContent = state.app.version || '2.1.1';
    dom.aboutMode.textContent = state.app.dryRun ? 'Prueba' : 'Local';
    dom.aboutRoblox.textContent = state.app.hasRoblox ? 'Detectado' : 'No encontrado';
    dom.closeOthersToggle.checked = Boolean(state.settings.closeOthers);
    updateSelectionUI();
  }

  function appendLogs(logs) {
    if (!logs || !logs.length) return;
    const nearBottom = dom.activityLog.scrollHeight - dom.activityLog.scrollTop - dom.activityLog.clientHeight < 90;
    const prefixes = { info: '›', success: '✓', warn: '!', error: '×' };
    let added = false;

    logs.forEach((log) => {
      const sequence = Number(log.seq) || 0;
      if (sequence && sequence <= state.lastSeq) return;
      if (sequence) state.lastSeq = Math.max(state.lastSeq, sequence);
      state.logs.push(log);
      const level = ['info', 'success', 'warn', 'error'].includes(log.level) ? log.level : 'info';
      const row = document.createElement('div');
      row.className = `log-row ${level}`;
      row.innerHTML = `
        <span class="log-time">${esc(log.ts || '')}</span>
        <span class="log-level">${prefixes[level]}</span>
        <span class="log-message">${esc(log.message || '')}</span>`;
      dom.activityLog.appendChild(row);
      added = true;
    });

    while (state.logs.length > 400) state.logs.shift();
    while ($$('.log-row', dom.activityLog).length > 400) {
      const first = $('.log-row', dom.activityLog);
      if (first) first.remove(); else break;
    }

    if (added) {
      dom.terminalEmpty.hidden = true;
      dom.activityMeta.textContent = `${state.logs.length} ${plural(state.logs.length, 'evento', 'eventos')}`;
      if (nearBottom) dom.activityLog.scrollTop = dom.activityLog.scrollHeight;
    }
  }

  function resetLogsView() {
    state.logs = [];
    state.lastSeq = 0;
    $$('.log-row', dom.activityLog).forEach((row) => row.remove());
    dom.terminalEmpty.hidden = false;
    dom.activityMeta.textContent = '0 eventos';
  }

  function applyState(data) {
    if (data.app) state.app = Object.assign({}, state.app, data.app);
    if (data.runtime) state.runtime = Object.assign({}, state.runtime, data.runtime);
    if (data.settings) state.settings = Object.assign({}, state.settings, data.settings);
    state.busy = Boolean(state.runtime.busy);

    if (Array.isArray(data.accounts)) {
      state.accounts = data.accounts;
      state.accountsLoaded = true;
    }

    const incoming = Array.isArray(data.logs) ? data.logs : [];
    if (incoming.length) {
      const maxSeq = incoming.reduce((max, log) => Math.max(max, Number(log.seq) || 0), 0);
      if (maxSeq && maxSeq < state.lastSeq) resetLogsView();
      const fresh = incoming.filter((log) => Number(log.seq) > state.lastSeq);
      appendLogs(fresh);
    }

    $(`button[data-filter="${state.filter}"]`, dom.accountFilters)?.classList.add('is-active');
    renderRuntime();

    if (accountsSignature() !== state.accountsSig) {
      renderAccounts();
    } else {
      updateSelectionUI();
    }
  }

  async function refreshState(options = {}) {
    if (state.fetching) return;
    if (!state.token) return;
    state.fetching = true;
    try {
      const data = await api('/api/state');
      hideTokenGate();
      setConnected(true);
      applyState(data);
    } catch (error) {
      if (error.status === 401) {
        showTokenGate('El acceso local ha caducado. Abre la app de nuevo desde RobloxMulti.vbs o Iniciar.bat.');
        return;
      }
      setConnected(false);
      if (!options.silent && !state.accountsLoaded) {
        toast('No se pudo cargar el estado. Reintentando...', 'error', 'Sin conexión');
      }
    } finally {
      state.fetching = false;
    }
  }

  async function pollLoop() {
    if (state.authFailed) return;
    await refreshState({ silent: true });
    if (state.authFailed) return;
    const delay = state.busy ? 1200 : (document.hidden ? 15000 : 3500);
    window.clearTimeout(state.pollTimer);
    state.pollTimer = window.setTimeout(pollLoop, delay);
  }

  function closeAllMenus() {
    $$('.card-menu.is-open', dom.accountsGrid).forEach((menu) => menu.classList.remove('is-open'));
    $$('.account-card.menu-open', dom.accountsGrid).forEach((card) => card.classList.remove('menu-open'));
  }

  function toggleMenu(button) {
    const menu = $('.card-menu', button.closest('.card-menu-wrap'));
    const card = button.closest('.account-card');
    const wasOpen = menu && menu.classList.contains('is-open');
    closeAllMenus();
    if (menu && !wasOpen) {
      menu.classList.add('is-open');
      if (card) card.classList.add('menu-open');
    }
  }

  async function openAccount(account) {
    if (!account) return;
    if (state.busy) {
      toast('Ya hay una apertura en curso. Espera a que termine.', 'warn');
      return;
    }
    const name = account.displayName || account.username || 'la cuenta';
    try {
      await send(`/api/accounts/${encodeURIComponent(account.id)}/open`, 'POST', {
        closeOthers: Boolean(state.settings.closeOthers)
      });
      state.runtime.busy = true;
      state.runtime.operation = `Abriendo ${name}...`;
      renderRuntime();
      toast(`Abriendo ${name}...`, 'info', 'Lanzando cliente');
      window.setTimeout(() => refreshState({ silent: true }), 350);
    } catch (error) {
      toast(error.message, 'error', 'No se pudo abrir');
    }
  }

  async function openSelectedAccounts() {
    if (state.busy) {
      toast('Ya hay una apertura en curso. Espera a que termine.', 'warn');
      return;
    }
    const ids = state.accounts.filter((account) => state.selected.has(String(account.id))).map((account) => account.id);
    if (!ids.length) {
      toast('Selecciona al menos una cuenta con su casilla.', 'warn');
      return;
    }
    try {
      await send('/api/accounts/open', 'POST', {
        ids,
        closeOthers: Boolean(state.settings.closeOthers)
      });
      state.runtime.busy = true;
      state.runtime.operation = `Abriendo ${ids.length} ${plural(ids.length, 'cuenta', 'cuentas')}...`;
      state.selected.clear();
      renderRuntime();
      renderAccounts();
      toast(`Abriendo ${ids.length} ${plural(ids.length, 'cuenta', 'cuentas')}...`, 'info', 'Lanzando clientes');
      window.setTimeout(() => refreshState({ silent: true }), 350);
    } catch (error) {
      toast(error.message, 'error', 'No se pudieron abrir');
    }
  }

  function deleteAccount(account) {
    const name = account.displayName || account.username || 'esta cuenta';
    askConfirm({
      title: 'Eliminar cuenta',
      text: `¿Eliminar “${name}” de la lista? La cookie se borrará de este PC y no se puede deshacer.`,
      okLabel: 'Eliminar',
      danger: true,
      onConfirm: async () => {
        try {
          await send(`/api/accounts/${encodeURIComponent(account.id)}`, 'DELETE');
          state.selected.delete(String(account.id));
          toast(`“${name}” se ha eliminado.`, 'success');
          await refreshState({ silent: true });
        } catch (error) {
          toast(error.message, 'error', 'No se pudo eliminar');
        }
      }
    });
  }

  async function releaseMutex() {
    if (state.busy) return;
    try {
      const result = await send('/api/mutex', 'POST');
      if (result.closed > 0) toast(`Bloqueo liberado (${result.closed} ${plural(result.closed, 'handle', 'handles')}).`, 'success');
      else toast('No había ningún bloqueo activo.', 'info');
      refreshState({ silent: true });
    } catch (error) {
      toast(error.message, 'error', 'No se pudo liberar');
    }
  }

  function setCookieVisible(visible) {
    dom.accountCookie.classList.toggle('is-masked', !visible);
    const use = $('use', dom.toggleCookieBtn);
    if (use) use.setAttribute('href', visible ? '#i-eye-off' : '#i-eye');
    dom.toggleCookieBtn.setAttribute('aria-label', visible ? 'Ocultar cookie' : 'Mostrar cookie');
  }

  function showFormError(message) {
    dom.accountErrorText.textContent = message;
    dom.accountError.hidden = false;
  }

  function hideFormError() {
    dom.accountError.hidden = true;
    dom.accountErrorText.textContent = '';
  }

  function accountSaveLabel() {
    return state.modal.mode === 'edit' ? 'Guardar cambios' : 'Guardar cuenta';
  }

  function setSaving(saving) {
    state.saving = saving;
    dom.saveAccountBtn.disabled = saving;
    dom.forceSaveBtn.disabled = saving;
    dom.closeAccountBtn.disabled = saving;
    dom.cancelAccountBtn.disabled = saving;
    const spinner = $('.spinner', dom.saveAccountBtn);
    const btnIcon = $('.btn-icon', dom.saveAccountBtn);
    if (spinner) spinner.hidden = !saving;
    if (btnIcon) btnIcon.hidden = saving;
    dom.saveAccountLabel.textContent = saving
      ? (state.modal.pendingForce ? 'Guardando sin validar...' : 'Validando cookie...')
      : accountSaveLabel();
  }

  function openAccountModal(mode, account = null) {
    const isEdit = mode === 'edit' && account;
    state.modal = { mode: isEdit ? 'edit' : 'add', id: isEdit ? String(account.id) : null, pendingForce: false };

    dom.accountModalTitle.textContent = isEdit ? 'Editar cuenta' : 'Añadir cuenta';
    dom.accountModalSubtitle.textContent = isEdit
      ? 'Deja la cookie vacía si no quieres cambiarla.'
      : 'Pega la cookie y la validamos con Roblox al guardar.';
    dom.accountAlias.value = isEdit ? String(account.displayName || '') : '';
    dom.accountPlace.value = isEdit ? String(account.place || '') : '';
    dom.accountCookie.value = '';
    dom.accountCookie.placeholder = isEdit ? 'Dejar vacío para conservar la cookie actual' : '_|WARNING-...';
    dom.accountCookie.readOnly = false;
    setCookieVisible(false);
    hideFormError();
    dom.forceBox.hidden = true;
    setSaving(false);

    if (dom.accountDialog.open) dom.accountDialog.close();
    dom.accountDialog.showModal();
    window.setTimeout(() => dom.accountAlias.focus(), 60);
  }

  function closeAccountModal() {
    if (dom.accountDialog.open) dom.accountDialog.close();
  }

  async function submitAccount(force = false) {
    if (state.saving) return;

    const alias = dom.accountAlias.value.trim();
    const cookie = dom.accountCookie.value.trim();
    const place = dom.accountPlace.value.trim();

    if (state.modal.mode === 'add' && !cookie) {
      hideFormError();
      showFormError('Pega la cookie .ROBLOSECURITY de la cuenta para poder guardarla.');
      dom.accountCookie.focus();
      return;
    }

    hideFormError();
    dom.forceBox.hidden = true;
    state.modal.pendingForce = Boolean(force);
    setSaving(true);

    const body = { alias, place, force: Boolean(force) };
    if (cookie || state.modal.mode === 'add') body.cookie = cookie;

    try {
      if (state.modal.mode === 'edit') {
        await send(`/api/accounts/${encodeURIComponent(state.modal.id)}`, 'PUT', body);
      } else {
        await send('/api/accounts', 'POST', body);
      }

      const wasEdit = state.modal.mode === 'edit';
      dom.accountDialog.close();
      toast(wasEdit ? 'Los cambios se han guardado.' : 'La cuenta está lista para abrirse.', 'success', wasEdit ? 'Cuenta actualizada' : 'Cuenta guardada');
      state.accountsSig = '';
      await refreshState({ silent: true });
    } catch (error) {
      if (error.status === 422 && error.data && error.data.canForce) {
        showFormError(error.message);
        dom.forceBox.hidden = false;
      } else {
        showFormError(error.message || 'No se pudo guardar la cuenta.');
      }
    } finally {
      state.modal.pendingForce = false;
      setSaving(false);
    }
  }

  async function pasteCookieFromClipboard() {
    try {
      const text = await navigator.clipboard.readText();
      if (!text || !text.trim()) {
        toast('El portapapeles está vacío.', 'warn');
        return;
      }
      dom.accountCookie.value = text.trim();
      dom.accountCookie.focus();
      toast('Cookie pegada desde el portapapeles.', 'success');
    } catch {
      toast('No se pudo leer el portapapeles. Pega con Ctrl+V.', 'warn');
      dom.accountCookie.focus();
    }
  }

  function renderMultiPreview() {
    const count = Math.max(1, Math.min(10, state.multiCount));
    const shown = count > 4 ? 3 : count;
    let html = '';
    for (let index = 0; index < shown; index++) {
      html += `<div class="instance-window" style="--i:${index}"><div class="instance-screen">${icon('gamepad')}</div></div>`;
    }
    if (count > shown) {
      html += `<div class="instance-window is-more" style="--i:${shown}">+${count - shown}</div>`;
    }
    dom.instancesPreview.innerHTML = html;
  }

  function setMultiCount(count) {
    state.multiCount = Math.max(1, Math.min(10, Number(count) || 1));
    safeStorageSet('rm_multi_count', String(state.multiCount));
    dom.multiCount.textContent = String(state.multiCount);
    $$('button[data-count]', dom.multiQuickPicks).forEach((button) => {
      button.classList.toggle('is-active', Number(button.dataset.count) === state.multiCount);
    });
    renderMultiPreview();
  }

  async function launchMulti() {
    if (state.busy) {
      toast('Ya hay una apertura en curso. Espera a que termine.', 'warn');
      return;
    }
    const count = state.multiCount;
    const place = dom.multiPlace.value.trim();
    try {
      await send('/api/multi', 'POST', {
        count,
        place,
        closeMutex: dom.multiMutex.checked
      });
      state.runtime.busy = true;
      state.runtime.operation = `Abriendo ${count} ${plural(count, 'cliente', 'clientes')}...`;
      renderRuntime();
      toast(`Lanzando ${count} ${plural(count, 'cliente', 'clientes')}...`, 'info', 'Multi-instancia');
      window.setTimeout(() => refreshState({ silent: true }), 350);
    } catch (error) {
      toast(error.message, 'error', 'No se pudieron abrir');
    }
  }

  async function clearLogs() {
    try {
      resetLogsView();
      await send('/api/logs/clear', 'POST');
      toast('Se ha vaciado el registro.', 'success');
      window.setTimeout(() => refreshState({ silent: true }), 250);
    } catch (error) {
      toast(error.message, 'error', 'No se pudo limpiar');
    }
  }

  function initMultiPreferences() {
    const savedPlace = safeStorageGet('rm_multi_place');
    if (savedPlace) dom.multiPlace.value = savedPlace;
    const savedMutex = safeStorageGet('rm_multi_mutex');
    dom.multiMutex.checked = savedMutex !== '0';
    setMultiCount(Number(safeStorageGet('rm_multi_count')) || 2);
  }

  function quitApp() {
    askConfirm({
      title: 'Salir de la app',
      text: 'Se cerrará el servidor local y esta ventana. Si hay una apertura en curso, se cancelará.',
      okLabel: 'Salir',
      danger: true,
      onConfirm: async () => {
        state.quitting = true;
        try { await send('/api/quit', 'POST'); } catch { }
        state.authFailed = true;
        window.clearTimeout(state.pollTimer);
        try {
          dom.tokenGate.hidden = false;
          const heading = $('h2', dom.tokenGate);
          const paragraph = $('p', dom.tokenGate);
          if (heading) heading.textContent = 'Hasta luego';
          if (paragraph) paragraph.textContent = 'La app se ha cerrado. Ya puedes cerrar esta ventana.';
          dom.retryTokenBtn.hidden = true;
        } catch { }
        window.setTimeout(() => {
          try { window.close(); } catch { }
        }, 300);
      }
    });
  }

  function isTypingTarget(target) {
    if (!(target instanceof Element)) return false;
    if (target.isContentEditable) return true;
    return ['INPUT', 'TEXTAREA', 'SELECT'].includes(target.tagName);
  }

  function bindEvents() {
    dom.navItems.forEach((item) => {
      item.addEventListener('click', () => setView(item.dataset.view));
    });

    dom.accountFilters.addEventListener('click', (event) => {
      const button = event.target.closest('button[data-filter]');
      if (!button) return;
      state.filter = button.dataset.filter;
      $$('button[data-filter]', dom.accountFilters).forEach((item) => {
        item.classList.toggle('is-active', item === button);
      });
      renderAccounts();
    });

    dom.searchAccounts.addEventListener('input', () => {
      state.search = dom.searchAccounts.value;
      renderAccounts();
    });

    dom.searchAccounts.addEventListener('keydown', (event) => {
      if (event.key === 'Escape') {
        dom.searchAccounts.value = '';
        state.search = '';
        renderAccounts();
        dom.searchAccounts.blur();
      }
    });

    dom.selectAllBtn.addEventListener('click', () => {
      const visible = visibleAccounts();
      if (!visible.length) return;
      const allSelected = visible.every((account) => state.selected.has(String(account.id)));
      visible.forEach((account) => {
        const id = String(account.id);
        if (allSelected) state.selected.delete(id);
        else state.selected.add(id);
      });
      updateSelectionUI();
    });

    dom.openSelectedBtn.addEventListener('click', openSelectedAccounts);

    dom.accountsGrid.addEventListener('click', (event) => {
      const target = event.target instanceof Element ? event.target : null;
      if (!target) return;

      if (target.closest('[data-clear-search]')) {
        state.search = '';
        dom.searchAccounts.value = '';
        renderAccounts();
        return;
      }

      const menuButton = target.closest('[data-menu]');
      if (menuButton) {
        toggleMenu(menuButton);
        return;
      }

      const actionButton = target.closest('[data-action]');
      if (!actionButton) return;
      const card = actionButton.closest('.account-card');
      if (!card) return;
      const account = state.accounts.find((item) => String(item.id) === String(card.dataset.id));
      if (!account) return;

      closeAllMenus();
      const action = actionButton.dataset.action;
      if (action === 'open') openAccount(account);
      if (action === 'edit') openAccountModal('edit', account);
      if (action === 'delete') deleteAccount(account);
    });

    dom.accountsGrid.addEventListener('change', (event) => {
      const checkbox = event.target.closest('[data-select]');
      if (!checkbox) return;
      const card = checkbox.closest('.account-card');
      if (!card) return;
      const id = String(card.dataset.id);
      if (checkbox.checked) state.selected.add(id);
      else state.selected.delete(id);
      updateSelectionUI();
    });

    dom.accountsGrid.addEventListener('dblclick', (event) => {
      const target = event.target instanceof Element ? event.target : null;
      if (!target) return;
      if (target.closest('button, input, a, label, .card-menu')) return;
      const card = target.closest('.account-card');
      if (!card) return;
      const account = state.accounts.find((item) => String(item.id) === String(card.dataset.id));
      if (account) openAccount(account);
    });

    document.addEventListener('click', (event) => {
      if (!(event.target instanceof Element) || !event.target.closest('.card-menu-wrap')) {
        closeAllMenus();
      }
    });

    dom.addAccountBtn.addEventListener('click', () => openAccountModal('add'));
    dom.emptyAddBtn.addEventListener('click', () => openAccountModal('add'));

    dom.refreshBtn.addEventListener('click', async () => {
      dom.refreshBtn.classList.add('is-spinning');
      await refreshState();
      window.setTimeout(() => dom.refreshBtn.classList.remove('is-spinning'), 500);
    });

    dom.closeAccountBtn.addEventListener('click', closeAccountModal);
    dom.cancelAccountBtn.addEventListener('click', closeAccountModal);
    dom.accountForm.addEventListener('submit', (event) => {
      event.preventDefault();
      submitAccount(false);
    });
    dom.forceSaveBtn.addEventListener('click', () => submitAccount(true));
    dom.toggleCookieBtn.addEventListener('click', () => {
      setCookieVisible(dom.accountCookie.classList.contains('is-masked'));
    });
    dom.pasteCookieBtn.addEventListener('click', pasteCookieFromClipboard);

    dom.accountDialog.addEventListener('click', (event) => {
      if (event.target === dom.accountDialog) closeAccountModal();
    });
    dom.accountDialog.addEventListener('close', () => {
      dom.accountCookie.value = '';
      dom.accountCookie.classList.add('is-masked');
      dom.forceBox.hidden = true;
      hideFormError();
      setSaving(false);
    });

    dom.confirmCancelBtn.addEventListener('click', () => {
      state.confirmAction = null;
      dom.confirmDialog.close();
    });
    dom.confirmOkBtn.addEventListener('click', async () => {
      const action = state.confirmAction;
      state.confirmAction = null;
      dom.confirmOkBtn.disabled = true;
      dom.confirmCancelBtn.disabled = true;
      dom.confirmDialog.close();
      try {
        if (action) await action();
      } finally {
        dom.confirmOkBtn.disabled = false;
        dom.confirmCancelBtn.disabled = false;
      }
    });
    dom.confirmDialog.addEventListener('cancel', () => {
      state.confirmAction = null;
    });

    dom.closeOthersToggle.addEventListener('change', async () => {
      const previous = state.settings.closeOthers;
      const value = dom.closeOthersToggle.checked;
      state.settings.closeOthers = value;
      try {
        await send('/api/settings', 'POST', { closeOthers: value });
      } catch (error) {
        state.settings.closeOthers = previous;
        dom.closeOthersToggle.checked = previous;
        toast(error.message, 'error', 'No se pudo guardar el ajuste');
      }
    });

    dom.releaseMutexBtn.addEventListener('click', releaseMutex);
    dom.openDataBtn.addEventListener('click', async () => {
      try {
        await send('/api/data-folder', 'POST');
        toast('Abriendo la carpeta de datos...', 'success');
      } catch (error) {
        toast(error.message, 'error', 'No se pudo abrir la carpeta');
      }
    });
    dom.quitBtn.addEventListener('click', quitApp);

    dom.multiMinus.addEventListener('click', () => setMultiCount(state.multiCount - 1));
    dom.multiPlus.addEventListener('click', () => setMultiCount(state.multiCount + 1));
    dom.multiQuickPicks.addEventListener('click', (event) => {
      const button = event.target.closest('button[data-count]');
      if (button) setMultiCount(Number(button.dataset.count));
    });
    dom.multiPlace.addEventListener('input', () => {
      safeStorageSet('rm_multi_place', dom.multiPlace.value);
    });
    dom.multiMutex.addEventListener('change', () => {
      safeStorageSet('rm_multi_mutex', dom.multiMutex.checked ? '1' : '0');
    });
    dom.multiLaunchBtn.addEventListener('click', launchMulti);
    dom.clearLogsBtn.addEventListener('click', clearLogs);

    document.addEventListener('keydown', (event) => {
      if (event.key === '/' && !isTypingTarget(event.target) && !dom.accountDialog.open && !dom.confirmDialog.open) {
        event.preventDefault();
        setView('accounts');
        dom.searchAccounts.focus();
      }
      if (event.key === 'Escape') closeAllMenus();
    });

    document.addEventListener('visibilitychange', () => {
      if (!document.hidden && state.token && !state.authFailed) {
        refreshState({ silent: true });
      }
    });

    window.addEventListener('pagehide', () => {
      if (!state.token || state.quitting) return;
      try {
        navigator.sendBeacon(`/api/close?token=${encodeURIComponent(state.token)}`);
      } catch { }
    });

    dom.retryTokenBtn.addEventListener('click', () => {
      const token = readToken();
      if (!token) {
        toast('Abre la app desde RobloxMulti.vbs o Iniciar.bat para obtener acceso.', 'warn');
        return;
      }
      state.token = token;
      state.authFailed = false;
      state.accountsLoaded = false;
      hideTokenGate();
      renderSkeletons();
      pollLoop();
    });
  }

  function init() {
    state.token = readToken();
    bindEvents();
    initMultiPreferences();

    const savedView = safeStorageGet('rm_view');
    setView(VIEW_META[savedView] ? savedView : 'accounts', { persist: false });
    renderSkeletons();
    renderRuntime();

    if (!state.token) {
      showTokenGate();
      return;
    }

    hideTokenGate();
    pollLoop();
  }

  init();
})();

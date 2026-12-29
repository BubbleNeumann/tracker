export const $ = selector => document.querySelector(selector);
export const state = { project:null, all:false, tags:[], running:[], stats:false, version:null };
export const selected = new Set();
let secondary = 0, generation = 0, busy = false, loading = false, offset = 0;
const channel = window.BroadcastChannel && new BroadcastChannel('tracker-session');

export function element(tag, text, cls) {
  const node = document.createElement(tag);
  if (text != null) node.textContent = text;
  if (cls) node.className = cls;
  return node;
}
export function button(text, action, cls) {
  const node = element('button', text, cls);
  node.type = 'button';
  node.onclick = () => Promise.resolve().then(action).catch(report);
  return node;
}
export function tint(node, color) {
  node.style.setProperty('--color', /^#[0-9a-f]{6}$/i.test(color) ? color : '#7cff2e');
  return node;
}
export function report(error) {
  if (error.name === 'AbortError') return;
  const box = $('dialog[open] [role=alert]') || $('#error');
  box.hidden = false;
  box.replaceChildren(document.createTextNode(error.message || 'Request failed'),
    button('Dismiss', () => box.hidden = true));
  if (error instanceof TypeError || ($('main').hidden && $('#login').hidden))
    box.append(button('Reload page', () => location.reload()));
}
const exclusive = fn => navigator.locks ? navigator.locks.request('tracker-session', fn) : fn();
function signOut() {
  generation++;
  $('dialog').close();
  if (!$('main').hidden) {
    $('main').hidden = true;
    $('#title').value = '';
    $('#history').replaceChildren();
    $('#stats').replaceChildren();
    location.reload();
    return;
  }
  $('#login').hidden = false;
  $('#login').reset();
  $('#login input').focus();
}
async function request(path, method, data) {
  const start = Date.now();
  const response = await fetch('/api/' + path, {
    method, headers: {'X-Tracker':'web', 'Content-Type':'application/json'},
    body: data == null ? undefined : JSON.stringify(data),
    signal: AbortSignal.timeout(15000), mode:'same-origin'
  });
  const time = Number(response.headers.get('X-Server-Time'));
  if (time) offset = time - (start + Date.now()) / 2;
  state.auth = response.headers.get('X-Tracker-Auth') === 'required';
  return response;
}
let renewing;
export async function api(path, method='GET', data) {
  let res = await request(path,method,data);
  if (res.status === 401 && path !== 'auth/login') {
    renewing ??= exclusive(() => request('auth/refresh','POST')).finally(() => renewing = null);
    const refresh = await renewing;
    if (refresh.ok) res = await request(path,method,data);
    else res = refresh;
    if (res.status === 401) {
      signOut();
      throw new DOMException('Signed out','AbortError');
    }
  }
  if (!res.ok) {
    const {detail} = await res.json().catch(() => ({}));
    throw new Error(typeof detail === 'string' ? detail : 'Unable to save or load data (' + res.status + ')');
  }
  return res.status === 204 ? null : res.json();
}
export async function logout() {
  await api('auth/logout','POST');
  channel?.postMessage('logout');
  location.reload();
}
if (channel) channel.onmessage = () => location.reload();
$('#login').onsubmit = async event => {
  event.preventDefault();
  const form = event.target;
  form.querySelector('button').disabled = true;
  try {
    await exclusive(() => api('auth/login','POST',Object.fromEntries(new FormData(form))));
    channel?.postMessage('login');
    location.reload();
  } catch (e) { report(e); }
  finally { form.querySelector('button').disabled = false; }
};

export function duration(entry) {
  const end = entry.end_time || entry.paused_at;
  return Math.max(0, ((end ? Date.parse(end) : Date.now()+offset) - Date.parse(entry.start_time))/1000 - entry.paused_seconds);
}
export const pad = n => String(n).padStart(2,'0');
export const clock = n => [Math.floor(n/3600), Math.floor(n/60)%60, Math.floor(n)%60].map(pad).join(':');
export const current = () => state.running.find(e => e.project_id === state.project?.id);
function tick() {
  for (const node of document.querySelectorAll('[data-timer]')) {
    const entry = state.running.find(e => e.id === Number(node.dataset.timer));
    if (entry) node.textContent = clock(duration(entry));
  }
}
function resetDraft() {
  selected.clear();
  $('#title').value = '';
}
export async function edit(kind, item) {
  const id = generation;
  const valid = () => id === generation && !busy;
  const editors = await import('./editors.js');
  if (!valid()) return;
  if (kind === 'entry') return editors.entry(item, valid);
  editors.named(kind,item);
}
function tagBar(tags) {
  for (const name of selected) if (!tags.some(t => t.name === name)) selected.delete(name);
  $('#tags').replaceChildren();
  for (const tag of tags) {
    const pair = tint(element('div',null,'chip pair'),tag.color);
    const chip = button(tag.name, () => {
      if (!selected.delete(tag.name)) selected.add(tag.name);
      chip.setAttribute('aria-pressed',selected.has(tag.name));
    });
    chip.setAttribute('aria-pressed',selected.has(tag.name));
    const pencil = button('✎',() => edit('tag',tag));
    pencil.title = 'Edit tag '+tag.name;
    pencil.setAttribute('aria-label',pencil.title);
    pair.append(chip,pencil);
    $('#tags').append(pair);
  }
  $('#tags').append(button('+ New tag',() => edit('tag'),'chip muted'));
}
$('#runningTitle').onclick = () => edit('entry',current()).catch(report);

function render() {
  const {project,all,tags,running,stats} = state;
  $('main').hidden = false;
  $('#selector strong').textContent = all ? 'All projects' : project?.name || 'No project';
  tint($('#selector i'), all ? null : project?.color);
  $('#timer').hidden = stats;
  $('#stats').hidden = !stats;
  $('#timerTab').setAttribute('aria-pressed',!stats);
  $('#statsTab').setAttribute('aria-pressed',stats);
  tagBar(tags);
  const entry = current();
  $('#start').hidden = !!entry || all || !project;
  $('#active').hidden = !entry || all;
  if (entry) {
    $('#runningTitle').textContent = entry.title;
    $('#paused').hidden = !entry.paused_at;
    $('#pause').textContent = entry.paused_at ? 'Resume' : 'Pause';
    $('#clock').dataset.timer = entry.id;
    $('#badges').replaceChildren(...entry.tags.map(name =>
      tint(element('span', name, 'chip'), tags.find(t => t.name === name)?.color)));
  }
  $('#others').replaceChildren();
  for (const other of running) {
    if (other === entry && !all && !stats) continue;
    const link = button('', () => switchTo(other.project_id,false));
    const time = element('span');
    time.dataset.timer = other.id;
    link.title = other.project_name;
    link.append(tint(element('i'),other.project_color),element('span',other.project_name,'timer-project'));
    if (other.paused_at) link.append('Ⅱ');
    link.append(time);
    $('#others').append(link);
  }
  tick();
}
export async function reload(poll=false, selection) {
  if (!$('#login').hidden) return;
  if (poll && (secondary === generation || loading || busy || $('dialog').open || document.hidden)) return;
  const id = ++generation;
  loading = true;
  const params = new URLSearchParams();
  const requested = selection?.id ?? state.project?.id;
  if (requested != null) params.set('project_id',requested);
  if (poll && state.version != null) params.set('since',state.version);
  try {
    const data = await api('projects/current?' + params);
    if (id !== generation || data.unchanged) return;
    const changed = selection || data.project?.id !== state.project?.id;
    if (changed) resetDraft();
    if (selection) Object.assign(state, {all:selection.id == null, stats:selection.stats});
    const {version,...rest} = data;
    Object.assign(state,rest);
    render();
    if (!performance.getEntriesByName('timer-frame').length)
      requestAnimationFrame(() => performance.mark('timer-frame'));
    const valid = () => id === generation;
    state.version = null;
    if (changed || !state.project) {
      $('#history').replaceChildren();
      $('#stats').replaceChildren();
    }
    // Secondary data must never hold timer actions behind a history request.
    secondary = id;
    const module = state.stats ? import('./stats.js') : import('./history.js');
    module.then(async history => {
      if (!valid()) return;
      await history.show(valid);
      if (valid()) state.version = version;
    }).catch(e => { if (valid()) report(e); }).finally(() => { if (valid()) secondary = 0; });
  } catch (e) { if (id === generation) report(e); }
  finally { if (id === generation) loading = false; }
}
export async function switchTo(id,stats=state.stats) {
  if (busy) return;
  busy = true;
  $('main').inert = true;
  try { await reload(false, {id,stats}); }
  finally { busy = false; if ($('main')) $('main').inert = false; }
}
export async function mutate(fn) {
  if (busy) return;
  busy = true;
  generation++;
  $('main').inert = true;
  try {
    await fn();
    $('dialog').close();
    await reload();
  } catch (e) {
    report(e);
    if (!$('dialog').open) await reload();
  } finally { busy = false; $('main').inert = false; loading = false; }
}
$('#start').onsubmit = event => {
  event.preventDefault();
  mutate(async () => {
    await api('timer/start','POST',{project_id:state.project.id,title:$('#title').value,tags:[...selected]});
    resetDraft();
  });
};
function timerAction(action) {
  return mutate(() => api('timer/'+action+'?project_id='+state.project.id,'POST'));
}
$('#pause').onclick = () => timerAction(current().paused_at ? 'resume' : 'pause');
$('#stop').onclick = () => timerAction('stop');
$('#selector').onclick = () => import('./projects.js').then(m => m.toggle()).catch(report);
for (const [tab,stats] of [['#timerTab',false],['#statsTab',true]]) {
  $(tab).onclick = () => {
    if (stats !== state.stats) {
      state.stats = stats;
      $('#stats').replaceChildren();
      render();
      reload();
    }
  };
}
setInterval(tick,1000);
setInterval(() => reload(true),10000);
document.addEventListener('visibilitychange', () => reload(true));
reload();

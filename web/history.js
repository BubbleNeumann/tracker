import { $, api, state, element, button, duration, clock, mutate, report, edit, reload, pad } from './main.js';

export function dayKey(date) {
  return [date.getFullYear(),pad(date.getMonth()+1),pad(date.getDate())].join('-');
}
const dayOf = entry => dayKey(new Date(entry.start_time));
const dayFormat = new Intl.DateTimeFormat('en-GB',{day:'numeric',month:'long',year:'numeric'});
const timeFormat = new Intl.DateTimeFormat('en-GB',{hour:'2-digit',minute:'2-digit'});
const root = $('#history');
let active;

function card(entry, names) {
  const view = element('div',null,'entry row');
  const body = button('', () => edit('entry',entry), 'entry-body');
  body.append(element('strong',entry.title));
  if (state.all) body.append(element('small',names.get(entry.project_id)));
  const info = element('div',null,'meta');
  const times = [entry.start_time,entry.end_time].map(t => timeFormat.format(new Date(t)));
  info.append(element('b',clock(duration(entry))), ' ', times.join(' – '));
  for (const tag of entry.tags) info.append(element('span',tag,'tag'));
  body.append(info);
  const resume = button('▷',async () => {
    const running = state.running.find(r => r.project_id === entry.project_id);
    if (running && !confirm('Stop “'+running.title+'” and continue “'+entry.title+'”?')) return;
    await mutate(() => api('entries/'+entry.id+'/continue','POST',{running_id:running?.id ?? null,project_id:entry.project_id}));
  },'icon');
  resume.title = 'Continue entry';
  const remove = button('×', () => {
    if (confirm('Delete “'+entry.title+'”?')) return mutate(() => api('entries/'+entry.id,'DELETE'));
  },'icon');
  remove.title = 'Delete entry';
  view.append(body,resume,remove);
  return view;
}
function renderDays(entries, names) {
  const days = new Map();
  for (const entry of entries) {
    const key = dayOf(entry);
    if (!days.has(key)) days.set(key,[]);
    days.get(key).push(entry);
  }
  const fragment = document.createDocumentFragment();
  for (const group of days.values()) {
    const heading = element('h3',dayFormat.format(new Date(group[0].start_time)),'row');
    heading.append(element('small',clock(group.reduce((sum,e) => sum + duration(e),0))));
    const panel = element('div',null,'card day');
    for (const entry of group) panel.append(card(entry,names));
    fragment.append(heading,panel);
  }
  return fragment;
}

export function clear() {
  active?.observer.disconnect();
  active = null;
  root.replaceChildren();
}
export async function show(valid) {
  const filter = state.all ? 'all' : state.project?.id;
  if (!filter) { clear(); return; }
  const minimum = active?.filter === filter ? active.count : 0;
  if (active?.filter !== filter) clear();
  active?.observer.disconnect();
  const names = new Map();
  if (state.all) {
    for (const p of await api('projects')) names.set(p.id,p.name);
    if (!valid()) return;
  }
  const params = new URLSearchParams({limit:51});
  if (!state.all) params.set('project_id',filter);
  const more = button('Load older entries', () => page(), 'more');
  const context = {filter,count:0,observer:new IntersectionObserver(entries => {
    if (entries.some(e => e.isIntersecting)) page().catch(report);
  },{rootMargin:'200px'})};
  active = context;
  let pending = false;
  const seen = new Set();
  async function page(first=false) {
    if (pending || active !== context) return;
    pending = more.disabled = true;
    const batch = [];
    const query = new URLSearchParams(params);
    let next;
    try {
      // Keep reading until at least one full local day can be displayed.
      for (;;) {
        const {entries} = await api('entries?'+query);
        if (active !== context || (first && !valid())) return;
        next = entries.length === 51 ? entries.pop() : null;
        batch.push(...entries);
        if (!next) break;
        if (batch.length >= (first ? minimum : 1)) {
          const boundary = batch.findLastIndex(e => dayOf(e) !== dayOf(next));
          if (boundary >= 0 && (!first || boundary+1 >= minimum)) {
            batch.length = boundary+1;
            break;
          }
        }
        query.set('before',batch.at(-1).start_time);
        query.set('before_id',batch.at(-1).id);
      }
      if (first) root.replaceChildren();
      more.remove();
      context.observer.disconnect();
      if (batch.length) {
        params.set('before',batch.at(-1).start_time);
        params.set('before_id',batch.at(-1).id);
      }
      const fresh = batch.filter(e => !seen.has(e.id));
      for (const e of fresh) seen.add(e.id);
      context.count = seen.size;
      root.append(renderDays(fresh,names));
      if (!seen.size) root.append(element('p','No entries yet.','empty'));
      if (next) {
        root.append(more);
        context.observer.observe(more);
      }
    } catch (e) {
      if (active !== context) return;
      context.observer.disconnect();
      if (first) {
        state.version = null;
        root.replaceChildren(button('Retry history', () => reload()));
      }
      throw e;
    } finally { pending = more.disabled = false; }
  }
  await page(true);
}

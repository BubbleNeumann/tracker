import { $, api, state, tint, element, button, duration, clock, mutate, report, edit, reload } from './main.js';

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
  for (const tag of entry.tags) info.append(tint(element('span',tag,'tag'),entry.tag_colors?.[tag]));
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
function renderDay(entries, names) {
  const section = element('section');
  const heading = element('h3',dayFormat.format(new Date(entries[0].start_time)),'row');
  heading.append(element('small',clock(entries.reduce((sum,e) => sum + duration(e),0))));
  const panel = element('div',null,'card day');
  for (const entry of entries) panel.append(card(entry,names));
  section.append(heading,panel);
  return section;
}

export function clear() {
  active?.observer.disconnect();
  active = null;
  root.replaceChildren();
}

export async function show(valid) {
  const filter = state.all ? 'all' : state.project?.id;
  if (!filter) { clear(); return; }
  const timezone = Intl.DateTimeFormat().resolvedOptions().timeZone;
  if (active?.filter !== filter || active?.timezone !== timezone) clear();
  const cached = active?.cache;
  active?.observer.disconnect();
  const params = new URLSearchParams({timezone});
  if (!state.all) params.set('project_id',filter);
  const more = button('Load older entries', loadMore, 'more');
  const observer = new IntersectionObserver(records => {
    if (records.some(r => r.isIntersecting)) loadMore().catch(report);
  },{rootMargin:'200px'});
  const context = {filter,timezone,observer,cache:cached};
  active = context;
  const current = () => active === context && !state.stats;

  function apply(data, names) {
    const days = context.cache?.days ?? new Map();
    for (const key of data.removed) days.delete(key);
    for (const [key,day] of Object.entries(data.days)) days.set(key,day);
    const fragment = document.createDocumentFragment();
    for (const key of [...days.keys()].sort().reverse()) {
      const day = days.get(key);
      if (!day.node || (state.all && day.entries.some(e =>
        names.get(e.project_id) !== context.cache.names.get(e.project_id)))) {
        day.node = renderDay(day.entries,names);
      }
      fragment.append(day.node);
    }
    context.cache = {days,names,oldest:data.oldest};
    observer.disconnect();
    if (!days.size) fragment.append(element('p','No entries yet.','empty'));
    if (data.oldest) fragment.append(more);
    root.replaceChildren(fragment);
    if (data.oldest) observer.observe(more);
  }

  async function loadMore() {
    if (!current() || more.disabled || !context.cache?.oldest) return;
    more.disabled = true;
    try {
      const query = new URLSearchParams(params);
      query.set('until',context.cache.oldest);
      const data = await api('entries/history?'+query,'POST');
      if (current()) apply(data,context.cache.names);
    } finally { more.disabled = false; }
  }

  try {
    const query = new URLSearchParams(params);
    let known;
    if (cached) {
      known = Object.fromEntries([...cached.days].map(([key,day]) => [key,day.digest]));
      if (cached.oldest) query.set('oldest',cached.oldest);
    }
    const [data,projects] = await Promise.all([
      api('entries/history?'+query,'POST',known),
      state.all ? api('projects') : []
    ]);
    if (current() && valid()) apply(data,new Map(projects.map(p => [p.id,p.name])));
  } catch (e) {
    if (!current() || !valid()) return;
    root.replaceChildren(button('Retry history', () => reload()));
    throw e;
  }
}

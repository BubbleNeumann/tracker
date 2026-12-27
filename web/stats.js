import { $, api, state, element, button, clock, tint, pad } from './main.js';

const root = $('#stats');
let year = new Date().getFullYear();
function key(date) {
  return [date.getFullYear(),pad(date.getMonth()+1),pad(date.getDate())].join('-');
}
function card(title) {
  const block = element('div',null,'card');
  block.append(element('h3',title));
  return block;
}
function calendar(daily, max) {
  const box = card('Calendar · '+year);
  const title = box.firstChild;
  const grid = element('div',null,'calendar');
  const details = element('output','Select a day to see its duration');
  const scroller = element('div',null,'scroll');
  scroller.append(grid);
  const controls = element('div',null,'row');
  function draw() {
    title.textContent = 'Calendar · '+year;
    const first = new Date(year,0,1);
    const start = (first.getDay()+6)%7;
    const today = key(new Date());
    grid.replaceChildren();
    for (let week=0; week<54; week++) {
      const monday = new Date(year,0,1-start+week*7);
      if (monday.getFullYear()>year) break;
      const column = element('div');
      column.append(element('small',monday.getDate()<=7 ?
        monday.toLocaleString('en',{month:'short'}) : ''));
      for (let i=0;i<7;i++) {
        const date = new Date(year,0,1-start+week*7+i);
        const day = key(date), seconds = daily.get(day) || 0;
        const cell = element(date.getFullYear() === year ? 'button' : 'span');
        if (date.getFullYear() === year) {
          cell.title = day+' · '+clock(seconds);
          cell.setAttribute('aria-label',cell.title);
          cell.onclick = cell.onfocus = () => details.textContent = cell.title;
          cell.dataset.level = Math.ceil(4*seconds/max);
          if (day === today) cell.className = 'today';
        }
        column.append(cell);
      }
      grid.append(column);
    }
    requestAnimationFrame(() => {
      const current = grid.querySelector('.today');
      scroller.scrollLeft = current ? current.offsetLeft-scroller.clientWidth/2 : 0;
    });
  }
  for (const [label,text,action] of [
    ['Previous year','‹',()=>year--],['Today','Today',()=>year=new Date().getFullYear()],['Next year','›',()=>year++]
  ]) {
    const control = button(text,() => { action(); draw(); });
    control.title = label;
    controls.append(control);
  }
  box.append(controls,scroller,details);
  draw();
  return box;
}

export async function show(valid) {
  if (!state.project) {root.replaceChildren(element('p','Create a project first.'));return;}
  const filter = state.all ? 'all' : state.project.id;
  const params = new URLSearchParams({details:true,project_id:filter,timezone:Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC'});
  const data = await api('stats?'+params);
  if (!valid()) return;
  const summary = element('div',null,'summary');
  for (const [title,value,detail] of [
    ['Total time',clock(data.total_seconds)],['Sessions',data.sessions],
    ['Longest session',clock(data.longest_seconds),data.longest_label]
  ]) {
    const block = card(title);
    block.append(element('b',value));
    if (detail) block.append(element('p',detail));
    summary.append(block);
  }
  const tags = card('Time by tag');
  if (!data.by_tag.length) tags.append(element('small','No tagged time yet.'));
  for (const row of data.by_tag) {
    const label = element('div',null,'row');
    label.append(tint(element('i'),row.project_color),element('span',row.tag+' · '+row.project_name),clock(row.seconds));
    const bar = element('progress');
    bar.max = data.by_tag[0].seconds || 1;
    bar.value = row.seconds;
    tags.append(label,bar);
  }
  const daily = new Map(data.daily.map(d=>[d.date,d.seconds]));
  const activity = card('Daily activity · last 30 days');
  const chart = element('div',null,'chart');
  const detail = element('output','Select a bar for its duration');
  const now = new Date();
  const days = Array.from({length:30},(_,i) => key(new Date(now.getFullYear(),now.getMonth(),now.getDate()-29+i)));
  const max = Math.max(1,...days.map(day=>daily.get(day) || 0));
  for (const day of days) {
    const value = daily.get(day) || 0;
    const bar = element('button');
    bar.style.height = Math.max(2,value/max*100)+'%';
    bar.title = day+' · '+clock(value);
    bar.setAttribute('aria-label',bar.title);
    bar.onclick = bar.onfocus = () => detail.textContent = bar.title;
    chart.append(bar);
  }
  const dates = element('div',null,'row');
  dates.append(element('small',days[0]),element('small','Today'));
  activity.append(chart,dates,detail);
  const scroll = $('.scroll')?.scrollLeft;
  root.replaceChildren(summary,tags,activity,calendar(daily,data.daily.reduce((m,d)=>Math.max(m,d.seconds),1)));
  if (scroll != null) requestAnimationFrame(()=>{ if ($('.scroll')) $('.scroll').scrollLeft=scroll; });
}

import { $, api, state, element, button, edit, tint, switchTo, reload, logout, report } from './main.js';

const menu = $('#menu');
const trigger = $('#selector');
let revision = 0;
function close() {
  revision++;
  menu.hidden = true;
  trigger.setAttribute('aria-expanded','false');
}
document.addEventListener('pointerdown', e => {
  if (!e.target.closest('header')) close();
});
document.addEventListener('keydown', e => {
  if (e.key === 'Escape' && !menu.hidden) {close();trigger.focus();}
});
function choose(fn) {
  return () => { close(); return fn(); };
}
export async function toggle() {
  if (!menu.hidden) return close();
  const id = ++revision;
  menu.hidden = false;
  trigger.setAttribute('aria-expanded','true');
  menu.replaceChildren(element('p','Loading projects…'));
  try {
    const projects = await api('projects');
    if (revision !== id) return;
    const list = element('div',null,'project-list');
    const order = () => [...list.children].map(row => Number(row.dataset.id));
    let saving = false;
    async function save(previous) {
      const ordered = order();
      if (previous.every((value,i) => value === ordered[i])) return;
      saving = true;
      list.inert = true;
      try {
        await api('projects/order','PUT',{previous,ordered});
        await reload(true);
      } catch (e) {
        if (id === revision) close();
        report(e);
      } finally { saving = false; list.inert = false; }
    }

    function draggable(row,project) {
      const handle = element('button','⠿','handle');
      handle.title = 'Reorder '+project.name+' (drag or use arrow keys)';
      handle.onkeydown = e => {
        if (saving || !['ArrowUp','ArrowDown'].includes(e.key)) return;
        e.preventDefault();
        const previous = order();
        if (e.key === 'ArrowUp') row.previousElementSibling?.before(row);
        else row.nextElementSibling?.after(row);
        handle.focus();
        save(previous).then(() => { if (!menu.hidden) handle.focus(); });
      };
      handle.onpointerdown = e => {
        if (saving || e.button !== 0 || !e.isPrimary) return;
        e.preventDefault();
        const previous = order();
        const bounds = list.getBoundingClientRect();
        // Keep capture on the list while rows move between siblings.
        list.setPointerCapture(e.pointerId);
        row.classList.add('moving');
        let y = e.clientY, frame;
        function drag(final=false) {
          const edge = y < bounds.top+20 ? -7 : y > bounds.bottom-20 ? 7 : 0;
          list.scrollTop += edge;
          const index = Math.max(0,Math.min(projects.length-1,
            Math.floor((list.scrollTop+y-bounds.top)/row.offsetHeight)));
          const target = list.children[index];
          if (target !== row) {
            if (index > [...list.children].indexOf(row)) target.after(row);
            else target.before(row);
          }
          if (!final) frame = requestAnimationFrame(() => drag());
        }
        list.onpointermove = event => {y = event.clientY;};
        function finish(event) {
          cancelAnimationFrame(frame);
          row.classList.remove('moving');
          list.onpointermove = list.onpointerup = list.onlostpointercapture = null;
          if (event.type === 'pointerup') { y = event.clientY; drag(true); save(previous); }
          else for (const key of previous) list.append(list.querySelector('[data-id="'+key+'"]'));
        }
        list.onpointerup = list.onlostpointercapture = finish;
        drag();
      };
      return handle;
    }

    for (const project of projects) {
      const row = element('div',null,'row');
      row.dataset.id = project.id;
      if (projects.length > 1) row.append(draggable(row,project));
      const select = button('',choose(() => switchTo(project.id)),'choose');
      select.append(tint(element('i'),project.color),element('span',project.name));
      if (!state.all && project.id === state.project?.id) select.setAttribute('aria-current','true');
      const pencil = button('✎',choose(() => edit('project',project)),'icon');
      pencil.title = 'Edit '+project.name;
      row.append(select,pencil);
      list.append(row);
    }
    const tools = element('div',null,'menu-tools');
    const more = button('•••',() => {
      tools.hidden = !tools.hidden;
      more.setAttribute('aria-expanded',!tools.hidden);
    });
    more.title = 'More options';
    tools.hidden = true;
    tools.append(button('All projects',choose(() => switchTo(null))));
    if (state.project) tools.append(button('Add entry',choose(() => edit('entry'))));
    tools.append(button('Refresh',choose(() => reload())));
    if (state.auth) tools.append(button('Log out',choose(logout)));
    const bottom = element('div',null,'row');
    bottom.append(button('+ New Project',choose(() => edit('project'))),more);
    menu.replaceChildren(list,bottom,tools);
  } catch (e) { if (id === revision) {close(); report(e);} }
}

import { $, api, state, element, button, mutate, tint, report, selected } from './main.js';

const dialog = $('dialog');
function field(form, label, value='', type='text') {
  const wrapper = element('label',label);
  const control = element(type === 'select' ? 'select' : 'input');
  if (type !== 'select') control.type = type;
  control.value = value;
  wrapper.append(control);
  form.append(wrapper);
  return control;
}

function open(form, submit, remove) {
  const error = element('p');
  error.role = 'alert';
  error.hidden = true;
  const actions = element('div',null,'row actions');
  if (remove) actions.append(button('Delete',remove,'delete'));
  actions.append(button('Cancel',() => dialog.close()),element('button','Save','primary'));
  form.append(error,actions);
  form.onsubmit = event => {
    event.preventDefault();
    mutate(submit);
  };
  dialog.replaceChildren(form);
  dialog.showModal();
}

export function named(kind, item) {
  const project = kind === 'project';
  const base = project ? 'projects' : 'tags';
  const url = base + (item ? '/' + item.id : '');
  const form = element('form');
  form.append(element('h2',(item ? 'Edit ' : 'New ')+kind));
  const name = field(form,'Name',item?.name);
  name.required = true;
  const color = field(form,'Color',item?.color || '#7cff2e','color');
  const id = state.project?.id;
  open(form,async () => {
    const body = {name:name.value.trim(),color:color.value};
    if (!project && !item) body.project_id = id;
    if (!project && !item?.color && color.value === '#7cff2e') delete body.color;
    await api(url,item ? 'PUT' : 'POST',body);
    if (!project && item && selected.delete(item.name)) selected.add(body.name);
  },item && (() => {
    const warning = project ? ' and all its entries and tags' : '';
    if (confirm('Delete “'+item.name+'”'+warning+'?')) return mutate(() => api(url,'DELETE'));
  }));
}

function localTime(date) {
  return new Date(date.getTime()-date.getTimezoneOffset()*60000).toISOString().slice(0,19);
}
export async function entry(item,valid) {
  const projects = await api('projects');
  if (!valid()) return;
  if (!projects.length) throw new Error('Create a project first.');
  const form = element('form');
  form.append(element('h2',item ? 'Edit entry' : 'Add entry'));
  const title = field(form,'Title',item?.title);
  const project = field(form,'Project','','select');
  for (const p of projects) project.add(new Option(p.name,p.id));
  project.value = item?.project_id ?? state.project?.id ?? projects[0].id;
  const times = [];
  function dateField(label,key,fallback) {
    const input = field(form,label,localTime(new Date(item?.[key] || fallback)),'datetime-local');
    input.step = 1;
    input.required = true;
    times.push({input,initial:input.value,key});
  }
  dateField('Start time','start_time',Date.now()-3600000);
  if (!item || item.end_time) dateField('End time','end_time',Date.now());
  const choices = element('div',null,'tags');
  form.append(choices);
  const names = new Set(item?.tags);
  let tags = [];
  function draw() {
    choices.replaceChildren();
    for (const name of new Set([...tags.map(t=>t.name),...names])) {
      const chip = button(name,() => {
        if (!names.delete(name)) names.add(name);
        draw();
      },'chip');
      chip.setAttribute('aria-pressed',names.has(name));
      choices.append(tint(chip,tags.find(t => t.name === name)?.color));
    }
  }
  async function loadTags() {
    const id = project.value;
    const result = await api('tags?project_id='+id);
    if (id === project.value) {tags = result; draw();}
  }
  project.onchange = () => { tags = []; draw(); loadTags().catch(report); };
  const tag = field(form,'New tag');
  function addTag() {
    if (tag.value.trim()) names.add(tag.value.trim());
    tag.value = '';
    draw();
  }
  tag.onkeydown = event => {
    if (event.key === 'Enter') { event.preventDefault(); addTag(); }
  };
  form.append(button('+ Add tag',addTag));
  draw();
  open(form,async () => {
    addTag();
    const body = {title:title.value.trim() || 'Untitled',project_id:Number(project.value),tags:[...names]};
    for (const {key,input,initial} of times) {
      if (!item || input.value !== initial) body[key] = new Date(input.value).toISOString();
    }
    await api(item ? 'entries/'+item.id : 'entries',item ? 'PUT' : 'POST',body);
  },item && (() => {
    if (confirm('Delete “'+item.title+'”?')) return mutate(() => api('entries/'+item.id,'DELETE'));
  }));
  await loadTags();
}

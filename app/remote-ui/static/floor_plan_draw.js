import { t } from './localization.js';
import { api } from './core.js';
import { modalShell } from './widgets.js';

const SVG = 'http://www.w3.org/2000/svg';
const el = (tag, cls, text) => {
  const n = document.createElement(tag);
  if (cls) n.className = cls;
  if (text != null) n.textContent = text;
  return n;
};

// A picture the page can show: a web address as it is, an uploaded one
// (ks-image:name) fetched with the page's sign-in. Null for anything else
// (a /local/ path is on Home Assistant, which this page cannot reach).
export async function pictureUrl(src) {
  if (/^https?:\/\//i.test(src)) return src;
  const m = /^ks-image:(.+)$/.exec(src);
  if (!m) return null;
  const res = await api(`/api/dashboards/image?name=${encodeURIComponent(m[1])}`);
  return res.ok ? URL.createObjectURL(await res.blob()) : null;
}

// Rooms are drawn by clicking their corners on the picture. Resolves to the
// rooms object ({ name: [[x, y], ...] }, 0 to 1 across the picture) when
// saved, null when cancelled.
export async function drawRooms({ image, rooms }) {
  const url = await pictureUrl(image || '');
  return new Promise((resolve) => {
    // Points may be [x, y] or {x, y}; the editor works with pairs.
    const next = Object.fromEntries(Object.entries(rooms || {}).map(([k, v]) => [k,
      (Array.isArray(v) ? v : []).map((q) => (Array.isArray(q) ? [q[0], q[1]] : [q?.x, q?.y]))]));
    let points = [];
    let editing = '';
    const done = (v) => { modal.close(); resolve(v); };
    const modal = modalShell({ title: t('nativeDashboardsFloorPlanRooms'), width: 920, onDismiss: () => done(null) });
    if (!url) {
      modal.body.append(el('p', null, t('nativeDashboardsFloorPlanNoPicture')));
      const ok = el('button', 'btn', t('commonClose'));
      ok.addEventListener('click', () => done(null));
      modal.foot.append(ok);
      return;
    }
    const stage = el('div');
    stage.style.cssText = 'position:relative;display:inline-block;max-width:100%;cursor:crosshair';
    const img = el('img');
    img.src = url;
    img.style.cssText = 'display:block;max-width:100%;max-height:60vh';
    const svg = document.createElementNS(SVG, 'svg');
    svg.setAttribute('viewBox', '0 0 1 1');
    svg.setAttribute('preserveAspectRatio', 'none');
    svg.style.cssText = 'position:absolute;inset:0;width:100%;height:100%';
    stage.append(img, svg);
    const name = el('input', 'field');
    name.type = 'text';
    name.placeholder = t('nativeDashboardsFloorPlanRoomName');
    const list = el('div');
    const poly = (pts, active) => {
      const p = document.createElementNS(SVG, 'polygon');
      p.setAttribute('points', pts.map((q) => q.join(',')).join(' '));
      p.setAttribute('fill', active ? 'rgba(255,170,0,.25)' : 'rgba(0,120,255,.2)');
      p.setAttribute('stroke', active ? '#ffaa00' : '#0078ff');
      p.setAttribute('stroke-width', '2');
      p.setAttribute('vector-effect', 'non-scaling-stroke');
      return p;
    };
    const paint = () => {
      svg.replaceChildren(...Object.entries(next).filter(([k]) => k !== editing).map(([k, v]) => poly(v, false)));
      if (points.length) {
        svg.appendChild(poly(points, true));
        points.forEach(([x, y]) => {
          const c = document.createElementNS(SVG, 'circle');
          c.setAttribute('cx', x); c.setAttribute('cy', y); c.setAttribute('r', '0.006');
          c.setAttribute('fill', '#ffaa00');
          svg.appendChild(c);
        });
      }
      list.replaceChildren(...Object.keys(next).map((k) => {
        const row = el('div');
        const edit = el('button', 'btn-text', k);
        edit.addEventListener('click', () => { editing = k; name.value = k; points = next[k].map((q) => [...q]); paint(); });
        const rm = el('button', 'btn-text', '×');
        rm.title = t('commonRemove');
        rm.addEventListener('click', () => { delete next[k]; paint(); });
        row.append(edit, rm);
        return row;
      }));
    };
    stage.addEventListener('click', (e) => {
      const r = img.getBoundingClientRect();
      const x = Math.min(1, Math.max(0, (e.clientX - r.left) / r.width));
      const y = Math.min(1, Math.max(0, (e.clientY - r.top) / r.height));
      points.push([Math.round(x * 1000) / 1000, Math.round(y * 1000) / 1000]);
      paint();
    });
    const button = (label, fn, cls = 'btn-text') => {
      const b = el('button', cls, label);
      b.type = 'button';
      b.addEventListener('click', fn);
      return b;
    };
    const keep = () => {
      const key = name.value.trim();
      if (!key || points.length < 3) return false;
      if (editing && editing !== key) delete next[editing];
      next[key] = points;
      points = []; editing = ''; name.value = '';
      return true;
    };
    const finish = button(t('nativeDashboardsFloorPlanFinishRoom'), () => { if (keep()) paint(); });
    const undo = button(t('nativeDashboardsFloorPlanUndo'), () => { points.pop(); paint(); });
    const tools = el('div');
    tools.append(name, finish, undo);
    modal.body.append(el('p', null, t('nativeDashboardsFloorPlanDrawHelp')), stage, tools, list);
    modal.foot.append(
      button(t('commonCancel'), () => done(null)),
      button(t('commonSave'), () => { keep(); done(next); }, 'btn'),
    );
    paint();
  });
}

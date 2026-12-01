// Minimal festive accents in Vovy colors. Each returns an absolutely positioned HTML string.
const FESTIVE = (() => {
  let seed = 7;
  const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  const BULBS = ['#3faaf6', '#ffd84d', '#76dbd1', '#ff6b6b', '#c9c6ff'];

  // String of lights hanging in a gentle curve. y = top of the wire, sag = droop in px.
  function lights({ x = 0, y = 0, w = 1080, sag = 26, n = 22, wire = '#5a6b85', dim = 1 } = {}) {
    const pts = Array.from({ length: n }, (_, i) => {
      const t = (i + .5) / n, px = t * w, py = 4 * sag * t * (1 - t) + 6;
      return [px, py];
    });
    const bulbs = pts.map(([px, py], i) => {
      const c = BULBS[i % BULBS.length], a = Math.atan2(4 * sag * (1 - 2 * (i + .5) / n), w) * 180 / Math.PI;
      return `<g transform="translate(${px} ${py}) rotate(${a})"><rect x="-3" y="-2" width="6" height="7" rx="1.5" fill="${wire}"/>
        <ellipse cx="0" cy="14" rx="7" ry="11" fill="${c}" opacity="${dim}" style="filter:drop-shadow(0 0 7px ${c})"/>
        <ellipse cx="-2" cy="10" rx="2" ry="4" fill="#fff" opacity=".6"/></g>`;
    }).join('');
    return `<svg style="position:absolute;left:${x}px;top:${y}px;overflow:visible;pointer-events:none" width="${w}" height="${sag + 40}">
      <path d="M0 4 Q ${w / 2} ${2 * sag + 8} ${w} 4" stroke="${wire}" stroke-width="2" fill="none" opacity=".7"/>${bulbs}</svg>`;
  }

  // Sparse snow: soft dots plus a few six-arm flakes, kept inside a box.
  function snow({ x0 = 0, y0 = 0, x1 = 1080, y1 = 1350, n = 40, color = '#fff', op = .8, flakes = 6 } = {}) {
    let s = '';
    for (let i = 0; i < n; i++) {
      const x = x0 + rnd() * (x1 - x0), y = y0 + rnd() * (y1 - y0), r = 1.5 + rnd() * 3.5;
      s += `<circle cx="${x}" cy="${y}" r="${r}" fill="${color}" opacity="${(op * (.4 + rnd() * .6)).toFixed(2)}"/>`;
    }
    for (let i = 0; i < flakes; i++) {
      const x = x0 + rnd() * (x1 - x0), y = y0 + rnd() * (y1 - y0), r = 8 + rnd() * 10;
      s += `<g transform="translate(${x} ${y}) rotate(${rnd() * 60})" stroke="${color}" stroke-width="2" stroke-linecap="round" opacity="${op}">` +
        [0, 60, 120].map(a => `<line x1="${-r}" y1="0" x2="${r}" y2="0" transform="rotate(${a})"/>`).join('') + '</g>';
    }
    return `<svg style="position:absolute;inset:0;pointer-events:none" width="1080" height="1350">${s}</svg>`;
  }

  // Gift bow in holographic Vovy blue. (x,y) = knot center.
  let bowId = 0;
  function bow({ x, y, size = 150, rot = 0 } = {}) {
    const id = 'bow' + (bowId++), s = size / 200;
    return `<svg style="position:absolute;left:${x - 100 * s}px;top:${y - 60 * s}px;transform:rotate(${rot}deg);overflow:visible;pointer-events:none;filter:drop-shadow(0 8px 14px rgba(10,60,140,.25))" width="${200 * s}" height="${150 * s}" viewBox="0 0 200 150">
      <defs><linearGradient id="${id}" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#0a84ff"/><stop offset=".45" stop-color="#7cc4ff"/><stop offset=".7" stop-color="#c9c6ff"/><stop offset="1" stop-color="#3faaf6"/></linearGradient></defs>
      <path d="M95 65 L58 140 L76 132 L86 148 L106 70 Z" fill="url(#${id})"/><path d="M105 65 L142 140 L124 132 L114 148 L94 70 Z" fill="url(#${id})"/>
      <path d="M100 60 C 70 8, 8 0, 16 46 C 22 82, 72 80, 100 60 Z" fill="url(#${id})"/>
      <path d="M100 60 C 130 8, 192 0, 184 46 C 178 82, 128 80, 100 60 Z" fill="url(#${id})"/>
      <path d="M100 60 C 78 30, 40 26, 40 48 C 42 64, 76 66, 100 60 Z" fill="#0a5fd0" opacity=".35"/>
      <path d="M100 60 C 122 30, 160 26, 160 48 C 158 64, 124 66, 100 60 Z" fill="#0a5fd0" opacity=".35"/>
      <path d="M40 22 C 60 14, 80 26, 92 48" stroke="#fff" stroke-width="4" fill="none" opacity=".55" stroke-linecap="round"/>
      <rect x="87" y="46" width="26" height="28" rx="10" fill="url(#${id})" stroke="#fff" stroke-opacity=".5" stroke-width="2"/></svg>`;
  }

  // Satin ribbon band (horizontal or vertical) across an area.
  function band({ x, y, w, h, vertical = false, op = 1 }) {
    const dir = vertical ? '90deg' : '180deg';
    return `<div style="position:absolute;left:${x}px;top:${y}px;width:${w}px;height:${h}px;opacity:${op};pointer-events:none;
      background:linear-gradient(${dir},#0a84ff,#7cc4ff 35%,#e3f1ff 50%,#7cc4ff 65%,#0a84ff);box-shadow:0 4px 12px rgba(10,60,140,.18)"></div>`;
  }
  return { lights, snow, bow, band };
})();

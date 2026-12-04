#!/usr/bin/env python3
"""Capture d'écran de terminal en SVG : lance une commande bash et dessine invite + commande + sortie.
Usage : python3 scripts/screen.py <sortie.svg> "<commande>" [--title T] [--max-lines N]
Le titre contient la date et l'heure UTC de la capture (preuve d'horodatage)."""
import argparse, datetime, html, re, subprocess, os
p = argparse.ArgumentParser()
p.add_argument('out'); p.add_argument('cmd')
p.add_argument('--title', default=''); p.add_argument('--max-lines', type=int, default=60)
a = p.parse_args()
now = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%d %H:%M:%S UTC')
r = subprocess.run(['bash', '-c', a.cmd], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env={**os.environ, 'NO_COLOR': '1', 'TERM': 'dumb'})
out = re.sub(r'\x1b\[[0-9;?]*[A-Za-z]', '', r.stdout).replace('\r', '').rstrip('\n').split('\n')
if len(out) > a.max_lines:
    k = a.max_lines // 2
    out = out[:k] + [f'... ({len(out) - a.max_lines} lignes masquées) ...'] + out[-k:]
cwd = os.getcwd().replace(os.path.expanduser('~'), '~')
cwd = re.sub(r'^.*/(flashticket-[^/]+)', r'…/\1', cwd)
import textwrap
COLS = 150
cmd = textwrap.wrap(a.cmd, COLS - len(cwd) - 2, break_on_hyphens=False) or ['']
rows = [('prompt', f'{cwd}$ ', cmd[0])] + [('cont', '  ' + c, '') for c in cmd[1:]]
for l in out:
    l = l.expandtabs(4)
    rows += [('out', l[i:i + COLS], '') for i in range(0, max(len(l), 1), COLS)]
rows += [('rc', f'(code retour : {r.returncode})', '')]
W = 8.4; LH = 19; pad = 16; top = 40
width = int(max(900, min(1800, pad * 2 + W * max(len(t[1]) + len(t[2]) for t in rows))))
height = top + pad + LH * len(rows) + pad
esc = lambda s: html.escape(s.expandtabs(4)).replace(' ', '&#160;')
title = esc(f'{a.title + " — " if a.title else ""}{now}')
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">',
       '<style>text{font-family:"DejaVu Sans Mono",Consolas,Menlo,monospace;font-size:14px}</style>',
       f'<rect width="{width}" height="{height}" rx="8" fill="#0c0c0c"/>',
       f'<rect width="{width}" height="30" rx="8" fill="#2b2b2b"/><rect y="22" width="{width}" height="8" fill="#2b2b2b"/>',
       '<circle cx="18" cy="15" r="6" fill="#ff5f56"/><circle cx="38" cy="15" r="6" fill="#ffbd2e"/><circle cx="58" cy="15" r="6" fill="#27c93f"/>',
       f'<text x="80" y="20" fill="#bbbbbb">{title}</text>']
y = top + pad
for kind, a1, a2 in rows:
    if kind == 'prompt':
        svg.append(f'<text x="{pad}" y="{y}"><tspan fill="#3b8eea">{esc(a1)}</tspan><tspan fill="#ffffff">{esc(a2)}</tspan></text>')
    else:
        if kind == 'cont':
            svg.append(f'<text x="{pad}" y="{y}" fill="#ffffff">{esc(a1)}</text>'); y += LH; continue
        low = a1.lower()
        col = '#888888' if kind == 'rc' else '#f14c4c' if re.search(r'\[ko\]|error|erreur|échec|✗', low) else '#23d18b' if re.search(r'\[ok\]|✓|complete', low) else '#cccccc'
        svg.append(f'<text x="{pad}" y="{y}" fill="{col}">{esc(a1)}</text>')
    y += LH
svg.append('</svg>')
os.makedirs(os.path.dirname(a.out) or '.', exist_ok=True)
open(a.out, 'w', encoding='utf-8').write('\n'.join(svg))
print(f'capture -> {a.out} (code retour {r.returncode})')
raise SystemExit(0)

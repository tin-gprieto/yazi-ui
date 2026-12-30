#!/usr/bin/env python3
"""Genera flavors/ a partir de los temas de VS Code del paquete npm tm-themes.

Uso: generar_temas.py <carpeta tm-themes> <yazi-config/preset de yazi 26.9.1> <salida>
"""
import json, plistlib, re, sys
from pathlib import Path

src, preset, out = map(Path, sys.argv[1:4])

DARK = dict(side="#252526", sel="#094771", selfg="#ffffff", tab="#2d2d2d", bar="#007acc", barfg="#ffffff",
            blue="#569cd6", green="#6a9955", red="#f44747", yellow="#dcdcaa", magenta="#c586c0", cyan="#4ec9b0", border="#444444")
LIGHT = dict(side="#f3f3f3", sel="#0060c0", selfg="#ffffff", tab="#ececec", bar="#007acc", barfg="#ffffff",
             blue="#0451a5", green="#107c10", red="#cd3131", yellow="#795e26", magenta="#af00db", cyan="#267f99", border="#c8c8c8")
# id: (archivo, nombre, ajustes sobre lo que trae el tema)
THEMES = {
    "one-dark": ("one-dark-pro", "Atom One Dark", dict(blue="#61afef", green="#98c379", red="#e06c75", yellow="#e5c07b", magenta="#c678dd", cyan="#56b6c2", sel="#3e4451")),
    "vscode-dark": ("dark-plus", "VS Code Dark+", {}),
    "monokai": ("monokai", "Monokai", dict(blue="#66d9ef", green="#a6e22e", red="#f92672", yellow="#e6db74", magenta="#ae81ff", cyan="#66d9ef", sel="#49483e")),
    "dracula": ("dracula", "Dracula", dict(cyan="#8be9fd", border="#6272a4")),
    "github-dark": ("github-dark", "GitHub Dark", dict(blue="#79b8ff", border="#444d56")),
    "solarized-dark": ("solarized-dark", "Solarized Dark", dict(border="#586e75", tab="#00212b")),
    "one-light": ("one-light", "Atom One Light", dict(blue="#4078f2", green="#50a14f", red="#e45649", yellow="#c18401", magenta="#a626a4", cyan="#0184bc", border="#c5c5c8")),
    "vscode-light": ("light-plus", "VS Code Light+", {}),
    "github-light": ("github-light", "GitHub Light", dict(border="#d1d5da", tab="#f6f8fa", bar="#0366d6", barfg="#ffffff")),
    "solarized-light": ("solarized-light", "Solarized Light", dict(border="#93a1a1", tab="#eee8d5")),
}


def rgb(h):
    h = h.lstrip("#")
    h = "".join(c * 2 for c in h) if len(h) in (3, 4) else h
    return [int(h[i:i + 2], 16) for i in range(0, 6, 2)], int(h[6:8], 16) / 255 if len(h) == 8 else 1


def hexa(c): return "#%02x%02x%02x" % tuple(round(x) for x in c)


def flat(h, bg):
    c, a = rgb(h)
    b, _ = rgb(bg)
    return hexa(x * a + y * (1 - a) for x, y in zip(c, b))


def lum(h):
    v = [x / 255 for x in rgb(h)[0]]
    v = [x / 12.92 if x <= .03928 else ((x + .055) / 1.055) ** 2.4 for x in v]
    return .2126 * v[0] + .7152 * v[1] + .0722 * v[2]


def ratio(a, b):
    a, b = sorted((lum(a), lum(b)), reverse=True)
    return (a + .05) / (b + .05)


def tint(c, bg):
    """Fondo de una línea del diff: el color al 22% sobre el fondo."""
    return hexa(x * .22 + y * .78 for x, y in zip(rgb(c)[0], rgb(bg)[0]))


def readable(c, *bgs, least=4.5):
    """Aclara u oscurece c, sin cambiar su tono, hasta que se lea sobre todos los fondos."""
    end = "#000000" if lum(bgs[0]) > .4 else "#ffffff"
    base, target = rgb(c)[0], rgb(end)[0]
    for i in range(21):
        got = hexa(x + (y - x) * i / 20 for x, y in zip(base, target))
        if all(ratio(got, b) >= least for b in bgs):
            return got
    return end


def scopes(s): return ", ".join(s) if isinstance(s, list) else s


for tid, (file, name, tweaks) in THEMES.items():
    d = json.loads((src / "themes" / f"{file}.json").read_text())
    c, light = d["colors"], d["type"] == "light"
    p = dict(LIGHT if light else DARK)
    bg = flat(c["editor.background"], "#000000")
    for key, names in dict(side="sideBar.background", sel="list.activeSelectionBackground", selfg="list.activeSelectionForeground",
                           tab="tab.inactiveBackground", bar="statusBar.background", barfg="statusBar.foreground", border="panel.border",
                           blue="terminal.ansiBlue", green="terminal.ansiGreen", red="terminal.ansiRed", yellow="terminal.ansiYellow",
                           magenta="terminal.ansiMagenta", cyan="terminal.ansiCyan").items():
        if c.get(names):
            p[key] = flat(c[names], bg)
    p.update(tweaks)
    fg = readable(flat(c["editor.foreground"], bg), bg, p["side"])
    for k in ("blue", "green", "red", "yellow", "magenta", "cyan"):
        p[k] = readable(p[k], bg, p["side"])
    p["selfg"] = readable(p["selfg"] if ratio(p["selfg"], p["sel"]) > 3 else fg, p["sel"])
    p["barfg"] = readable(p["barfg"], p["bar"])
    muted = readable(hexa((x + y) / 2 for x, y in zip(rgb(fg)[0], rgb(bg)[0])), bg, p["side"])
    on = "#ffffff" if ratio("#ffffff", p["blue"]) >= 4.5 else "#101010"
    icons = (preset / f"theme-{'light' if light else 'dark'}.toml").read_text()
    icons = icons[icons.index("[icon]"):]
    # Las carpetas personales usan el icono de carpeta común.
    icons = re.sub(r'\n\s*\{ name = "(?:%s)",[^\n]*' % "Desktop|Development|Documents|Downloads|Library|Movies|Music|Pictures|Public|Videos", "", icons)

    # Makefile: el mismo icono que la sección Make del panel (e779 se ve mal).
    icons = icons.replace("\ue779", "\ue673")

    f = f'''# {name}. Generado por herramientas/generar_temas.py
[app]
overall = {{ fg = "{fg}", bg = "{bg}" }}

[mgr]
cwd = {{ fg = "{fg}", bold = true }}
find_keyword = {{ fg = "{p['yellow']}", bold = true, underline = true }}
find_position = {{ fg = "{p['magenta']}", bg = "reset", bold = true }}
marker_copied = {{ fg = "{p['green']}", bg = "{p['green']}" }}
marker_cut = {{ fg = "{p['red']}", bg = "{p['red']}" }}
marker_marked = {{ fg = "{p['cyan']}", bg = "{p['cyan']}" }}
marker_selected = {{ fg = "{p['yellow']}", bg = "{p['yellow']}" }}
count_copied = {{ fg = "{bg}", bg = "{p['green']}" }}
count_cut = {{ fg = "{bg}", bg = "{p['red']}" }}
count_selected = {{ fg = "{bg}", bg = "{p['yellow']}" }}
border_style = {{ fg = "{p['border']}" }}

[tabs]
active = {{ fg = "{fg}", bg = "{bg}", bold = true }}
inactive = {{ fg = "{readable(muted, p['tab'])}", bg = "{p['tab']}" }}

[mode]
normal_main = {{ fg = "{on}", bg = "{p['blue']}", bold = true }}
normal_alt = {{ fg = "{p['barfg']}", bg = "{p['bar']}" }}
select_main = {{ fg = "{bg}", bg = "{p['yellow']}", bold = true }}
select_alt = {{ fg = "{p['barfg']}", bg = "{p['bar']}" }}
unset_main = {{ fg = "{bg}", bg = "{p['red']}", bold = true }}
unset_alt = {{ fg = "{p['barfg']}", bg = "{p['bar']}" }}

[indicator]
parent = {{ fg = "{p['selfg']}", bg = "{p['sel']}" }}
current = {{ fg = "{p['selfg']}", bg = "{p['sel']}" }}
preview = {{ underline = true }}

[status]
overall = {{ fg = "{p['barfg']}", bg = "{p['bar']}" }}
perm_sep = {{ fg = "{p['barfg']}" }}
perm_type = {{ fg = "{p['barfg']}" }}
perm_read = {{ fg = "{p['barfg']}" }}
perm_write = {{ fg = "{p['barfg']}" }}
perm_exec = {{ fg = "{p['barfg']}" }}
progress_label = {{ fg = "{fg}", bold = true }}
progress_normal = {{ fg = "{p['green']}", bg = "{p['side']}" }}
progress_error = {{ fg = "{p['yellow']}", bg = "{p['red']}" }}

[which]
cols = 2
border = {{ fg = "{p['border']}" }}
mask = {{ fg = "{fg}", bg = "{p['side']}" }}
cand = {{ fg = "{p['blue']}", bold = true }}
rest = {{ fg = "{muted}" }}
desc = {{ fg = "{fg}" }}
separator_style = {{ fg = "{muted}" }}

[confirm]
border = {{ fg = "{p['blue']}" }}
title = {{ fg = "{p['blue']}" }}

[spot]
border = {{ fg = "{p['blue']}" }}
title = {{ fg = "{p['blue']}" }}
tbl_col = {{ fg = "{p['blue']}" }}
tbl_cell = {{ fg = "{p['yellow']}", reversed = true }}

[notify]
title_info = {{ fg = "{p['green']}" }}
title_warn = {{ fg = "{p['yellow']}" }}
title_error = {{ fg = "{p['red']}" }}

[pick]
border = {{ fg = "{p['blue']}" }}
active = {{ fg = "{p['magenta']}", bold = true }}

[input]
border = {{ fg = "{p['blue']}" }}

[cmp]
border = {{ fg = "{p['blue']}" }}

[tasks]
border = {{ fg = "{p['blue']}" }}
hovered = {{ fg = "{p['magenta']}", bold = true }}

[help]
border = {{ fg = "{p['blue']}" }}
chord = {{ fg = "{p['cyan']}" }}

[yazi-ui]
strip = {{ fg = "{readable(muted, p['tab'])}", bg = "{p['tab']}" }}
title = {{ fg = "{p['blue']}", bold = true }}
muted = {{ fg = "{muted}" }}
key = {{ fg = "{p['yellow']}" }}
ok = {{ fg = "{p['green']}" }}
bad = {{ fg = "{p['red']}" }}
changed = {{ fg = "{p['yellow']}" }}
diffadd = {{ bg = "{tint(p['green'], bg)}" }}
diffdel = {{ bg = "{tint(p['red'], bg)}" }}

[filetype]
rules = [
	{{ mime = "**/image/*", fg = "{p['yellow']}" }},
	{{ mime = "**/{{audio,video}}/*", fg = "{p['magenta']}" }},
	{{ mime = "**/application/{{zip,rar,7z*,tar,gzip,xz,zstd,bzip*,lzma,compress,archive,cpio,arj,xar,ms-cab*}}", fg = "{p['red']}" }},
	{{ mime = "**/application/{{pdf,doc,rtf}}", fg = "{p['cyan']}" }},
	{{ url = "*", is = "orphan", fg = "{p['red']}" }},
	{{ url = "*", is = "exec", fg = "{p['green']}" }},
	{{ url = "*/", fg = "{p['blue']}" }},
]

'''
    o = out / f"{tid}.yazi"
    o.mkdir(parents=True, exist_ok=True)
    (o / "flavor.toml").write_text(f + icons)
    rules = [{"settings": {"background": bg, "foreground": fg}}]
    for t in d["tokenColors"]:
        s = {k: v for k, v in t["settings"].items() if k in ("foreground", "fontStyle") and v}
        if t.get("scope") and s:
            if not s.get("foreground", "#").startswith("#"):
                continue
            if "foreground" in s:
                s["foreground"] = flat(s["foreground"], bg)
            rules.append({"scope": scopes(t["scope"]), "settings": s})
    (o / "tmtheme.xml").write_bytes(plistlib.dumps({"name": name, "settings": rules}))
    print(f"{tid:16} fg {ratio(fg, bg):4.1f}  tenue {ratio(muted, bg):4.1f}  selección {ratio(p['selfg'], p['sel']):4.1f}  barra {ratio(p['barfg'], p['bar']):4.1f}")

--- Menú contextual (click derecho) y ventana de propiedades. Todo corre en contexto sync;
--- lo que necesita ejecutar programas se deja en st.job para main.lua.

local vista = require(".vista")
local favoritos = require(".favoritos")

local M = {}

local MIN_W, PROPS_W = 30, 72
-- La vista previa de estos archivos es una imagen, que se dibujaría encima del menú.
local VISUAL = {}
for e in ("png jpg jpeg gif webp bmp svg ico tif tiff avif heic pdf mp4 mkv webm avi mov ttf otf woff woff2"):gmatch("%S+") do
	VISUAL[e] = true
end

local KEYS = {
	["<Esc>"] = "esc", q = "esc", ["<Up>"] = "up", k = "up", ["<Down>"] = "down", j = "down",
	["<Left>"] = "left", h = "left", ["<Right>"] = "right", l = "right", ["<Enter>"] = "enter",
}

local SPECIAL = { Delete = "Supr", Enter = "Enter", Space = "Espacio" }

--- "<C-x>" -> "Ctrl+X"
local function pretty(chord)
	if not chord then
		return ""
	end
	local out = {}
	for i, k in ipairs(chord) do
		local body = k:match("^<(.+)>$")
		if body then
			local mods = ""
			while body:match("^[CASD]%-.") do
				local m = body:sub(1, 1)
				mods = mods .. (m == "C" and "Ctrl+" or m == "A" and "Alt+" or m == "S" and "Shift+" or "Super+")
				body = body:sub(3)
			end
			k = mods .. (SPECIAL[body] or (#body == 1 and body:upper() or body))
		end
		out[i] = k
	end
	return table.concat(out, " ")
end

local function hint(st, action) return pretty(((st.keys or {})[action] or {})[1]) end

local function job(kind, fields)
	return function(st)
		fields.kind = kind
		st.job = fields
		ya.emit("plugin", { "yazi-ui", "menu-job" })
	end
end

local function command(name, args)
	return function() ya.emit(name, args or {}) end
end

local function items_for(st, t)
	local single = #t.paths == 1
	local out = {}
	local function add(label, run, key, extra)
		local item = { label = label, run = run, hint = key and hint(st, key) or "" }
		for k, v in pairs(extra or {}) do
			item[k] = v
		end
		out[#out + 1] = item
	end
	local function sep() out[#out + 1] = { sep = true } end

	if single and t.is_dir then
		local sub = {
			{ label = "Abrir", run = command("enter") },
			{ label = "Abrir en pestaña nueva", run = command("tab_create", { Url(t.path) }) },
			{
				label = st.split and "Abrir en el otro panel" or "Abrir en pantalla dividida",
				run = function(s) vista.open_in_split(s, t.path) end,
			},
			{ label = "Abrir terminal acá", run = job("terminal", { dir = t.path }) },
		}
		add("Abrir", nil, nil, { sub = sub })
	else
		add("Abrir", command("open"))
		if single then
			add("Abrir con", nil, nil, { sub = { { label = "Buscando…" } }, apps = true })
		end
	end
	sep()
	add("Cortar", command("yank", { cut = true }), "cortar")
	add("Copiar", command("yank"), "copiar")
	if #cx.yanked > 0 then
		if single and t.is_dir then
			add("Pegar en esta carpeta", job("paste", { dir = t.path }))
		else
			add("Pegar", command("paste"), "pegar")
		end
	end
	add("Mover a…", job("move", { paths = t.paths }), "mover")
	add("Copiar a…", job("copy", { paths = t.paths }))
	sep()
	add("Renombrar…", command("rename", { hovered = single, cursor = "before_ext" }), "renombrar")
	add("Comprimir…", job("compress", { paths = t.paths }))
	add("Mover a la papelera", command("remove"), "papelera")
	sep()
	if favoritos.has(t.paths) then
		add("Quitar de favoritos", function() favoritos.remove(t.paths) end)
	else
		add("Agregar a favoritos", function()
			local list = {}
			for i, path in ipairs(t.paths) do
				list[i] = { path = path, is_dir = t.dirs[path] or false }
			end
			favoritos.add(list)
		end)
	end
	add("Propiedades", job("properties", { paths = t.paths }), "propiedades")
	return out
end

-- Abrir y cerrar ------------------------------------------------------------

local function release(st)
	for _, id in ipairs(st.menu_rules or {}) do
		km.mgr.rules:remove { id = id }
	end
	st.menu_rules = nil
end

local function capture(st)
	release(st)
	st.menu_rules = {}
	for on, k in pairs(KEYS) do
		local ok, c = pcall(function()
			return km.mgr.rules:insert(1, { on = { on }, run = "plugin yazi-ui 'menu-key " .. k .. "'" })
		end)
		if ok then
			st.menu_rules[#st.menu_rules + 1] = c.id
		end
	end
end

local function hovered()
	local h = cx.active.current.hovered
	return h and tostring(h.url)
end

local function show(st, menu)
	menu.cwd, menu.hovered = tostring(cx.active.current.cwd), hovered()
	st.menu = menu
	capture(st)
	if menu.visual then
		ya.emit("app:resize", {})
	end
	ui.render()
end

function M.close(st)
	local menu = st.menu
	if not menu then
		return
	end
	st.menu = nil
	release(st)
	if menu.visual then
		ya.emit("app:resize", {})
	end
	ui.render()
end

--- Si la lista ya no muestra lo mismo que al abrirlo, el menú no corresponde a nada.
function M.check(st)
	local menu = st.menu
	if menu and (tostring(cx.active.current.cwd) ~= menu.cwd or hovered() ~= menu.hovered) then
		M.close(st)
	end
end

--- Qué archivos abarca una acción sobre este: la selección, si es parte de ella.
local function target(file)
	local path, paths, inside = tostring(file.url), {}, false
	for _, u in pairs(cx.active.selected) do
		local p = tostring(u.url or u)
		paths[#paths + 1] = p
		inside = inside or p == path
	end
	-- Para los marcados de otras carpetas no hay más dato que la lista visible.
	local dirs = {}
	for _, f in ipairs(cx.active.current.window) do
		dirs[tostring(f.url)] = f.cha.is_dir
	end
	dirs[path] = file.cha.is_dir
	if not inside then
		paths = { path }
		-- Las acciones de yazi prefieren la selección: hay que soltarla.
		ya.emit("escape", { select = true })
	end
	return {
		path = path,
		paths = paths,
		dirs = dirs,
		name = file.name,
		is_dir = file.cha.is_dir,
		visual = VISUAL[(file.name:match("%.([^.]+)$") or ""):lower()] or false,
	}
end

--- Abre el menú de lo que se clickeó, o del archivo señalado si vino del teclado.
function M.open(st)
	local t = st.pending
	st.pending = nil
	if not t then
		local h = cx.active.current.hovered
		if not h or tostring(h.url):sub(1, 1) ~= "/" then
			return
		end
		t = target(h)
	end
	M.close(st)
	show(st, { target = t, x = t.x, y = t.y, items = items_for(st, t), sel = 1, visual = t.visual })
end

--- La ventana de propiedades; las filas llegan después, con M.set_props.
function M.props(st, token, title)
	M.close(st)
	local h = cx.active.current.hovered
	local visual = h and VISUAL[(h.name:match("%.([^.]+)$") or ""):lower()] or false
	show(st, { token = token, title = title, props = { { "", "Calculando…" } }, visual = visual })
end

function M.set_props(st, token, rows)
	if st.menu and st.menu.token == token then
		st.menu.props = rows
		ui.render()
	end
end

function M.set_apps(st, path, apps)
	local menu = st.menu
	if not menu or not menu.items or menu.target.path ~= path then
		return
	end
	local sub = {}
	for _, a in ipairs(apps) do
		sub[#sub + 1] = { label = a.name, run = job("launch", { app = a.file, path = path }) }
	end
	if #sub > 0 then
		sub[#sub + 1] = { sep = true }
	end
	sub[#sub + 1] = { label = "Editor de texto (terminal)", run = command("shell", { "${EDITOR:-vi} %s", block = true }) }
	sub[#sub + 1] = { label = "Más opciones de yazi…", run = command("open", { interactive = true }) }
	for _, item in ipairs(menu.items) do
		if item.apps then
			item.sub, item.loaded = sub, true
		end
	end
	if menu.open and menu.items[menu.open].apps then
		menu.sub_sel = menu.sub_sel and 1
	end
	ui.render()
end

-- Elegir --------------------------------------------------------------------

--- Despliega el submenú de la fila i; con keyboard, además entra en él.
local function unfold(st, i, keyboard)
	local menu = st.menu
	local item = menu.items[i]
	menu.sel = i
	if not item.sub then
		menu.open, menu.sub_sel = nil, nil
	else
		menu.open, menu.sub_sel = i, keyboard and 1 or nil
		if item.apps and not item.loaded and not item.asked then
			item.asked = true
			ya.emit("plugin", { "yazi-ui", "menu-apps" })
		end
	end
	ui.render()
end

local function activate(st, item)
	if item and item.run then
		M.close(st)
		item.run(st)
	end
end

local function step(items, i, by)
	for _ = 1, #items do
		i = (i - 1 + by) % #items + 1
		if not items[i].sep then
			break
		end
	end
	return i
end

function M.key(st, k)
	local menu = st.menu
	if not menu then
		return release(st)
	elseif menu.props then
		if k == "esc" or k == "enter" then
			M.close(st)
		end
		return
	end

	local sub = menu.sub_sel and menu.items[menu.open].sub
	if k == "up" or k == "down" then
		local by = k == "up" and -1 or 1
		if sub then
			menu.sub_sel = step(sub, menu.sub_sel, by)
		else
			menu.sel, menu.open = step(menu.items, menu.sel, by), nil
		end
	elseif k == "esc" or k == "left" then
		if menu.open then
			menu.open, menu.sub_sel = nil, nil
		elseif k == "esc" then
			return M.close(st)
		end
	elseif sub then
		if k == "enter" then
			return activate(st, sub[menu.sub_sel])
		end
	elseif menu.items[menu.sel].sub then
		return unfold(st, menu.sel, true)
	elseif k == "enter" then
		return activate(st, menu.items[menu.sel])
	end
	ui.render()
end

-- Dibujo --------------------------------------------------------------------

local function inside(area, event)
	return event.x >= area.x and event.x < area.x + area.w and event.y >= area.y and event.y < area.y + area.h
end

local function frame(area)
	return {
		ui.Clear(area),
		ui.Fill(area):style(th.app.overall),
		ui.Border(ui.Edge.ALL):area(area):type(ui.Border.ROUNDED):style(vista.style("muted")),
	}
end

local Box = { _id = "yazi-ui-menu-box" }
Box.__index = Box

--- x, y es la esquina pedida; la caja se corre lo necesario para entrar en la pantalla.
local function box(screen, st, items, x, y, level)
	local w = MIN_W
	for _, item in ipairs(items) do
		if not item.sep then
			w = math.max(w, ui.width(item.label) + ui.width(item.hint or "") + 8)
		end
	end
	w = math.min(w, screen.w)
	local h = math.min(#items + 2, screen.h)
	x = math.max(screen.x, math.min(x, screen.x + screen.w - w))
	y = math.max(screen.y, math.min(y, screen.y + screen.h - h))
	return setmetatable({ _area = ui.Rect { x = x, y = y, w = w, h = h }, _st = st, _items = items, _level = level }, Box)
end

function Box:redraw()
	local area, menu = self._area, self._st.menu
	local out, width = frame(area), math.max(0, area.w - 2)
	local selected = menu.sel
	if self._level == 2 then
		selected = menu.sub_sel
	end
	for i = 1, math.min(#self._items, area.h - 2) do
		local item, row = self._items[i], ui.Rect { x = area.x + 1, y = area.y + i, w = width, h = 1 }
		if item.sep then
			out[#out + 1] = ui.Line(string.rep("─", width)):style(vista.style("muted")):area(row)
		else
			local right = item.sub and "›" or item.hint or ""
			local label = ui.truncate(item.label, { max = math.max(1, width - ui.width(right) - 3) })
			local gap = string.rep(" ", math.max(1, width - ui.width(label) - ui.width(right) - 2))
			local current = i == selected
			local tail = ui.Span(right)
			local line = ui.Line { " " .. label .. gap, current and tail or tail:style(vista.style("muted")), " " }:area(row)
			out[#out + 1] = current and line:style(th.indicator.current) or line
		end
	end
	return out
end

function Box:row(event)
	local i = event.y - self._area.y
	local item = event.x > self._area.x and event.x < self._area.x + self._area.w - 1 and self._items[i]
	if item and not item.sep then
		return i, item
	end
end

function Box:hover(event)
	local menu = self._st.menu
	local i, item = self:row(event)
	if not i then
		return
	elseif self._level == 2 then
		if menu.sub_sel ~= i then
			menu.sub_sel = i
			ui.render()
		end
	elseif menu.sel ~= i or (item.sub and menu.open ~= i) then
		unfold(self._st, i)
	end
end

function Box:click(event, up)
	if up then
		return
	end
	local i, item = self:row(event)
	if not i then
		return
	elseif item.sub then
		unfold(self._st, i)
	else
		activate(self._st, item)
	end
end

function Box:scroll() end
function Box:touch() end

local Props = { _id = "yazi-ui-props" }
Props.__index = Props

local function props_box(screen, st)
	local w = math.min(PROPS_W, screen.w)
	local h = math.min(#st.menu.props + 4, screen.h)
	local area = ui.Rect { x = screen.x + (screen.w - w) // 2, y = screen.y + (screen.h - h) // 2, w = w, h = h }
	return setmetatable({ _area = area, _st = st }, Props)
end

function Props:redraw()
	local area, menu = self._area, self._st.menu
	local out, width = frame(area), math.max(1, area.w - 4)
	local function put(y, line)
		if y < area.h - 1 then
			out[#out + 1] = line:area(ui.Rect { x = area.x + 2, y = area.y + y, w = width, h = 1 })
		end
	end
	put(1, ui.Line(ui.truncate(menu.title, { max = width })):style(vista.style("title")))
	for i, r in ipairs(menu.props) do
		local value = ui.truncate((r[2]:gsub("%c", "")), { max = math.max(1, width - 13), rtl = r[3] })
		local name = r[1] .. string.rep(" ", math.max(1, 13 - ui.width(r[1])))
		put(i + 2, ui.Line { ui.Span(name):style(vista.style("muted")), value })
	end
	return out
end

function Props:click(event, up)
	if not up and not inside(self._area, event) then
		M.close(self._st)
	end
end
function Props:scroll() end
function Props:touch() end

--- Tapa toda la pantalla: un click fuera del menú lo cierra sin tocar lo de abajo.
local Shade = { _id = "yazi-ui-shade" }
Shade.__index = Shade

function Shade:redraw() return {} end
function Shade:click(event, up)
	if up then
		return
	end
	M.close(self._st)
	-- Con el derecho se pasa directo al menú de lo que haya debajo, como en un escritorio.
	if event.is_right then
		local under = ya.child_at(ui.Rect { x = event.x, y = event.y }, Root:new(self._area):reflow())
		if under and under.click then
			under:click(event, up)
		end
	end
end
function Shade:scroll() M.close(self._st) end
function Shade:touch() end

local function layers(screen, st)
	local menu = st.menu
	if not menu then
		return {}
	end
	local out = { setmetatable({ _area = screen, _st = st }, Shade) }
	if menu.props then
		out[2] = props_box(screen, st)
		return out
	end
	local x = menu.x or screen.x + screen.w // 3
	local y = menu.y or screen.y + screen.h // 4
	local main = box(screen, st, menu.items, x, y, 1)
	out[2] = main
	if menu.open then
		local items = menu.items[menu.open].sub
		local right = main._area.x + main._area.w
		local sub = box(screen, st, items, right, main._area.y + menu.open - 1, 2)
		if sub._area.x < right then -- no entra a la derecha
			sub = box(screen, st, items, main._area.x - sub._area.w, sub._area.y, 2)
		end
		out[3] = sub
	end
	return out
end

function M.install(st)
	local Overlay = { _id = "yazi-ui-overlay" }
	Overlay.__index = Overlay
	function Overlay:new(area) return setmetatable({ _area = area }, Overlay) end
	function Overlay:reflow() return layers(self._area, st) end
	function Overlay:redraw()
		local out = {}
		for _, c in ipairs(layers(self._area, st)) do
			out = ya.list_merge(out, c:redraw())
		end
		return out
	end
	Modal:children_add(Overlay, 2000)

	local click = Entity.click
	function Entity:click(event, up)
		if up or not event.is_right or tostring(self._file.url):sub(1, 1) ~= "/" then
			return click(self, event, up)
		end
		local t = target(self._file)
		t.x, t.y = event.x + 1, event.y
		st.pending = t
		ya.emit("reveal", { self._file.url })
		-- Se abre después de señalar el archivo, que puede cambiar de carpeta.
		ya.emit("plugin", { "yazi-ui", "menu" })
	end

	-- Solo llega si mouse_events incluye "move" en yazi.toml.
	function Root:move(event)
		if not st.menu or st.menu.props then
			return
		end
		local boxes = layers(self._area, st)
		for i = #boxes, 2, -1 do
			if inside(boxes[i]._area, event) then
				return boxes[i]:hover(event)
			end
		end
	end
end

return M

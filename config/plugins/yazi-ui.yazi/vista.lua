--- Componentes visuales: pestañas, pantalla dividida y panel de entorno.

local favoritos = require(".favoritos")

local M = {}

local PANEL_MIN, PANEL_MAX = 36, 48
local MIN_WIDTH = 110 -- con menos columnas el panel se oculta
local MAX_TAB = 28

function M.style(name)
	local section = th.yazi_ui
	return section and section[name] or ui.Style()
end

-- Iconos (Nerd Font) de git y de cada entorno.
local ICONS = {
	Git = "\u{e702}",
	Python = "\u{e73c}",
	Node = "\u{e718}",
	Docker = "\u{f308}",
	Make = "\u{e673}",
	Entorno = "\u{f013}",
	Terminal = "\u{f489}",
	Config = "\u{f013}",
	Update = "\u{f021}",
	Download = "\u{f019}",
}

local function result_style(r) return M.style(r == "listo" and "ok" or r == "corriendo" and "key" or "bad") end

-- Pestañas ------------------------------------------------------------------

local function emit(action) ya.emit("plugin", { "yazi-ui", action }) end

--- Botones a la derecha de las pestañas: solo iconos.
local function buttons(st)
	return {
		{ ICONS.Config, "config" },
		-- Con una versión nueva se dice cuál es.
		{ st.update and ICONS.Download .. " " .. st.update or ICONS.Update, "update", st.update and M.style("key") },
	}
end

local function id_of(tab) return tab.id.value end

--- Los dos paneles de la pantalla dividida, como índices de pestaña.
--- La pestaña activa siempre ocupa el panel con foco.
local function panes(st)
	local s = st.split
	if not s then
		return
	end
	local active, index = id_of(cx.active), {}
	if s.waiting and active == s[1] then
		return -- la pestaña del segundo panel todavía no se creó
	end
	for i = 1, #cx.tabs do
		index[id_of(cx.tabs[i])] = i
	end
	if active == s[1] then
		s.focus = 1
	elseif active == s[2] then
		s.focus = 2
	else
		s[s.focus] = active
	end

	local rest = 3 - s.focus
	if not index[s[rest]] then
		if #cx.tabs == 1 then
			if not s.waiting then
				st.split = nil
			end
			return
		end
		s[rest] = id_of(cx.tabs[cx.tabs.idx > 1 and cx.tabs.idx - 1 or 2])
	end
	s.waiting = nil
	return { index[s[1]] or 1, index[s[2]] or 1, focus = s.focus }
end

function M.toggle_split(st)
	if st.split then
		st.split = nil
	elseif #cx.tabs == 1 then
		-- La pestaña nueva todavía no existe: ocupará el segundo panel al crearse.
		st.split = { id_of(cx.active), focus = 2, waiting = true }
		ya.emit("tab_create", { current = true })
	else
		st.split = { id_of(cx.active), focus = 1 }
	end
	ui.render()
end

--- Muestra la carpeta en el panel sin foco, dividiendo la pantalla si hace falta.
function M.open_in_split(st, path)
	if st.split then
		M.other_pane(st)
		ya.emit("cd", { Url(path) })
	else
		st.split = { id_of(cx.active), focus = 2, waiting = true }
		ya.emit("tab_create", { Url(path) })
	end
	ui.render()
end

function M.other_pane(st)
	local p = panes(st)
	if p then
		ya.emit("tab_switch", { p[3 - p.focus] - 1 })
	else
		ya.emit("spot", {})
	end
end

local function install_tabs(st)
	function Tabs.height() return 1 end

	function Tabs:redraw()
		local strip, sty = M.style("strip"), self:style()
		local pair, zones, spans, x = panes(st), {}, {}, self._area.x
		local list, right, used = buttons(st), {}, 0
		for _, b in ipairs(list) do
			used = used + ui.Line(" " .. b[1] .. " "):width()
		end
		local max = math.max(6, math.min(MAX_TAB, (self._area.w - 4 - used) // #cx.tabs))
		local from = self._area.x + math.max(0, self._area.w - used)
		for i = 1, #cx.tabs do
			local style = i == cx.tabs.idx and sty.active or sty.inactive
			if pair and i == pair[3 - pair.focus] then
				style = ui.Style():patch(style):underline()
			end
			local name = ui.truncate(tostring(cx.tabs[i].name), { max = max - 5 })
			local text = ui.Line { "  " .. name, " × " }
			local w = text:width()
			zones[i] = { from = x, close = x + w - 3, to = x + w }
			spans[#spans + 1] = text:style(style)
			x = x + w
		end
		zones.plus = x
		spans[#spans + 1] = ui.Span(" + ")
		zones.buttons = {}
		for i, b in ipairs(list) do
			local span = ui.Span(" " .. b[1] .. " ")
			right[i] = b[3] and span:style(b[3]) or span
			local w = ui.width(" " .. b[1] .. " ") -- ui.Line se apropia del span, no sirve para medirlo
			zones.buttons[i] = { from = from, to = from + w, action = b[2] }
			from = from + w
		end
		Tabs._zones = zones
		return {
			ui.Fill(self._area):style(strip),
			ui.Line(spans):style(strip):area(self._area),
			ui.Line(right):style(strip):area(self._area):align(ui.Align.RIGHT),
		}
	end

	function Tabs:click(event, up)
		local zones = Tabs._zones
		if up or not zones then
			return
		end
		-- Los botones se dibujan encima de las pestañas, así que se miran primero.
		for _, z in ipairs(zones.buttons) do
			if event.x >= z.from and event.x < z.to then
				return emit(z.action)
			end
		end
		for i, z in ipairs(zones) do
			if event.x >= z.from and event.x < z.to then
				if event.is_middle or event.x >= z.close then
					return ya.emit("tab_close", { i - 1 })
				end
				return ya.emit("tab_switch", { i - 1 })
			end
		end
		if event.x >= zones.plus and event.x < zones.plus + 3 then
			ya.emit("tab_create", { current = true })
		end
	end

	function Tabs:scroll(event, step) ya.emit("tab_switch", { step, relative = true }) end

	-- Como en un navegador: primero las pestañas y debajo la ruta.
	local build = Root.build
	function Root:build()
		self._chunks[1] = ui.Rect { x = self._area.x, y = self._area.y + 1, w = self._area.w, h = 1 }
		self._chunks[2] = ui.Rect { x = self._area.x, y = self._area.y, w = self._area.w, h = 1 }
		build(self)
	end
end

-- Pantalla dividida ---------------------------------------------------------

local Pane = { _id = "yazi-ui-pane" }
Pane.__index = Pane

function Pane:new(area, tab, index) return setmetatable({ _area = area, _tab = tab, _index = index }, self) end
function Pane:reflow() return { self } end
function Pane:redraw()
	Entity._yazi_ui_away = true
	local ok, out = pcall(function() return Current:new(self._area, self._tab):redraw() end)
	Entity._yazi_ui_away = nil
	return ok and out or {}
end
function Pane:click(event, up)
	if up then
		return
	end
	ya.emit("tab_switch", { self._index - 1 })
	local file = event.is_right and self._tab.current.window[event.y - self._area.y + 1]
	if file then
		Entity:new(file):click(event, up)
	end
end
function Pane:scroll() end
function Pane:touch() end

local Path = { _id = "yazi-ui-path" }
Path.__index = Path

function Path:new(area, tab, focused) return setmetatable({ _area = area, _tab = tab, _focused = focused }, self) end
function Path:reflow() return { self } end
function Path:redraw()
	local s = ui.truncate(ya.readable_path(tostring(self._tab.current.cwd)), { max = math.max(1, self._area.w - 1), rtl = true })
	local line = ui.Line(" " .. s):area(self._area)
	return { self._focused and line:style(th.mode.normal_main) or line:style(M.style("strip")) }
end
function Path:click() end
function Path:scroll() end
function Path:touch() end

-- Panel de entorno ----------------------------------------------------------

--- Lista plana de tareas, en el mismo orden en que se ven.
function M.tasks(st)
	local out = {}
	for _, e in ipairs(st.project and st.project.envs or {}) do
		for _, t in ipairs(e.tasks) do
			out[#out + 1] = t
		end
	end
	return out
end

local function services_lines(list)
	if list == false then
		return { { ui.Line("  Docker no responde"):style(M.style("muted")) } }
	elseif not list or #list == 0 then
		return { { ui.Line("  servicios sin iniciar"):style(M.style("muted")) } }
	end
	local out = {}
	for _, s in ipairs(list) do
		out[#out + 1] = { ui.Line { "  " .. s[1] .. "  ", ui.Span(s[2]):style(M.style(s[2] == "running" and "ok" or "bad")) } }
	end
	return out
end

local function emit_git() ya.emit("plugin", { "yazi-ui", "git" }) end

local function button(text, style) return ui.Span(" " .. text .. " "):style(ui.Style():patch(style):reverse()) end

-- Los colores de git: alta en verde, cambio en amarillo, baja en rojo.
local function mark_style(mark)
	return M.style((mark == "?" or mark == "A") and "ok" or (mark == "D" or mark == "U") and "bad" or "changed")
end

local BOX = { x = "[x]", ["~"] = "[~]", [" "] = "[ ]" }

--- Las pestañas del panel: git y una por cada entorno detectado.
local function sections(st)
	local out = {}
	if st.git then
		out[1] = { key = "git", icon = ICONS.Git, name = "Git" }
	end
	local first = 0 -- el número de cada tarea cuenta las de todas las pestañas
	for _, e in ipairs(st.project and st.project.envs or {}) do
		out[#out + 1] = {
			key = e.kind,
			icon = ICONS[e.kind] or ICONS.Entorno,
			name = e.kind,
			env = e,
			first = first,
		}
		first = first + #e.tasks
	end
	if #out == 0 and st.project then
		out[1] = { key = "none", icon = ICONS.Entorno, name = "Entorno" }
	end
	return out
end

--- La fila de pestañas, que se reparten todo el ancho en partes iguales.
local function tab_bar(list, current, width)
	local spans, zones = {}, {}
	for i, s in ipairs(list) do
		local from, to = (i - 1) * width // #list, i * width // #list
		local w = to - from
		local label = s.icon .. " " .. s.name
		if ui.width(label) > w - 2 then
			-- Con poco lugar se va primero el icono, después se recorta el nombre.
			label = w >= 5 and ui.truncate(s.name, { max = w - 2 }) or s.icon
		end
		local free = math.max(0, w - ui.width(label))
		local span = ui.Span(string.rep(" ", free // 2) .. label .. string.rep(" ", free - free // 2))
		spans[i] = span:style(s == current and ui.Style():patch(M.style("title")):reverse() or M.style("strip"))
		zones[i] = { from, to, s.click }
	end
	return ui.Line(spans), zones
end

--- Las filas de la lista de favoritos: el nombre lo abre y la × lo quita.
local function favorite_rows(width)
	local out = {}
	for i, item in ipairs(favoritos.list()) do
		local name = (item.path:match("([^/]+)$") or item.path):gsub("%c", "") .. (item.is_dir and "/" or "")
		local room = math.max(1, width - 4)
		name = ui.truncate(name, { max = room })
		-- La carpeta que lo contiene distingue dos con el mismo nombre.
		local left = room - ui.width(name) - 2
		local where = left >= 6 and ui.truncate(ya.readable_path(item.path:match("^(.*)/") or ""), { max = left, rtl = true }) or ""
		local gap = math.max(0, room - ui.width(name) - ui.width(where))
		out[i] = {
			ui.Line {
				ui.Span((item.is_dir and "\u{f07b}" or "\u{f15b}") .. " "):style(M.style("key")),
				name,
				string.rep(" ", gap),
				ui.Span(where):style(M.style("muted")),
				ui.Span(" ×"):style(M.style("bad")),
			},
			{
				{ 0, width - 2, function() ya.emit("plugin", { "yazi-ui", "favorite " .. i }) end },
				{ width - 2, width, function() favoritos.remove({ item.path }) end },
			},
		}
	end
	if #out == 0 then
		out[1] = { ui.Line("Agregalos con click derecho"):style(M.style("muted")), {} }
	end
	return out
end

--- El contenido de una pestaña. Cada fila es { línea, zonas }.
--- Una zona es { desde, hasta, función } en columnas del contenido.
local function rows(st, section, width)
	local out, g = {}, st.git
	local function add(line, ...) out[#out + 1] = { line, { ... } } end
	local function all(fn) return { 0, width, fn } end

	--- Varios botones en una misma fila: { texto, estilo, acción }.
	local function bar(list)
		local spans, zones, x = { "  " }, {}, 2
		for _, b in ipairs(list) do
			local w = ui.width(" " .. b[1] .. " ")
			zones[#zones + 1] = { x, x + w, b[3] }
			spans[#spans + 1] = button(b[1], M.style(b[2]))
			spans[#spans + 1] = " "
			x = x + w + 1
		end
		add(ui.Line(spans), table.unpack(zones))
	end

	local function plugin(action)
		return function() ya.emit("plugin", { "yazi-ui", action }) end
	end

	if section.key == "git" then
		local branch = g.branch .. (g.ahead and " ↑" .. g.ahead or "") .. (g.behind and " ↓" .. g.behind or "")
		add(ui.Line(branch):style(M.style("title")))
			if #g.files == 0 then
				add(ui.Line("  sin cambios"):style(M.style("muted")))
			else
				bar({ { "Incluir todo", "muted", plugin("gitstage") } })
				add(ui.Line("  " .. g.changed .. (g.changed == 1 and " cambio, " or " cambios, ") .. g.staged .. " en el commit"))
				for i, f in ipairs(g.files) do
					local current = f.path == g.diff_path
					local style = mark_style(f.mark)
					local name = ui.Span(ui.truncate(f.path, { max = math.max(4, width - 8), rtl = true })):style(style)
					add(
						ui.Line {
							ui.Span(BOX[f.box]):style(M.style(f.box == " " and "muted" or "ok")),
							ui.Span(" " .. f.mark .. " "):style(style),
							current and name:bold():underline() or name,
						},
						-- la casilla incluye o quita; el nombre muestra su diff sobre la vista previa
						{ 0, 4, plugin("gitstage " .. i) },
						{ 4, width, function()
							st.dsel, st.diff_scroll = f.path, 0
							emit_git()
						end }
					)
					if i == 200 then
						add(ui.Line("  … " .. (#g.files - i) .. " más"):style(M.style("muted")))
						break
					end
				end
			end
			local actions = { { "↓ Pull", "title", plugin("pull") } }
			if g.staged > 0 then
				table.insert(actions, 1, { "Commit (" .. g.staged .. ")", "ok", plugin("commit-panel") })
			end
			if (g.unpushed or 0) > 0 then
				actions[#actions + 1] = { "↑ Push " .. g.unpushed, "ok", plugin("push") }
			end
		bar(actions)
	elseif not section.env then
		add(ui.Line("no detecté ninguno acá"):style(M.style("muted")))
	else
		local e = section.env
		add(ui.Line(e.detail):style(M.style("muted")))
		if e.compose then
			for _, r in ipairs(services_lines((st.services or {})[e.compose])) do
				add(r[1])
			end
		end
		for i, t in ipairs(e.tasks) do
			local r = st.results and st.results[t.dir .. "\n" .. t.label]
			add(
				ui.Line {
					ui.Span("▶ "):style(M.style("key")),
					ui.truncate(t.label, { max = width - 2 - (r and ui.width(r) + 2 or 0) }),
					ui.Span(r and "  " .. r or ""):style(result_style(r)),
				},
				all(plugin("run " .. (section.first + i)))
			)
		end
	end
	return out
end

local Panel = { _id = "yazi-ui-panel" }
Panel.__index = Panel

function Panel:new(area, st) return setmetatable({ _area = area, _st = st }, self) end
function Panel:reflow() return { self } end

function Panel:redraw()
	local area, st = self._area, self._st
	Panel._rows, Panel._favs = {}, nil
	local out, y = {}, 0

	local function line(row, x, w)
		return row:area(ui.Rect { x = area.x + x, y = area.y + y, w = w, h = math.min(1, math.max(0, area.h - y)) })
	end
	--- Filas desde y, a partir de la número skip; las zonas se corren con el margen.
	local function list(rows_, skip, height, width)
		for i = 1, math.min(height, #rows_ - skip) do
			local row, moved = rows_[i + skip], {}
			for j, z in ipairs(row[2]) do
				moved[j] = { z[1] + 2, z[2] + 2, z[3] }
			end
			out[#out + 1] = line(row[1], 2, width)
			Panel._rows[y + 1] = moved
			y = y + 1
		end
	end
	local function bar(entries, current)
		local head, zones = tab_bar(entries, current, area.w)
		out[#out + 1] = line(head, 0, area.w)
		Panel._rows[y + 1] = zones
		y = y + 2
	end

	local width = math.max(0, area.w - 3)
	local favs = { key = "favs", icon = "★", name = "Favoritos" }
	favs.click = function()
		st.favs_open, st.fav_scroll = not st.favs_open, 0
		ui.render()
	end
	bar({ favs }, st.favs_open and favs)
	if st.favs_open then
		y = y - 1
		local all = favorite_rows(width)
		-- Como mucho medio panel, para que las pestañas de abajo sigan a la vista.
		local height = math.min(#all, math.max(1, area.h // 2))
		Panel._fav_max = #all - height
		st.fav_scroll = math.min(st.fav_scroll or 0, Panel._fav_max)
		Panel._favs = { y + 1, y + height }
		list(all, st.fav_scroll, height, width)
		y = y + 1
	end

	local tabs = sections(st)
	Panel._max = 0
	if #tabs == 0 then
		return out
	end
	-- Si la carpeta no tiene la pestaña elegida se muestra la primera, sin olvidar la elección.
	local current = tabs[1]
	for _, s in ipairs(tabs) do
		s.click = function()
			st.panel_tab, st.scroll = s.key, 0
			ui.render()
		end
		if s.key == st.panel_tab then
			current = s
		end
	end
	bar(tabs, current)

	local height = math.max(0, area.h - y)
	local all = rows(st, current, width)
	-- Con la rueda se recorre lo que no entra; las pestañas quedan fijas.
	Panel._max = math.max(0, #all - height)
	st.scroll = math.min(st.scroll or 0, Panel._max)
	list(all, st.scroll, height, width)
	return out
end

function Panel:click(event, up)
	if up then
		return
	end
	local x = event.x - self._area.x
	for _, zone in ipairs(Panel._rows and Panel._rows[event.y - self._area.y + 1] or {}) do
		if x >= zone[1] and x < zone[2] then
			return zone[3]()
		end
	end
end
function Panel:scroll(event, step)
	local y, favs = event.y - self._area.y + 1, Panel._favs
	local key, max = "scroll", Panel._max
	if favs and y >= favs[1] and y <= favs[2] then
		key, max = "fav_scroll", Panel._fav_max
	end
	self._st[key] = math.max(0, math.min(max or 0, (self._st[key] or 0) + step * 3))
	ui.render()
end
function Panel:touch() end

-- Diff sobre la vista previa --------------------------------------------------

local Diff = { _id = "yazi-ui-diff" }
Diff.__index = Diff

function Diff:new(area, st) return setmetatable({ _area = area, _st = st }, self) end
function Diff:reflow() return { self } end

function Diff:redraw()
	local area, st = self._area, self._st
	local g, width = st.git, math.max(1, area.w - 1)
	local body = math.max(0, area.h - 1)
	Diff._max = math.max(0, #g.diff - body)
	st.diff_scroll = math.min(st.diff_scroll or 0, Diff._max)

	local lines = { ui.Line(" " .. ui.truncate(g.diff_path, { max = width - 1, rtl = true })):style(M.style("title")) }
	for i = 1, math.min(body, #g.diff - st.diff_scroll) do
		local n, sign, text = table.unpack(g.diff[i + st.diff_scroll])
		local row = string.format("%4s %s ", n, sign == "@" and " " or sign)
			.. (text:gsub("\t", "    "):gsub("%c", ""))
		row = ui.truncate(row, { max = width })
		local line = ui.Line(row .. string.rep(" ", math.max(0, width - ui.width(row))))
		local style = sign == "+" and "diffadd" or sign == "-" and "diffdel" or sign == "@" and "muted"
		lines[#lines + 1] = style and line:style(M.style(style)) or line
	end
	return { ui.Clear(area), ui.Text(lines):area(area) }
end

function Diff:click() end
function Diff:scroll(event, step)
	self._st.diff_scroll = math.max(0, math.min(Diff._max or 0, (self._st.diff_scroll or 0) + step * 3))
	ui.render()
end
function Diff:touch() end

--- Se muestra para el archivo señalado si tiene cambios, o el elegido en el panel.
local function diff_wanted(st, tab)
	local g = st.git
	if not (g and g.diff) then
		return false
	end
	local hovered = tab.current.hovered
	return st.dsel == g.diff_path or (hovered ~= nil and tostring(hovered.url) == g.top .. "/" .. g.diff_path)
end

-- Barra de ayuda ------------------------------------------------------------

local HINTS = {
	{ "buscar acción", "buscar acción", "palette" },
	{ "entorno", "entorno", "tasks" },
	{ "dividir pantalla", "dividir", "split" },
	{ "nueva pestaña", "pestaña", "newtab" },
	{ "otro panel", "spot", "other" },
}

--- El texto de una ayuda y si va en la barra. Depende de si la pantalla está dividida.
local function hint(st, h, key)
	if h[3] == "split" then
		-- Es el único botón para dividir: se muestra aunque no tenga atajo.
		return st.split and "unir" or h[2], true
	elseif h[3] == "other" then
		-- Sin dividir no hay otro panel: la tecla abre Spot de yazi.
		return st.split and "otro panel" or h[2], key ~= nil
	end
	return h[2], key ~= nil
end

local function install_footer(st)
	local click = {}

	function Status:redraw()
		local spans, x = { ui.Span(" ") }, self._area.x + 1
		click = {}
		-- El botón de la terminal va primero, abajo a la izquierda.
		if os.getenv("YAZI_UI_ID") and os.getenv("KITTY_LISTEN_ON") then
			local arrow = st.term_open and "\u{f078}" or "\u{f077}"
			local text = " " .. arrow .. " " .. ICONS.Terminal .. " Terminal "
			local w = ui.width(text)
			click[1] = { from = self._area.x, to = self._area.x + w, action = "terminal" }
			spans = { ui.Span(text):style(M.style("key")), ui.Span("  ") }
			x = self._area.x + w + 2
		end
		for _, h in ipairs(HINTS) do
			local on = ((st.keys or {})[h[1]] or {})[1]
			local label, shown = hint(st, h, on)
			if shown then
				local key = on and table.concat(on, " "):gsub("^<Space>$", "espacio"):gsub("[<>]", ""):gsub("C%-", "Ctrl+")
				local parts = ui.Line { ui.Span(key and key .. " " or ""):style(M.style("key")), label .. "   " }
				local w = parts:width()
				click[#click + 1] = { from = x, to = x + w, action = h[3] }
				x = x + w
				spans[#spans + 1] = parts
			end
		end
		if self._tab.mode.is_select or self._tab.mode.is_unset then
			spans[#spans + 1] = ui.Span("SELECCIÓN"):style(M.style("title"))
		end

		-- En terminales angostas la ayuda tiene prioridad sobre permisos y posición.
		local right = self:children_redraw(self.RIGHT)
		local right_width = right:width()
		if x - self._area.x + right_width > self._area.w then
			right, right_width = ui.Line {}, 0
		end
		return {
			ui.Fill(self._area):style(M.style("strip")),
			ui.Line(spans):style(M.style("strip")):area(self._area),
			ui.Line(right):area(self._area):align(ui.Align.RIGHT),
			table.unpack(ui.redraw(Progress:new(self._area, right_width))),
		}
	end

	function Status:click(event, up)
		if up then
			return
		end
		for _, z in ipairs(click) do
			if event.x >= z.from and event.x < z.to then
				if z.action == "newtab" then
					return ya.emit("tab_create", { current = true })
				end
				return emit(z.action)
			end
		end
	end

	-- Sin lugar para el panel de entorno, la rama y el venv van en la ruta.
	Header:children_add(function(self)
		if self._area.w >= MIN_WIDTH then
			return ""
		end
		local parts, g = {}, st.git
		if g then
			parts[#parts + 1] = ICONS.Git .. " " .. g.branch .. (g.ahead and " ↑" .. g.ahead or "") .. (g.behind and " ↓" .. g.behind or "")
		end
		for _, e in ipairs(st.project and st.project.envs or {}) do
			if e.kind == "Python" then
				parts[#parts + 1] = ICONS.Python .. " " .. e.detail
			end
		end
		return ui.Line(table.concat(parts, "   ") .. " "):style(M.style("muted"))
	end, 500, Header.RIGHT)
end

-- Distribución --------------------------------------------------------------

local function columns(area, ...)
	return ui.Layout():direction(ui.Layout.HORIZONTAL):constraints({ ... }):split(area)
end

local function install_layout(st)
	local layout, build = Tab.layout, Tab.build

	function Tab:layout()
		local full = self._area
		self._panel, self._pair = nil, panes(st)
		if full.w >= MIN_WIDTH then
			local c = columns(full, ui.Constraint.Fill(1), ui.Constraint.Length(math.max(PANEL_MIN, math.min(PANEL_MAX, full.w * 30 // 100))))
			self._area, self._panel = c[1], c[2]:pad(ui.Pad(1, 0, 0, 0))
		end
		layout(self)
		self._files, self._area = self._area, full
	end

	function Tab:build()
		if self._pair then
			local pair = self._pair
			local c = columns(self._files, ui.Constraint.Ratio(1, 2), ui.Constraint.Ratio(1, 2))
			self._children = {}
			for i = 1, 2 do
				local tab, focused = cx.tabs[pair[i]], i == pair.focus
				local head = ui.Rect { x = c[i].x, y = c[i].y, w = c[i].w, h = math.min(1, c[i].h) }
				local list = c[i]:pad(ui.Pad(1, 1, 1, 1))
				self._children[#self._children + 1] = Path:new(head, tab, focused)
				self._children[#self._children + 1] = focused and Current:new(list, tab) or Pane:new(list, tab, pair[i])
			end
			-- Vista previa sin ancho, para que yazi no dibuje imágenes encima de los paneles.
			-- El alto importa: yazi lo usa para calcular cuántos archivos entran en cada lista.
			self._children[#self._children + 1] =
				Preview:new(ui.Rect { x = self._files.x, y = self._files.y + 1, w = 0, h = math.max(0, self._files.h - 2) }, self._tab)
		else
			build(self)
			st.diff_shown = diff_wanted(st, self._tab)
			-- El menú contextual también necesita que no haya una imagen debajo.
			if st.diff_shown or (st.menu and st.menu.visual) then
				for i, child in ipairs(self._children) do
					if child._id == "preview" then
						-- Sin ancho, yazi no dibuja la vista previa (ni imágenes) encima del diff.
						local a = self._chunks[3]
						self._children[i] = Preview:new(ui.Rect { x = a.x, y = a.y, w = 0, h = a.h }, self._tab)
						if st.diff_shown then
							table.insert(self._children, i + 1, Diff:new(a, st))
						end
						break
					end
				end
			end
		end
		if self._panel then
			self._children[#self._children + 1] = Panel:new(self._panel, st)
		end
	end
end

function M.install(st)
	install_tabs(st)
	install_layout(st)
	install_footer(st)

	local style = Entity.style
	function Entity:style()
		if Entity._yazi_ui_away and self._file.is_hovered then
			return (self._file:style() or ui.Style()):patch(th.indicator.preview)
		end
		return style(self)
	end

	Linemode:children_add(function(line)
		local url = tostring(line._file.url)
		for _, marks in pairs(st.repos or {}) do
			local mark = marks[url]
			if mark then
				return ui.Line { " ", ui.Span(mark[1]):style(mark_style(mark[1])) }
			end
		end
		return ""
	end, 500)
end

return M

--- Lectura de yazi-ui.conf y aplicación de los atajos.

local M = {}

-- "quita" son las teclas de fábrica de yazi para la misma acción: se borran
-- para que una tecla que dejaste de usar no siga funcionando.
M.ACTIONS = {
	{ "subir", "arrow prev", "Archivo anterior", "<Up>, k", quita = "<Up>, k" },
	{ "bajar", "arrow next", "Archivo siguiente", "<Down>, j", quita = "<Down>, j" },
	{ "volver", "leave", "Volver a la carpeta de arriba", "<Left>, h", quita = "<Left>, h" },
	{ "entrar", "enter", "Entrar en la carpeta", "<Right>, l", quita = "<Right>, l" },
	{ "primero", "arrow top", "Ir al primero", "<Home>, g g", quita = "<Home>, g g" },
	{ "último", "arrow bot", "Ir al último", "<End>, G", quita = "<End>, G" },
	{ "nueva pestaña", "tab_create --current", "Nueva pestaña", "<C-t>", quita = "t t" },
	{ "cerrar pestaña", "close", "Cerrar la pestaña", "<C-w>" },
	{ "pestaña anterior", "tab_switch -1 --relative", "Pestaña anterior", "<C-Left>, [", quita = "[" },
	{ "pestaña siguiente", "tab_switch 1 --relative", "Pestaña siguiente", "<C-Right>, ]", quita = "]" },
	{ "dividir pantalla", "plugin yazi-ui split", "Dividir la pantalla o volver a una", "|" },
	{ "otro panel", "plugin yazi-ui other", "Pasar al otro panel", "<Tab>", quita = "<Tab>" },
	{ "entorno", "plugin yazi-ui tasks", "Elegir y correr algo del entorno", "E" },
	{ "correr archivo", "plugin yazi-ui here", "Correr el archivo señalado", "e" },
	{ "repetir tarea", "plugin yazi-ui again", "Repetir la última tarea", "R" },
	{ "incluir en commit", "plugin yazi-ui stage", "Incluir o quitar del commit", "i" },
	{ "hacer commit", "plugin yazi-ui commit", "Hacer commit de lo incluido", "C" },
	{ "traer cambios", "plugin yazi-ui pull", "git pull", "<A-l>" },
	{ "subir commits", "plugin yazi-ui push", "git push", "<A-p>" },
	{ "buscar acción", "plugin yazi-ui palette", "Buscar archivo, tarea o comando", "<Space>", quita = "<Space>" },
	{ "marcar", "toggle", "Marcar o desmarcar", "<C-Space>" },
	{ "copiar", "yank", "Copiar", "<C-c>" },
	{ "cortar", "yank --cut", "Cortar", "<C-x>" },
	{ "pegar", "paste", "Pegar", "<C-v>" },
	{ "mover", "plugin yazi-ui move", "Mover a…", "<C-m>" },
	{ "renombrar", "rename --cursor=before_ext", "Renombrar", "r", quita = "r" },
	{ "papelera", "remove", "Mover a la papelera", "<Delete>" },
	{ "propiedades", "plugin yazi-ui properties", "Propiedades", "<A-Enter>" },
	{ "menú", "plugin yazi-ui menu", "Menú del archivo señalado", "<A-m>, <S-F10>" },
	{ "terminal aquí", "plugin yazi-ui here-terminal", "Terminal en esta carpeta", "t, T", quita = "t t, t r" },
	{ "actualizar yazi", "plugin yazi-ui update", "Actualizar yazi", "<F5>" },
	{ "configuración", "plugin yazi-ui config", "Configuración", "<F2>" },
	{ "elegir tema", "plugin yazi-ui theme", "Elegir el tema de color", "<F3>" },
}

M.THEMES = {
	{ "one-dark", "Atom One Dark" },
	{ "vscode-dark", "VS Code Dark+" },
	{ "monokai", "Monokai" },
	{ "dracula", "Dracula" },
	{ "github-dark", "GitHub Dark" },
	{ "solarized-dark", "Solarized Dark" },
	{ "one-light", "Atom One Light" },
	{ "vscode-light", "VS Code Light+" },
	{ "github-light", "GitHub Light" },
	{ "solarized-light", "Solarized Light" },
}

local NAMED = {}
for w in ("Space Backspace Enter Left Right Up Down Home End PageUp PageDown Tab Delete Insert Esc"):gmatch("%S+") do
	NAMED[w:lower()] = w
end
for i = 1, 19 do
	NAMED["f" .. i] = "F" .. i
end

function M.dir()
	local d = os.getenv("YAZI_CONFIG_HOME")
	if d and d ~= "" then
		return d
	end
	local x = os.getenv("XDG_CONFIG_HOME")
	return (x and x ~= "" and x or (os.getenv("HOME") or "") .. "/.config") .. "/yazi"
end

function M.path() return M.dir() .. "/yazi-ui.conf" end

--- Normaliza una tecla. Devuelve nil si no existe, porque yazi las acepta mal escritas.
local function key(s)
	if utf8.len(s) == 1 then
		return s
	end
	local body = s:match("^<(.+)>$")
	if not body then
		return
	end
	local mods, rest = "", body
	while rest:match("^[CASDcasd]%-.") do
		mods, rest = mods .. rest:sub(1, 1):upper() .. "-", rest:sub(3)
	end
	local name = NAMED[rest:lower()] or (mods ~= "" and utf8.len(rest) == 1 and rest) or nil
	return name and "<" .. mods .. name .. ">"
end

--- "<Up>, g g" -> { { "<Up>" }, { "g", "g" } }
local function chords(s)
	local out = {}
	for part in (s .. ","):gmatch("(.-),") do
		local on = {}
		for k in part:gmatch("%S+") do
			local n = key(k == "coma" and "," or k)
			if not n then
				return nil, k
			end
			on[#on + 1] = n
		end
		if #on > 0 then
			out[#out + 1] = on
		end
	end
	return out
end

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

function M.parse()
	local known, keys, errors = {}, {}, {}
	for _, a in ipairs(M.ACTIONS) do
		known[a[1]], keys[a[1]] = true, chords(a[4])
	end
	known["ultimo"], known["configuracion"], known["nueva pestana"] = "último", "configuración", "nueva pestaña"
	known["menu"] = "menú"

	local theme, n = "one-dark", 0
	local f = io.open(M.path(), "r")
	if not f then
		return { theme = theme, keys = keys, errors = errors, missing = true }
	end
	for raw in f:lines() do
		n = n + 1
		local line = trim(raw)
		if line ~= "" and line:sub(1, 1) ~= "#" then
			local name, value = line:match("^([^=]-)%s*=%s*(.*)$")
			if not name then
				errors[#errors + 1] = "línea " .. n .. ": falta el signo ="
			elseif name == "tema" then
				local ok
				for _, t in ipairs(M.THEMES) do
					ok = ok or t[1] == value
				end
				if ok then
					theme = value
				else
					errors[#errors + 1] = "línea " .. n .. ": no existe el tema " .. value
				end
			elseif not known[name] then
				errors[#errors + 1] = "línea " .. n .. ": no existe la acción " .. name
			else
				local id = known[name] == true and name or known[name]
				local list, bad = chords(value == "nada" and "" or value)
				if list then
					keys[id] = list
				else
					errors[#errors + 1] = "línea " .. n .. ": no existe la tecla " .. bad
				end
			end
		end
	end
	f:close()

	local used = {}
	for _, a in ipairs(M.ACTIONS) do
		for _, on in ipairs(keys[a[1]]) do
			local k = table.concat(on, " ")
			if used[k] then
				errors[#errors + 1] = k .. " está en «" .. used[k] .. "» y en «" .. a[1] .. "»"
			end
			used[k] = used[k] or a[1]
		end
	end
	return { theme = theme, keys = keys, errors = errors }
end

local function spell(on)
	local out = {}
	for _, k in ipairs(on) do
		local s = k.type == "Char" and k.value or k.type
		if s == " " then
			s = "Space"
		end
		local mods = (k.ctrl and "C-" or "") .. (k.alt and "A-" or "") .. (k.super and "D-" or "")
		if k.shift and k.type ~= "Char" then
			mods = "S-" .. mods
		end
		out[#out + 1] = (mods ~= "" or #s > 1) and "<" .. mods .. s .. ">" or s
	end
	return table.concat(out, " ")
end

--- Aplica los atajos en caliente. Contexto sync.
function M.apply(st, conf)
	local rules = km.mgr.rules
	if not st.stripped then
		local drop, ids = {}, {}
		for _, a in ipairs(M.ACTIONS) do
			for _, on in ipairs(a.quita and chords(a.quita) or {}) do
				drop[table.concat(on, " ")] = true
			end
		end
		for _, c in pairs(rules:match()) do
			if drop[spell(c.on)] then
				ids[#ids + 1] = c.id
			end
		end
		for _, id in ipairs(ids) do
			rules:remove { id = id }
		end
		st.stripped = true
	end
	for _, id in ipairs(st.chords or {}) do
		rules:remove { id = id }
	end
	st.chords = {}
	for i = #M.ACTIONS, 1, -1 do
		local a = M.ACTIONS[i]
		for _, on in ipairs(conf.keys[a[1]]) do
			local ok, c = pcall(function() return rules:insert(1, { on = on, run = a[2], desc = a[3] }) end)
			if ok then
				st.chords[#st.chords + 1] = c.id
			end
		end
	end
	st.keys = conf.keys
end

--- Escribe el tema en theme.toml, solo si ese archivo es de yazi-ui o no existe.
--- Devuelve si cambió, o nil si el archivo es del usuario.
function M.write_theme(id)
	local path = M.dir() .. "/theme.toml"
	local text = '# Lo escribe yazi-ui según "tema" en yazi-ui.conf\n[flavor]\ndark = "' .. id .. '"\nlight = "' .. id .. '"\n'
	local f = io.open(path, "r")
	if f then
		local old = f:read("a")
		f:close()
		if old == text then
			return false
		elseif old:find("%S") and old:find("# Lo escribe yazi-ui", 1, true) ~= 1 then
			return nil
		end
	end
	f = io.open(path, "w")
	if not f then
		return nil
	end
	f:write(text)
	f:close()
	return true
end

--- Cambia la línea "tema = ..." y deja el resto del archivo igual.
function M.save_theme(id)
	local f = io.open(M.path(), "r")
	local text = f and f:read("a") or ""
	if f then
		f:close()
	end
	local new, n = ("\n" .. text):gsub("(\n[ \t]*tema[ \t]*=[ \t]*)[^\n]*", "%1" .. id:gsub("%%", "%%%%"), 1)
	new = n > 0 and new:sub(2) or "tema = " .. id .. "\n" .. text
	f = io.open(M.path(), "w")
	if f then
		f:write(new)
		f:close()
	end
end

--- { { "<Up>" }, { "g", "g" } } -> "<Up>, g g"
function M.show(list)
	local out = {}
	for _, on in ipairs(list or {}) do
		local keys = {}
		for i, k in ipairs(on) do
			keys[i] = k == "," and "coma" or k
		end
		out[#out + 1] = table.concat(keys, " ")
	end
	return table.concat(out, ", ")
end

--- Devuelve por qué no sirven esas teclas para la acción, o nil si sirven.
function M.check(name, value, keys)
	local list, bad = chords(value)
	if not list then
		return "No existe la tecla " .. bad
	end
	for _, on in ipairs(list) do
		local k = table.concat(on, " ")
		for other, others in pairs(keys) do
			for _, o in ipairs(other ~= name and others or {}) do
				if table.concat(o, " ") == k then
					return k .. " ya se usa en «" .. other .. "»"
				end
			end
		end
	end
end

--- Cambia la línea de una acción (o la agrega) y deja el resto igual.
function M.save_key(name, value)
	local lines, found = {}, false
	local f = io.open(M.path(), "r")
	if f then
		for line in f:lines() do
			local same = line:match("^%s*([^#=]-)%s*=") == name
			found = found or same
			lines[#lines + 1] = same and name .. " = " .. value or line
		end
		f:close()
	end
	if not found then
		lines[#lines + 1] = name .. " = " .. value
	end
	f = io.open(M.path(), "w")
	if f then
		f:write(table.concat(lines, "\n"), "\n")
		f:close()
	end
end

return M

--- Operaciones sobre archivos que pide el menú: abrir con, mover, copiar, comprimir y
--- propiedades. Corre en contexto async; los nombres siempre van como argumentos, sin shell.

local entorno = require(".entorno")

local M = {}

local function notify(content, level)
	ya.notify { title = "yazi-ui", content = content, timeout = 5, level = level or "info" }
end

local function basename(path) return path:match("([^/]+)/*$") or path end

local function exists(path) return fs.cha(Url(path), false) ~= nil end

local function home() return os.getenv("HOME") or "/" end

--- Salida de un programa, con mensajes sin traducir; "" si no se pudo ejecutar.
local function output(name, args)
	local out = Command(name):arg(args):env("LC_ALL", "C"):output()
	return out and out.stdout or "", out
end

--- Corre un programa y avisa si falla.
local function succeed(name, args, dir)
	local cmd = Command(name):arg(args)
	if dir then
		cmd = cmd:cwd(dir)
	end
	local out = cmd:output()
	if not out then
		notify("No se pudo ejecutar " .. name .. ". ¿Está instalado?", "error")
	elseif not out.status.success then
		notify(out.stderr ~= "" and out.stderr or name .. " falló.", "error")
	end
	return out ~= nil and out.status.success
end

-- Abrir con -----------------------------------------------------------------

local function mime_of(path)
	local text = output("gio", { "info", "-a", "standard::content-type", path })
	return text:match("standard::content%-type: (%S+)")
end

local function data_dirs()
	local own = os.getenv("XDG_DATA_HOME")
	local list = { own and own ~= "" and own or home() .. "/.local/share" }
	local rest = os.getenv("XDG_DATA_DIRS")
	for dir in (rest and rest ~= "" and rest or "/usr/local/share:/usr/share"):gmatch("[^:]+") do
		list[#list + 1] = dir
	end
	return list
end

--- { name, file } del primer archivo .desktop con ese nombre; nil si no sirve para abrir.
local function desktop(id, lang)
	for _, dir in ipairs(data_dirs()) do
		local file = dir .. "/applications/" .. id
		local text = entorno.read(file)
		if text then
			local section, name, localized, terminal = "", nil, nil, false
			for line in text:gmatch("[^\n]+") do
				if line:sub(1, 1) == "[" then
					section = line
				elseif section == "[Desktop Entry]" then
					local key, value = line:match("^([^=]-)%s*=%s*(.*)$")
					if key == "Name" then
						name = value
					elseif key == "Name[" .. lang .. "]" then
						localized = value
					elseif key == "Terminal" then
						terminal = value == "true"
					end
				end
			end
			-- Las de terminal no tienen dónde abrirse; para eso está "Editor de texto".
			return not terminal and (localized or name) and { name = localized or name, file = file } or nil
		end
	end
end

--- Las aplicaciones que declaran abrir ese tipo de archivo, con la predeterminada primero.
function M.apps(path)
	local mime = mime_of(path)
	if not mime then
		return {}
	end
	local types = { mime }
	if mime:find("text/", 1, true) == 1 and mime ~= "text/plain" then
		types[2] = "text/plain"
	end
	local lang = (os.getenv("LANG") or ""):match("^%a%a") or "es"
	local list, seen = {}, {}
	for _, t in ipairs(types) do
		for id in output("gio", { "mime", t }):gmatch("([^%s]+%.desktop)") do
			if not seen[id] and #list < 12 then
				seen[id] = true
				list[#list + 1] = desktop(id, lang)
			end
		end
	end
	return list
end

--- En otra sesión, para que la aplicación siga abierta al cerrar yazi-ui.
function M.launch(app, path)
	local status = Command("setsid")
		:arg({ "-w", "gio", "launch", app, path })
		:cwd(home())
		:stdin(Command.NULL)
		:stdout(Command.NULL)
		:stderr(Command.NULL)
		:status()
	if not status or not status.success then
		notify("No se pudo abrir la aplicación.", "error")
	end
end

-- Mover, copiar y comprimir ---------------------------------------------------

--- Mueve o copia a la carpeta dest, sin pisar nada de lo que haya.
function M.transfer(paths, dest, move)
	local done, skipped = 0, {}
	for _, path in ipairs(paths) do
		local to = dest:gsub("/$", "") .. "/" .. basename(path)
		if exists(to) then
			skipped[#skipped + 1] = basename(path)
		elseif succeed(move and "mv" or "cp", { move and "-n" or "-a", "--", path, to }) then
			done = done + 1
		end
	end
	if #skipped > 0 then
		notify("Ya existe en el destino, no lo toqué: " .. table.concat(skipped, ", "), "warn")
	end
	if done > 0 then
		notify((move and "Movidos: " or "Copiados: ") .. done)
	end
	return done
end

-- Lista las carpetas que completan lo escrito ($1); lo relativo parte de $BASE.
local SUGGEST = [==[
q=$1
[ "$q" = "~" ] && { echo "~/"; exit; }
case $q in */*) D=${q%/*}/ P=${q##*/} ;; *) D= P=$q ;; esac
case $D in "~/"*) dir=$HOME/${D#??} ;; /*) dir=$D ;; *) dir=$BASE/$D ;; esac
cd -- "$dir" 2>/dev/null || exit 0
export D P
find -L . -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | awk '
	BEGIN { d = ENVIRON["D"]; p = tolower(ENVIRON["P"]) }
	index(tolower($0), p) == 1 && (p ~ /^\./ || !/^\./) { print d $0 "/" }' | sort -f
]==]

--- Campo de texto con las carpetas sugeridas debajo (fzf). Devuelve lo escrito y la
--- sugerencia resaltada; nil si se canceló.
local function ask_folder(title, value, base)
	local reload = 'reload:sh -c "$SUGGEST" sh {q}'
	local permit = ui.hide()
	local child, err = Command("fzf")
		:arg({
			"--disabled", "--print-query", "--layout=reverse", "--margin=10%,15%", "--border", "--info=hidden",
			"--prompt=› ", "--query=" .. value,
			"--header=" .. title .. "\nTab completa · Enter confirma · Esc cancela",
			"--bind=start:" .. reload,
			"--bind=change:" .. reload,
			"--bind=tab:replace-query",
		})
		:env("SHELL", "/bin/sh") -- fzf corre los reload con $SHELL
		:env("SUGGEST", SUGGEST)
		:env("BASE", base)
		:stdin(Command.INHERIT)
		:stdout(Command.PIPED)
		:stderr(Command.INHERIT)
		:spawn()
	local out
	if child then
		out, err = child:wait_with_output()
	end
	permit:drop()
	ya.sleep(0.15) -- yazi retoma la pantalla después; antes de eso no se puede dibujar
	if not out then
		return notify("No se pudo abrir el buscador: " .. tostring(err) .. ". Volvé a correr install.sh.", "error")
	elseif out.status.code ~= 0 and out.status.code ~= 1 then -- 1: ninguna sugerencia
		return
	end
	local query, choice = out.stdout:match("^([^\n]*)\n?([^\n]*)")
	return query, choice
end

--- Ruta absoluta de lo escrito, solo si es una carpeta.
local function folder(value, base)
	if value == "~" or value:find("~/", 1, true) == 1 then
		value = home() .. value:sub(2)
	elseif value:sub(1, 1) ~= "/" then
		value = base:gsub("/$", "") .. "/" .. value
	end
	local cha = fs.cha(Url(value), true)
	return cha and cha.is_dir and value or nil
end

--- Pide la carpeta de destino y mueve o copia ahí.
function M.ask_transfer(paths, cwd, move)
	local title = (move and "Mover " or "Copiar ") .. (#paths == 1 and "«" .. basename(paths[1]):gsub("%c", "") .. "»" or #paths .. " elementos") .. " a la carpeta:"
	local query, choice = ask_folder(title, cwd:gsub("/$", "") .. "/", cwd)
	if not query or not query:find("%S") then
		return
	end
	-- Un nombre a medio escribir toma la sugerencia resaltada.
	local dest = folder(query, cwd) or (choice ~= "" and folder(choice, cwd))
	if not dest then
		return notify("No existe la carpeta " .. query, "warn")
	end
	M.transfer(paths, dest, move)
end

local PACKERS = {
	{ ".zip", "zip", { "-qry" } },
	{ ".7z", "7z", { "a", "-bd" }, "--" },
	{ ".tar.gz", "tar", { "-czf" }, "--" },
	{ ".tgz", "tar", { "-czf" }, "--" },
	{ ".tar.xz", "tar", { "-cJf" }, "--" },
	{ ".tar", "tar", { "-cf" }, "--" },
}

function M.compress(paths)
	local dir = entorno.parent(paths[1])
	local names = {}
	for i, path in ipairs(paths) do
		if entorno.parent(path) ~= dir then
			return notify("Para comprimir, los elementos tienen que estar en la misma carpeta.", "warn")
		end
		names[i] = "./" .. basename(path)
	end
	local value, event = ya.input {
		pos = { "top-center", y = 3, w = 70 },
		title = "Comprimir como (.zip, .tar.gz, .tar.xz, .7z):",
		value = basename(#paths == 1 and paths[1] or dir) .. ".zip",
	}
	if event ~= 1 or not value:find("%S") then
		return
	elseif value:find("/", 1, true) then
		return notify("El nombre no puede tener /.", "warn")
	end
	local packer
	for _, p in ipairs(PACKERS) do
		if value:sub(-#p[1]) == p[1] then
			packer = p
			break
		end
	end
	if not packer then
		return notify("No conozco ese formato: usá .zip, .tar.gz, .tar.xz o .7z.", "warn")
	end
	local out = dir:gsub("/$", "") .. "/" .. value
	if exists(out) then
		return notify("Ya existe " .. value .. ".", "warn")
	end

	local args = {}
	for _, a in ipairs(packer[3]) do
		args[#args + 1] = a
	end
	args[#args + 1] = "./" .. value
	args[#args + 1] = packer[4]
	for _, n in ipairs(names) do
		args[#args + 1] = n
	end
	if succeed(packer[2], args, dir) then
		notify("Creé " .. value)
	else
		os.remove(out) -- no existía antes: es lo que quedó a medias
	end
end

-- Propiedades ---------------------------------------------------------------

local function human(bytes)
	local n, units, i = tonumber(bytes) or 0, { "bytes", "KB", "MB", "GB", "TB" }, 1
	while n >= 1000 and i < #units do
		n, i = n / 1000, i + 1
	end
	return i == 1 and n // 1 .. " bytes" or string.format("%.1f %s", n, units[i])
end

--- Espacio total; las carpetas se recorren enteras.
local function size_of(paths)
	local args = { "-scb", "--" }
	for _, p in ipairs(paths) do
		args[#args + 1] = p
	end
	local total = output("du", args):match("(%d+)%s+total%s*$")
	return total and human(total) or "desconocido"
end

--- Filas { nombre, valor, recortar por la izquierda }.
function M.properties(paths)
	if #paths > 1 then
		return {
			{ "Elementos", tostring(#paths) },
			{ "Tamaño", size_of(paths) },
			{ "Ubicación", entorno.parent(paths[1]) or "/", true },
		}
	end
	local path = paths[1]
	local cha = fs.cha(Url(path), false)
	local fields = {}
	for line in (output("stat", { "--printf=%U\\n%G\\n%A\\n%a\\n%y\\n%x\\n%w\\n", "--", path }) .. "\n"):gmatch("([^\n]*)\n") do
		fields[#fields + 1] = line
	end
	local function date(s) return s and s:match("^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d") or "desconocido" end

	local rows = {
		{ "Nombre", basename(path) },
		{ "Tipo", mime_of(path) or (cha and cha.is_dir and "inode/directory") or "desconocido" },
		{ "Tamaño", size_of(paths) },
		{ "Ubicación", entorno.parent(path) or "/", true },
	}
	if cha and cha.is_link then
		rows[#rows + 1] = { "Enlace a", (output("readlink", { "--", path }):gsub("\n$", "")), true }
	end
	rows[#rows + 1] = { "Modificado", date(fields[5]) }
	rows[#rows + 1] = { "Abierto", date(fields[6]) }
	rows[#rows + 1] = { "Creado", date(fields[7]) }
	rows[#rows + 1] = { "Permisos", fields[3] and fields[3] .. "  (" .. (fields[4] or "") .. ")" or "desconocido" }
	rows[#rows + 1] = { "Dueño", fields[1] and fields[1] .. " : " .. (fields[2] or "") or "desconocido" }
	return rows
end

return M

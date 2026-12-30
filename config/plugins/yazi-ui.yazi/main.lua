--- yazi-ui: tareas del proyecto, git y Docker dentro de yazi.
--- @since 26.9.1

local M = {}

local entorno = require(".entorno")
local conf = require(".conf")
local vista = require(".vista")
local menu = require(".menu")
local archivos = require(".archivos")
local favoritos = require(".favoritos")

local GIT_INTERVAL = 2 -- segundos entre refrescos al moverse por la lista
local KEYS = "123456789abcdefghijklmnopqrstuvwxyz"

-- Estado compartido ---------------------------------------------------------

local context = ya.sync(function()
	local tab = cx.active
	local h, picked = tab.current.hovered, {}
	for _, u in pairs(tab.selected) do
		picked[#picked + 1] = tostring(u.url or u)
	end
	return { cwd = tostring(tab.current.cwd), hovered = h and tostring(h.url), picked = picked }
end)

local store = ya.sync(function(st, key, value)
	st[key] = value
	ui.render()
end)

local load = ya.sync(function(st, key) return st[key] end)

-- Con la pantalla dividida puede haber un repositorio distinto en cada panel.
local store_git = ya.sync(function(st, g)
	st.git = g
	if g then
		st.repos = st.repos or {}
		st.repos[g.top] = g.marks
	end
	ui.render()
	ya.emit("app:resize", {})
end)

local store_services = ya.sync(function(st, dir, list)
	st.services = st.services or {}
	st.services[dir] = list
	ui.render()
end)

local record = ya.sync(function(st, id, result)
	st.results = st.results or {}
	st.results[id] = result
	ui.render()
end)

local results = ya.sync(function(st) return st.results or {} end)

local configure = ya.sync(function(st)
	local c = conf.parse()
	conf.apply(st, c)
	st.theme = c.theme
	local changed = conf.write_theme(c.theme)
	if changed ~= nil then
		ya.emit("app:theme", {})
	else
		c.errors[#c.errors + 1] = "tu theme.toml no es de yazi-ui, así que no cambié el tema"
	end
	if #c.errors > 0 then
		ya.notify { title = "yazi-ui.conf", content = table.concat(c.errors, "\n"), timeout = 10, level = "warn" }
	end
	ui.render()
end)

local task_at = ya.sync(function(st, i) return vista.tasks(st)[i] end)

local all_tasks = ya.sync(function(st) return vista.tasks(st) end)

local split = ya.sync(function(st) vista.toggle_split(st) end)

local other = ya.sync(function(st) vista.other_pane(st) end)

-- Menú contextual -----------------------------------------------------------

local menu_open = ya.sync(function(st) menu.open(st) end)

local menu_key = ya.sync(function(st, k) menu.key(st, k) end)

local menu_target = ya.sync(function(st) return st.menu and st.menu.target and st.menu.target.path end)

local menu_apps = ya.sync(function(st, path, apps) menu.set_apps(st, path, apps) end)

local menu_job = ya.sync(function(st)
	local job = st.job
	st.job = nil
	return job
end)

--- Lo marcado, o si no hay nada marcado, lo señalado. Contexto sync.
local function chosen()
	local tab, paths = cx.active, {}
	for _, u in pairs(tab.selected) do
		paths[#paths + 1] = tostring(u.url or u)
	end
	local h = tab.current.hovered
	if #paths == 0 and h then
		paths[1] = tostring(h.url)
	end
	return paths
end

local chosen_paths = ya.sync(chosen)

local open_props = ya.sync(function(st, paths)
	paths = paths or chosen()
	if #paths == 0 or paths[1]:sub(1, 1) ~= "/" then
		return
	end
	st.props_token = (st.props_token or 0) + 1
	local title = #paths == 1 and paths[1]:match("([^/]+)$") or #paths .. " elementos"
	menu.props(st, st.props_token, "Propiedades de " .. (title or "/"))
	return { paths = paths, token = st.props_token }
end)

local set_props = ya.sync(function(st, token, rows) menu.set_props(st, token, rows) end)

local yanked = ya.sync(function()
	local list = {}
	for _, f in pairs(cx.yanked) do
		list[#list + 1] = tostring(f.url or f)
	end
	return { paths = list, cut = cx.yanked.is_cut }
end)

local function properties(paths)
	local p = open_props(paths)
	if p then
		set_props(p.token, archivos.properties(p.paths))
	end
end

-- Favoritos -----------------------------------------------------------------

local favorite_at = ya.sync(function(_, i)
	local item = favoritos.list()[i]
	return item and item.path
end)

local function open_favorite(i)
	local path = favorite_at(i)
	if not path then
		return
	end
	local cha = fs.cha(Url(path), true)
	if not cha then
		return ya.notify { title = "yazi-ui", content = "Ya no existe: " .. path, timeout = 5, level = "warn" }
	end
	-- Una carpeta se abre; un archivo queda señalado en la suya.
	ya.emit(cha.is_dir and "cd" or "reveal", { Url(path) })
end

-- Git y Docker --------------------------------------------------------------

-- fsmonitor permite que un repositorio ajeno ejecute un programa con solo
-- consultar su estado, y esto corre al entrar en cualquier carpeta.
local function git(cwd, ...)
	return Command("git"):arg({ "-c", "core.fsmonitor=false", "--no-optional-locks" }):arg({ ... }):cwd(cwd)
end

local function git_state(cwd)
	local top = git(cwd, "rev-parse", "--show-toplevel"):output()
	if not top or not top.status.success then
		return
	end
	top = top.stdout:gsub("\n$", "")
	local out = git(cwd, "status", "--porcelain=v1", "-b", "-z", "--untracked-files=all"):output()
	if not out or not out.status.success then
		return
	end

	local g = { top = top, branch = "", changed = 0, staged = 0, marks = {}, files = {} }
	local upstream = false
	local skip = false
	for item in out.stdout:gmatch("[^%z]+") do
		if skip then
			skip = false -- nombre anterior de un archivo renombrado
		elseif item:sub(1, 3) == "## " then
			local head = item:sub(4)
			head = head:gsub("^No commits yet on ", "")
			g.branch = head:match("^(.-)%.%.%.") or head
			g.ahead = head:match("ahead (%d+)")
			g.behind = head:match("behind (%d+)")
			upstream = head:find("...", 1, true) ~= nil and not head:find("[gone]", 1, true)
		else
			local x, y, path = item:sub(1, 1), item:sub(2, 2), item:sub(4):gsub("/$", "")
			skip = x == "R" or x == "C"
			local staged = x ~= " " and x ~= "?"
			g.changed = g.changed + 1
			g.staged = g.staged + (staged and 1 or 0)
			g.marks[top .. "/" .. path] = { x == "?" and "?" or (y ~= " " and y or x), staged }
			g.files[#g.files + 1] = {
				path = path,
				mark = x == "?" and "?" or (y ~= " " and y or x),
				-- "x": todo incluido; "~": incluido, con cambios posteriores afuera.
				box = not staged and " " or (y == " " and "x" or "~"),
			}
			local dir = entorno.parent(top .. "/" .. path:gsub("/$", ""))
			while dir and #dir > #top do
				g.marks[dir] = g.marks[dir] or { "~", false }
				dir = entorno.parent(dir)
			end
		end
	end
	if upstream then
		g.unpushed = tonumber(g.ahead) or 0
	else
		-- Rama sin seguimiento: se cuentan los commits que no están en ningún remoto.
		local remotes = git(cwd, "remote"):output()
		if remotes and remotes.stdout:find("%S") then
			local count = git(cwd, "rev-list", "--count", "HEAD", "--not", "--remotes"):output()
			g.unpushed = tonumber(count and count.stdout:match("%d+")) or 0
			g.new_branch = true
		else
			g.unpushed = 0
		end
	end
	return g
end

local DIFF_LINES = 400

--- El diff de un archivo contra el último commit, como filas { número, signo, texto }.
--- Sin ext-diff ni textconv: un repositorio ajeno no debe poder ejecutar nada con solo mirarlo.
local function diff_of(g, file)
	local rows = {}
	local function add(n, sign, text)
		if #rows < DIFF_LINES then
			rows[#rows + 1] = { n, sign, text }
		end
	end
	local function note(text) return { { "", "@", text } } end
	local function take(patch)
		local n -- número en la versión nueva; nil hasta el primer bloque
		for line in patch:gmatch("([^\n]*)\n?") do
			local start = line:match("^@@ %-%d+,?%d* %+(%d+)")
			local sign = line:sub(1, 1)
			if start then
				n = tonumber(start)
				add("", "@", "···")
			elseif line:find("Binary files", 1, true) == 1 then
				add("", "@", "(archivo binario)")
			elseif n and sign == "-" then
				add("", "-", line:sub(2))
			elseif n and (sign == "+" or sign == " ") then
				add(n, sign, line:sub(2))
				n = n + 1
			end
		end
	end
	if file.mark == "?" then
		local path = g.top .. "/" .. file.path
		local cha = fs.cha(Url(path), false)
		if not cha or cha.is_dir or cha.is_link or cha.len > 262144 then
			return note("(archivo nuevo)")
		end
		local text = entorno.read(path) or ""
		if text:find("\0") then
			return note("(archivo binario nuevo)")
		end
		local n = 0
		for line in text:gsub("\n$", ""):gmatch("([^\n]*)\n?") do
			n = n + 1
			add(n, "+", line)
		end
		return rows
	end
	local function diff(...)
		local args = { "diff", "--no-ext-diff", "--no-textconv", "--no-color", ... }
		args[#args + 1] = "--"
		args[#args + 1] = file.path
		return git(g.top, table.unpack(args)):output()
	end
	local out = diff("HEAD")
	if out and out.status.success then
		take(out.stdout)
	else -- repositorio sin commits
		out = diff("--cached")
		take(out and out.stdout or "")
		out = diff()
		take(out and out.stdout or "")
	end
	return #rows > 0 and rows or note("(sin diferencias de texto)")
end

--- El diff que muestra el panel: el archivo elegido ahí, el señalado en la lista, o el primero.
local function add_diff(g)
	if not g or #g.files == 0 then
		return
	end
	local wanted, hovered = load("dsel"), context().hovered
	local chosen
	for _, f in ipairs(g.files) do
		if f.path == wanted then
			chosen = f
			break
		elseif g.top .. "/" .. f.path == hovered then
			chosen = f
		end
	end
	chosen = chosen or g.files[1]
	g.diff_path, g.diff = chosen.path, diff_of(g, chosen)
end

local function services(root)
	local out = Command("docker"):arg({
		"ps", "-a",
		"--filter", "label=com.docker.compose.project.working_dir=" .. root,
		"--format", '{{.Label "com.docker.compose.service"}} {{.State}}',
	}):output()
	if not out or not out.status.success then
		return
	end
	local list = {}
	for name, state in out.stdout:gmatch("(%S+) (%S+)") do
		list[#list + 1] = { name, state }
	end
	return list
end

local function refresh(only_git)
	local cwd = context().cwd
	if cwd:sub(1, 1) ~= "/" then
		return store("project", nil) -- carpetas remotas o papelera
	end
	if not only_git then
		local project = entorno.detect(cwd)
		if context().cwd ~= cwd then
			return -- ya se cambió de carpeta; ese cambio dispara su propio refresco
		end
		store("project", project)
		for _, e in ipairs(project.envs) do
			if e.compose then
				store_services(e.compose, services(e.compose) or false)
			end
		end
	end
	local g = git_state(cwd)
	add_diff(g)
	if context().cwd == cwd then
		store_git(g)
	end
end

-- Ejecución -----------------------------------------------------------------

local function notify(content, level)
	ya.notify { title = "yazi-ui", content = content, timeout = 5, level = level or "info" }
end

-- El sh intermedio ignora Ctrl+C para poder mostrar el resultado; la tarea no.
local RUNNER = [[
trap : INT
printf '\033[1m$ %s\033[0m\n\n' "$*"
"$@"
code=$?
if [ "$YAZI_UI_PAUSE" = 1 ] || [ $code -ne 0 ]; then
	if [ $code -eq 0 ]; then printf '\n\033[32mlisto\033[0m'; else printf '\n\033[31mfalló (código %s)\033[0m' "$code"; fi
	printf ' · Enter para volver a yazi-ui '
	read -r _
fi
exit $code
]]

local function in_terminal(argv, dir, venv, pause)
	local cmd = Command("sh")
		:arg({ "-c", RUNNER, "yazi-ui" })
		:arg(argv)
		:cwd(dir)
		:env("YAZI_UI_PAUSE", pause and "1" or "0")
		:stdin(Command.INHERIT)
		:stdout(Command.INHERIT)
		:stderr(Command.INHERIT)
	if venv then
		cmd = cmd:env("VIRTUAL_ENV", venv):env("PATH", venv .. "/bin:" .. (os.getenv("PATH") or ""))
	end
	local permit = ui.hide()
	local child, err = cmd:spawn()
	local status
	if child then
		status, err = child:wait()
	end
	permit:drop()
	return status, err
end

-- Terminal integrada --------------------------------------------------------

--- Solo existe en la ventana propia; con --here se usa la pantalla completa.
local function integrated() return os.getenv("YAZI_UI_ID") ~= nil and os.getenv("KITTY_LISTEN_ON") ~= nil end

local new_job = ya.sync(function(st, job)
	st.jobs = st.jobs or {}
	st.jobs[#st.jobs + 1] = job
	return #st.jobs
end)

local take_job = ya.sync(function(st, n)
	local job = st.jobs and st.jobs[n]
	if job then
		st.jobs[n] = false
	end
	return job
end)

local function toggle_terminal()
	Command("yazi-ui-term"):arg({ "toggle", context().cwd:match("^/.*") or "/" }):output()
end

--- Despliega la terminal ubicada en la carpeta que se está viendo.
local function terminal_here(folder)
	local dir = folder or context().cwd:match("^/.*")
	if not integrated() then
		return in_terminal({ os.getenv("SHELL") or "sh" }, dir or "/", nil, false)
	end
	local out = Command("yazi-ui-term"):arg({ "here", dir or "/" }):output()
	if out and out.status.code == 3 then
		notify("La terminal está ocupada: no cambié de carpeta.", "warn")
	end
end

--- Manda el comando a la terminal integrada. job: { key = tarea a marcar, update = bool }
local function send(argv, dir, venv, job)
	local n = new_job(job)
	local path = os.getenv("XDG_RUNTIME_DIR") .. "/yazi-ui-job-" .. os.getenv("YAZI_UI_ID") .. "-" .. n
	local file = io.open(path, "w")
	if not file then
		return notify("No pude preparar la tarea.", "error")
	end
	local fields = { tostring(n), dir, venv or "" }
	for _, a in ipairs(argv) do
		fields[#fields + 1] = a
	end
	file:write(table.concat(fields, "\0"), "\0")
	file:close()

	if job.key then
		record(job.key, "corriendo")
	end
	local out = Command("yazi-ui-term"):arg({ "run", path }):output()
	if not out or not out.status.success then
		take_job(n)
		if job.key then
			record(job.key, nil)
		end
		local busy = out and out.status.code == 3
		notify(busy and "La terminal está ocupada. Cortá lo que corre con Ctrl+C." or "No pude usar la terminal.", "warn")
	end
end

local function run(task)
	store("last", task)
	local key = task.dir .. "\n" .. task.label
	if integrated() then
		return send(task.argv, task.dir, task.venv, { key = key })
	end
	local status, err = in_terminal(task.argv, task.dir, task.venv, true)
	if not status then
		return notify("No se pudo ejecutar: " .. tostring(err), "error")
	end
	record(key, status.success and "listo" or "falló")
	refresh()
end

--- Lo que avisa la terminal cuando termina un comando.
local function finished(n, code)
	local job = take_job(n)
	if not job then
		return
	end
	if job.key then
		record(job.key, code == 0 and "listo" or "falló")
	end
	refresh()
	if job.update then
		ya.emit("plugin", { "yazi-ui", "check-update" })
	end
end

local function choose(tasks)
	if #tasks == 0 then
		return notify("No encontré nada para correr en esta carpeta.", "warn")
	end
	local cands = {}
	for i, t in ipairs(tasks) do
		if i > #KEYS then
			break
		end
		cands[i] = { on = KEYS:sub(i, i), desc = t.label }
	end
	local i = ya.which { cands = cands }
	if i then
		run(tasks[i])
	end
end

--- Aplica cada tema al elegirlo y deja el menú abierto para compararlos.
local function choose_theme()
	while true do
		local now, cands = load("theme"), {}
		for i, t in ipairs(conf.THEMES) do
			cands[i] = { on = tostring(i % 10), desc = (t[1] == now and "● " or "  ") .. t[2] }
		end
		local i = ya.which { cands = cands }
		if not i then
			return
		end
		conf.save_theme(conf.THEMES[i][1])
		configure()
	end
end

local function stage()
	local c = context()
	local paths = #c.picked > 0 and c.picked or { c.hovered }
	if #paths == 0 or not git_state(c.cwd) then
		return notify("Esta carpeta no está en un repositorio git.", "warn")
	end
	for _, p in ipairs(paths) do
		local out = git(c.cwd, "status", "--porcelain=v1", "--", p):output()
		-- Si queda algo sin incluir se agrega todo; si ya está todo incluido, se quita.
		local pending, any = false, false
		for line in (out and out.stdout or ""):gmatch("[^\n]+") do
			any, pending = true, pending or line:sub(2, 2) ~= " "
		end
		if any then
			local res = pending and Command("git"):arg({ "add", "--", p }):cwd(c.cwd):output()
				or not pending and Command("git"):arg({ "reset", "-q", "--", p }):cwd(c.cwd):output()
			if not res or not res.status.success then
				return notify(res and res.stderr or "No se pudo ejecutar git.", "error")
			end
		end
	end
	refresh(true)
end

local function run_git(argv, dir)
	if integrated() then
		return send(argv, dir, nil, {})
	end
	in_terminal(argv, dir, nil, true)
	refresh(true)
end

local function sync_remote(action)
	local g = git_state(context().cwd)
	if not g then
		return notify("Esta carpeta no está en un repositorio git.", "warn")
	elseif action == "pull" then
		run_git({ "git", "pull" }, g.top)
	elseif g.unpushed == 0 then
		notify("No hay commits para subir.", "warn")
	elseif g.new_branch then
		run_git({ "git", "push", "-u", "origin", "HEAD" }, g.top)
	else
		run_git({ "git", "push" }, g.top)
	end
end

--- Incluye o quita del commit un archivo de la lista del panel, o todos.
local function stage_file(path)
	local g = git_state(context().cwd)
	if not g then
		return
	end
	local args = { "add", "-A" }
	if path then
		for _, f in ipairs(g.files) do
			if f.path == path then
				args = f.box == "x" and { "reset", "-q", "--", path } or { "add", "-A", "--", path }
				break
			end
		end
		if #args == 2 then
			return refresh(true) -- ya no está entre los cambios
		end
	end
	local out = Command("git"):arg(args):cwd(g.top):output()
	if not out or not out.status.success then
		notify(out and out.stderr or "No se pudo ejecutar git.", "error")
	end
	refresh(true)
end

local function commit()
	local c = context()
	local g = git_state(c.cwd)
	if not g then
		return notify("Esta carpeta no está en un repositorio git.", "warn")
	elseif g.staged == 0 then
		return notify("No hay archivos incluidos. Marcalos en el panel o con i.", "warn")
	end
	local msg, event = ya.input { pos = { "top-center", y = 3, w = 70 }, title = "Mensaje del commit (" .. g.staged .. "):" }
	if event ~= 1 or not msg:find("%S") then
		return
	end
	if integrated() then
		return send({ "git", "commit", "-m", msg }, c.cwd, nil, {})
	end
	local status = in_terminal({ "git", "commit", "-m", msg }, c.cwd, nil, false)
	if status and status.success then
		notify("Commit creado.")
	end
	refresh(true)
end

-- Buscador de acciones ------------------------------------------------------

local COMMANDS = {
	{ "git commit", "commit" },
	{ "git diff", argv = { "git", "diff", "HEAD" } },
	{ "git pull", "pull" },
	{ "git push", "push" },
	{ "incluir o quitar del commit", "stage" },
	{ "repetir la última tarea", "again" },
	{ "dividir pantalla", "split" },
	{ "elegir tema", "theme" },
	{ "configuración", "config" },
	{ "actualizar yazi", "update" },
}

local function files(cwd)
	local out = Command("find"):arg({
		".", "-maxdepth", "4",
		"(", "-name", ".git", "-o", "-name", "node_modules", "-o", "-name", "target", "-o", "-name", ".venv", ")", "-prune",
		"-o", "-type", "f", "-print",
	}):cwd(cwd):output()
	local list = {}
	for path in (out and out.stdout or ""):gmatch("[^\n]+") do
		list[#list + 1] = path:sub(3)
		if #list == 2000 then
			break
		end
	end
	return list
end

--- fzf dibuja en la terminal y devuelve la línea elegida por su salida.
local function pick(lines, title, position)
	local permit = ui.hide()
	local child, err = Command("sh")
		:arg({ "-c", [[title=$1 pos=$2; shift 2; printf '%s\n' "$@" | fzf --delimiter='\t' --with-nth=2.. --layout=reverse --margin=10%,15% --border --prompt='› ' --header="$title" --bind="load:pos($pos)"]], "sh" })
		:arg({ title or "Buscar archivo, tarea o comando", tostring(position or 1) })
		:arg(lines)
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
		return notify("No se pudo abrir el buscador: " .. tostring(err), "error")
	elseif out.status.code == 127 then
		return notify("Falta fzf. Volvé a correr install.sh.", "error")
	end
	return tonumber(out.stdout:match("^(%d+)\t"))
end

-- Menú de configuración -----------------------------------------------------

local function theme_name(id)
	for _, t in ipairs(conf.THEMES) do
		if t[1] == id then
			return t[2]
		end
	end
	return id
end

local function theme_menu(now)
	local lines, position = {}, 1
	for i, t in ipairs(conf.THEMES) do
		lines[i] = i .. "\t" .. (t[1] == now and "● " or "  ") .. t[2]
		position = t[1] == now and i or position
	end
	local i = pick(lines, "Tema de color · Enter elige, Esc vuelve", position)
	if i then
		conf.save_theme(conf.THEMES[i][1])
		configure()
	end
end

local function key_menu(name, keys)
	local value, event = ya.input {
		pos = { "top-center", y = 3, w = 70 },
		title = "Teclas para «" .. name .. "» (ej: <C-t>, g g · vacío = sin atajo):",
		value = conf.show(keys[name]),
	}
	if event ~= 1 then
		return
	end
	local err = conf.check(name, value, keys)
	if err then
		return notify(err, "warn")
	end
	conf.save_key(name, value)
	configure()
end

local function config_menu()
	local position = 1
	while true do
		local c = conf.parse()
		local lines = { "1\tTema de color: " .. theme_name(c.theme) }
		for i, a in ipairs(conf.ACTIONS) do
			lines[#lines + 1] = (i + 1) .. "\t" .. a[3] .. "  [" .. conf.show(c.keys[a[1]]):gsub("%c", "") .. "]"
		end
		local reset = #lines + 1
		lines[reset] = reset .. "\tRestaurar los atajos de fábrica"

		local i = pick(lines, "Configuración · Enter cambia, Esc sale", position)
		if not i then
			return
		elseif i == 1 then
			theme_menu(c.theme)
		elseif i == reset then
			for _, a in ipairs(conf.ACTIONS) do
				conf.save_key(a[1], a[4])
			end
			configure()
		else
			key_menu(conf.ACTIONS[i - 1][1], c.keys)
		end
		position = i
	end
end

local function palette()
	refresh()
	local cwd = context().cwd
	local items, lines = {}, {}
	local function add(name, kind, item)
		items[#items + 1] = item
		lines[#lines + 1] = #items .. "\t" .. name:gsub("%c", " ") .. "\t" .. kind
	end
	for _, t in ipairs(all_tasks()) do
		add(t.label, "tarea", { task = t })
	end
	for _, c in ipairs(COMMANDS) do
		add(c[1], "comando", { action = c[2], argv = c.argv })
	end
	if cwd:sub(1, 1) == "/" then
		for _, f in ipairs(files(cwd)) do
			add(f, "archivo", { file = cwd .. "/" .. f })
		end
	end

	local item = items[pick(lines) or 0]
	if not item then
		return
	elseif item.task then
		run(item.task)
	elseif item.file then
		ya.emit("reveal", { item.file })
	elseif item.argv and integrated() then
		send(item.argv, cwd, nil, {})
	elseif item.argv then
		in_terminal(item.argv, cwd, nil, true)
		refresh(true)
	else
		M:entry({ args = { item.action } })
	end
end

--- Lo que el menú dejó pedido y necesita ejecutar programas.
local function run_menu_job()
	local job = menu_job()
	if not job then
		return
	elseif job.kind == "terminal" then
		return terminal_here(job.dir)
	elseif job.kind == "launch" then
		return archivos.launch(job.app, job.path)
	elseif job.kind == "properties" then
		return properties(job.paths)
	elseif job.kind == "move" or job.kind == "copy" then
		archivos.ask_transfer(job.paths, context().cwd, job.kind == "move")
	elseif job.kind == "compress" then
		archivos.compress(job.paths)
	elseif job.kind == "paste" then
		local y = yanked()
		if archivos.transfer(y.paths, job.dir, y.cut) > 0 and y.cut then
			ya.emit("unyank", {})
		end
	end
	refresh(true)
end

-- Actualización de yazi -----------------------------------------------------

local function check_update()
	local out = Command("yazi-ui-update"):arg({ "--check" }):output()
	local tag = out and out.status.success and out.stdout:match("^(%S+)")
	if tag then
		store("update", tag)
	end
end

local function update()
	if integrated() then
		store("update", nil)
		return send({ "yazi-ui-update" }, context().cwd:match("^/.*") or "/", nil, { update = true })
	end
	local status, err = in_terminal({ "yazi-ui-update" }, context().cwd:match("^/.*") or "/", nil, true)
	if not status then
		return notify("No se pudo actualizar: " .. tostring(err), "error")
	end
	store("update", nil)
	check_update()
end

function M:entry(job)
	local action = job.args[1]
	if action == "refresh" then
		refresh()
	elseif action == "git" then
		refresh(true)
	elseif action == "tasks" then
		refresh()
		choose(all_tasks())
	elseif action == "run" then
		local t = task_at(tonumber(job.args[2]))
		if t then
			run(t)
		end
	elseif action == "here" then
		local dir, name = (context().hovered or ""):match("^(/.*)/([^/]+)$")
		local tasks = dir and entorno.tasks_of(dir, name) or {}
		if #tasks == 1 then
			run(tasks[1])
		else
			choose(tasks)
		end
	elseif action == "split" then
		split()
	elseif action == "other" then
		other()
	elseif action == "config" then
		config_menu()
	elseif action == "theme" then
		choose_theme()
	elseif action == "again" then
		local last = load("last")
		if last then
			run(last)
		else
			notify("Todavía no corriste ninguna tarea.", "warn")
		end
	elseif action == "palette" then
		palette()
	elseif action == "update" then
		update()
	elseif action == "check-update" then
		check_update()
	elseif action == "terminal" then
		toggle_terminal()
	elseif action == "here-terminal" then
		terminal_here()
	elseif action == "favorite" then
		open_favorite(tonumber(job.args[2]))
	elseif action == "menu" then
		menu_open()
	elseif action == "menu-key" then
		menu_key(job.args[2])
	elseif action == "menu-job" then
		run_menu_job()
	elseif action == "menu-apps" then
		local path = menu_target()
		if path then
			menu_apps(path, archivos.apps(path))
		end
	elseif action == "properties" then
		properties()
	elseif action == "move" then
		local paths = chosen_paths()
		if #paths > 0 and paths[1]:sub(1, 1) == "/" then
			archivos.ask_transfer(paths, context().cwd, true)
			refresh(true)
		end
	elseif action == "term" then
		store("term_open", job.args[2] == "1")
	elseif action == "done" then
		finished(tonumber(job.args[2]), tonumber(job.args[3]))
	elseif action == "pull" or action == "push" then
		sync_remote(action)
	elseif action == "gitstage" then
		stage_file(job.args[2] and load("git").files[tonumber(job.args[2])].path)
	elseif action == "commit-panel" then
		commit()
	elseif action == "stage" then
		stage()
	elseif action == "commit" then
		commit()
	end
end

-- Vista previa --------------------------------------------------------------

function M:peek(job)
	local dir, name = tostring(job.file.url):match("^(/.*)/([^/]+)$")
	local lines, done = {}, results()
	for _, t in ipairs(dir and entorno.tasks_of(dir, name) or {}) do
		local r = done[dir .. "\n" .. t.label]
		lines[#lines + 1] = ui.Line {
			ui.Span(" ▶ "):style(vista.style("key")),
			ui.Span(t.label):bold(),
			ui.Span(r and "  " .. r or ""):style(vista.style(r == "listo" and "ok" or r == "corriendo" and "key" or "bad")),
		}
	end
	if #lines == 0 then
		return require("code"):peek(job)
	end
	lines[#lines + 1] = ui.Line("")
	for line in ((dir and entorno.read(dir .. "/" .. name)) or ""):gmatch("([^\n]*)\n?") do
		lines[#lines + 1] = ui.Line((line:gsub("\t", "    "):gsub("%c", "")))
	end
	local top = math.min(job.skip, math.max(0, #lines - job.area.h))
	local shown = {}
	for i = top + 1, math.min(#lines, top + job.area.h) do
		shown[#shown + 1] = lines[i]
	end
	ya.preview_widget(job, ui.Text(shown):area(job.area))
end

function M:seek(job) require("code"):seek(job) end

-- Inicio --------------------------------------------------------------------

function M:setup()
	local st = self
	vista.install(st)
	menu.install(st)
	configure()

	local function refresh_later() ya.emit("plugin", { "yazi-ui", "refresh" }) end
	ps.sub("cd", function()
		st.project, st.git = nil, nil
		menu.check(st)
		refresh_later()
	end)
	ya.emit("plugin", { "yazi-ui", "check-update" })
	ps.sub("tab", function()
		menu.check(st)
		refresh_later()
	end)
	ps.sub("hover", function()
		local now = os.time()
		-- Al señalar otro archivo con cambios, el panel pasa a mostrar su diff.
		st.dsel = nil
		menu.check(st)
		local h = cx.active.current.hovered
		local changed = h and st.git and st.git.marks[tostring(h.url)]
		if st.diff_shown and not changed then
			ya.emit("app:resize", {})
		end
		if changed or now - (st.checked or 0) >= GIT_INTERVAL then
			st.checked = now
			ya.emit("plugin", { "yazi-ui", "git" })
		end
	end)
end

return M

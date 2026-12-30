--- Detección de entornos: Python, Node, Docker y make. Solo lee archivos.

local M = {}

M.MAKEFILES = { "GNUmakefile", "makefile", "Makefile" }
M.COMPOSES = { "compose.yaml", "compose.yml", "docker-compose.yaml", "docker-compose.yml" }
local VENVS = { ".venv", "venv", "env" }
local IGNORED = { node_modules = true, venv = true, env = true, dist = true, build = true, target = true, vendor = true }
local MAX_SUBDIRS = 40

function M.read(path)
	local f = io.open(path, "r")
	if not f then
		return
	end
	local s = f:read(1048576)
	f:close()
	return s
end

local function exists(path) return fs.cha(Url(path), true) ~= nil end

local function first(dir, names)
	for _, n in ipairs(names) do
		if exists(dir .. "/" .. n) then
			return n
		end
	end
end

function M.parent(dir)
	local p = dir:match("^(.*)/[^/]+$")
	return p ~= "" and p or nil
end

local function find_venv(dir)
	for _, n in ipairs(VENVS) do
		if exists(dir .. "/" .. n .. "/pyvenv.cfg") and exists(dir .. "/" .. n .. "/bin/python") then
			local version = (M.read(dir .. "/" .. n .. "/pyvenv.cfg") or ""):match("version[_info]*%s*=%s*(%d+%.%d+)")
			return { path = dir .. "/" .. n, name = n, version = version }
		end
	end
end

--- El venv más cercano hacia arriba, para que las subcarpetas usen el del proyecto.
local function venv_above(dir)
	while dir do
		local v = find_venv(dir)
		if v then
			return v
		end
		dir = M.parent(dir)
	end
end

local function make_tasks(dir, file)
	local out, seen = {}, {}
	for line in (M.read(dir .. "/" .. file) or ""):gmatch("[^\r\n]+") do
		-- "nombre:" es un objetivo; "nombre :=" y "nombre ::=" son variables.
		local names, rest = line:match("^([%w][%w_%.%-/ ]*):(.*)$")
		if names and not rest:find("^:?:?=") then
			for name in names:gmatch("%S+") do
				if not seen[name] and name:find("^%w") then
					seen[name] = true
					out[#out + 1] = { label = "make " .. name, argv = { "make", "-f", file, name } }
				end
			end
		end
	end
	return out
end

local function package_manager(dir)
	if exists(dir .. "/pnpm-lock.yaml") then
		return "pnpm"
	elseif exists(dir .. "/yarn.lock") then
		return "yarn"
	elseif first(dir, { "bun.lock", "bun.lockb" }) then
		return "bun"
	end
	return "npm"
end

local function node(dir)
	if not exists(dir .. "/package.json") then
		return
	end
	local pm, names, tasks = package_manager(dir), {}, {}
	local ok, pkg = pcall(ya.json_decode, M.read(dir .. "/package.json") or "")
	if not ok or type(pkg) ~= "table" then
		return { kind = "Node", detail = "package.json con errores", tasks = {} }
	end
	if type(pkg.scripts) == "table" then
		for name in pairs(pkg.scripts) do
			if type(name) == "string" and name:find("^%w") then
				names[#names + 1] = name
			end
		end
	end
	table.sort(names)
	for _, name in ipairs(names) do
		tasks[#tasks + 1] = { label = pm .. " run " .. name, argv = { pm, "run", name } }
	end
	local installed = exists(dir .. "/node_modules")
	local deps = pkg.dependencies or pkg.devDependencies
	if deps and not installed then
		tasks[#tasks + 1] = { label = pm .. " install", argv = { pm, "install" } }
	end
	return { kind = "Node", detail = pm .. (deps and not installed and ", sin instalar" or ""), tasks = tasks }
end

local function python(dir)
	local venv = find_venv(dir)
	local reqs, proj = exists(dir .. "/requirements.txt"), exists(dir .. "/pyproject.toml")
	if not venv and not reqs and not proj then
		return
	end
	local use, tasks = venv or venv_above(dir), {}
	if use then
		local py = use.path .. "/bin/python"
		if exists(dir .. "/main.py") then
			tasks[#tasks + 1] = { label = "python main.py", argv = { py, "main.py" } }
		end
		if reqs then
			tasks[#tasks + 1] = { label = "pip install -r requirements.txt", argv = { py, "-m", "pip", "install", "-r", "requirements.txt" } }
		elseif proj then
			tasks[#tasks + 1] = { label = "pip install -e .", argv = { py, "-m", "pip", "install", "-e", "." } }
		end
		tasks[#tasks + 1] = { label = "pip list", argv = { py, "-m", "pip", "list" } }
	else
		tasks[1] = { label = "crear .venv", argv = { "python3", "-m", "venv", ".venv" } }
	end
	return { kind = "Python", detail = use and use.name .. (use.version and " " .. use.version or "") or "sin venv", tasks = tasks }
end

local function compose_tasks(file)
	local function task(label, ...)
		local argv = { "docker", "compose", "-f", file }
		for _, a in ipairs { ... } do
			argv[#argv + 1] = a
		end
		return { label = label, argv = argv }
	end
	return {
		task("compose up", "up", "-d"),
		task("compose logs", "logs", "--tail", "100", "-f"),
		task("compose stop", "stop"),
	}
end

local function image_name(dir)
	local n = (dir:match("([^/]+)$") or ""):lower():gsub("[^a-z0-9]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
	return n ~= "" and n or "app"
end

local function docker_tasks(dir)
	local image = image_name(dir)
	return {
		{ label = "docker build", argv = { "docker", "build", "-t", image, "." } },
		{ label = "docker run", argv = { "docker", "run", "--rm", "-it", image } },
	}
end

local function docker(dir)
	local file, compose = exists(dir .. "/Dockerfile"), first(dir, M.COMPOSES)
	if not file and not compose then
		return
	end
	local tasks = file and docker_tasks(dir) or {}
	for _, t in ipairs(compose and compose_tasks(compose) or {}) do
		tasks[#tasks + 1] = t
	end
	local detail = file and compose and "Dockerfile, compose" or file and "Dockerfile" or "compose"
	return { kind = "Docker", detail = detail, compose = compose and dir or nil, tasks = tasks }
end

local function make(dir)
	local file = first(dir, M.MAKEFILES)
	if file then
		local tasks = make_tasks(dir, file)
		return { kind = "Make", detail = #tasks .. (#tasks == 1 and " comando" or " comandos"), tasks = tasks }
	end
end

local function scan(dir, sub, out)
	local venv = venv_above(dir)
	for _, find in ipairs { python, node, docker, make } do
		local e = find(dir)
		if e then
			e.sub = sub
			for _, t in ipairs(e.tasks) do
				t.dir, t.venv = dir, venv and venv.path
			end
			out[#out + 1] = e
		end
	end
end

--- La raíz es la carpeta más cercana, hacia arriba, con algún archivo de proyecto.
local function find_root(dir)
	while dir do
		if
			first(dir, M.MAKEFILES)
			or first(dir, M.COMPOSES)
			or first(dir, { "package.json", "pyproject.toml", "requirements.txt", "Dockerfile", ".git" })
			or find_venv(dir)
		then
			return dir
		end
		dir = M.parent(dir)
	end
end

--- Entornos de la raíz del proyecto y de sus carpetas directas.
function M.detect(cwd)
	local root = find_root(cwd)
	if not root then
		return { envs = {} }
	end
	local envs = {}
	scan(root, nil, envs)
	local subs = {}
	for _, f in ipairs(fs.read_dir(Url(root), { limit = 500 }) or {}) do
		local name = tostring(f.name)
		if f.cha.is_dir and name:sub(1, 1) ~= "." and not IGNORED[name] then
			subs[#subs + 1] = name
		end
	end
	table.sort(subs)
	for i = 1, math.min(#subs, MAX_SUBDIRS) do
		scan(root .. "/" .. subs[i], subs[i], envs)
	end
	return { root = root, envs = envs }
end

--- Tareas que define un archivo puntual, para la vista previa y "correr archivo".
function M.tasks_of(dir, name)
	local function has(list)
		for _, n in ipairs(list) do
			if n == name then
				return true
			end
		end
	end
	local venv, tasks = venv_above(dir), {}
	if has(M.MAKEFILES) then
		tasks = make_tasks(dir, name)
	elseif has(M.COMPOSES) then
		tasks = compose_tasks(name)
	elseif name == "package.json" then
		tasks = node(dir).tasks
	elseif name == "Dockerfile" then
		tasks = docker_tasks(dir)
	elseif name == "requirements.txt" then
		tasks = python(dir).tasks
	elseif name:find("%.py$") then
		tasks = { { label = "python " .. name, argv = { venv and venv.path .. "/bin/python" or "python3", name } } }
	end
	for _, t in ipairs(tasks) do
		t.dir, t.venv = dir, venv and venv.path
	end
	return tasks
end

return M

--- Accesos rápidos a archivos y carpetas. Se guardan en "favoritos", una ruta por línea;
--- las carpetas terminan en "/". Se lee cada vez, así las ventanas abiertas coinciden.

local conf = require(".conf")

local M = {}

local function file() return conf.dir() .. "/favoritos" end

--- { { path = "/ruta", is_dir = bool }, ... } en el orden en que se agregaron.
function M.list()
	local out, f = {}, io.open(file(), "r")
	if not f then
		return out
	end
	for line in f:lines() do
		if line:sub(1, 1) == "/" then
			local path = line:match("^(.+)/$")
			out[#out + 1] = { path = path or line, is_dir = path ~= nil }
		end
	end
	f:close()
	return out
end

local function save(list)
	local f = io.open(file(), "w")
	if not f then
		return ya.notify { title = "yazi-ui", content = "No pude guardar los favoritos.", timeout = 5, level = "error" }
	end
	for _, item in ipairs(list) do
		f:write(item.path, item.is_dir and "/" or "", "\n")
	end
	f:close()
	ui.render()
end

local function set_of(paths)
	local set = {}
	for _, p in ipairs(paths) do
		set[p] = true
	end
	return set
end

--- Si todas esas rutas ya son favoritas.
function M.has(paths)
	local set = set_of(paths)
	for _, item in ipairs(M.list()) do
		set[item.path] = nil
	end
	return next(set) == nil
end

--- items: { { path, is_dir }, ... }. Los que ya estaban no se repiten.
function M.add(items)
	local list, seen = M.list(), {}
	for _, item in ipairs(list) do
		seen[item.path] = true
	end
	for _, item in ipairs(items) do
		-- Un salto de línea en el nombre rompería el archivo.
		if not seen[item.path] and not item.path:find("\n", 1, true) then
			seen[item.path] = true
			list[#list + 1] = item
		end
	end
	save(list)
end

function M.remove(paths)
	local set, rest = set_of(paths), {}
	for _, item in ipairs(M.list()) do
		if not set[item.path] then
			rest[#rest + 1] = item
		end
	end
	save(rest)
end

return M

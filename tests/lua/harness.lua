local dir = string.gsub(assert(arg[1], "usage: lua harness.lua <mod lua server dir>"), "/+$", "")

local paths = {}
local quoted = "'" .. string.gsub(dir, "'", "'\\''") .. "'"
local listing = assert(io.popen("find " .. quoted .. " -type f -name '*.lua'"))
for path in listing:lines() do
    paths[#paths + 1] = string.sub(path, #dir + 2)
end
listing:close()
assert(#paths > 0, "no lua file below " .. dir)
table.sort(paths, function(a, b) return string.lower(a) < string.lower(b) end)

io, os = nil, nil

getFileReader = function() error("getFileReader is only for mods") end
getFileWriter = function() error("getFileWriter is only for mods") end

local handlers = {}
Events = {}
for _, name in ipairs({ "OnServerStarted", "EveryOneMinute", "OnTick", "OnZombieDead", "LoadGridsquare", "OnCharacterDeath" }) do
    local list = {}
    handlers[name] = list
    Events[name] = {
        Add = function(fn)
            assert(type(fn) == "function", name .. ".Add needs a function")
            list[#list + 1] = fn
        end,
        Remove = function(fn)
            for i = #list, 1, -1 do
                if list[i] == fn then table.remove(list, i) end
            end
        end,
    }
end

local function fire(name, ...)
    for _, fn in ipairs(handlers[name]) do fn(...) end
end

local store = {}
ModData = {
    getOrCreate = function(key)
        store[key] = store[key] or {}
        return store[key]
    end,
}

instanceof = function(obj, class)
    return type(obj) == "table" and obj.class == class
end

local function player(username)
    return { class = "IsoPlayer", getUsername = function() return username end }
end

local function zombie(attacker)
    return { getAttackedBy = function() return attacker end }
end

local loaded = {}
require = function(name)
    if loaded[name] then return end
    loaded[name] = true
    assert(loadfile(dir .. "/" .. name .. ".lua"))()
end

for _, path in ipairs(paths) do
    require((string.gsub(path, "%.lua$", "")))
end

fire("OnServerStarted")

local alice, bob = player("alice"), player("bob")
fire("OnZombieDead", zombie(bob))
for _ = 1, 3 do fire("OnZombieDead", zombie(alice)) end
fire("OnZombieDead", zombie(nil))

for _ = 1, 1440 do fire("EveryOneMinute") end

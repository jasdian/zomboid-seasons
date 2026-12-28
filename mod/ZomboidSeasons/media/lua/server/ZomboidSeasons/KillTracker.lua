ZomboidSeasons = ZomboidSeasons or {}
ZomboidSeasons.KillTracker = {}

local kills
local minutes = 0

local function onZombieDead(zombie)
    local killer = zombie:getAttackedBy()
    if not killer or not instanceof(killer, "IsoPlayer") then return end
    local username = killer:getUsername()
    if not username or username == "" then return end
    kills[username] = (kills[username] or 0) + 1
end

local function report()
    local names = {}
    for username in pairs(kills) do
        table.insert(names, username)
    end
    if #names == 0 then return end
    table.sort(names, function(a, b)
        if kills[a] ~= kills[b] then return kills[a] > kills[b] end
        return a < b
    end)
    local top = {}
    for i = 1, math.min(#names, ZomboidSeasons.Config.topSize) do
        top[i] = names[i] .. "=" .. kills[names[i]]
    end
    print("[ZomboidSeasons] kills top: " .. table.concat(top, " "))
end

local function onMinute()
    minutes = minutes + 1
    if minutes >= ZomboidSeasons.Config.reportEveryMinutes then
        minutes = 0
        report()
    end
end

function ZomboidSeasons.KillTracker.init()
    local data = ModData.getOrCreate("ZomboidSeasons_Kills")
    data.kills = data.kills or {}
    kills = data.kills
    Events.OnZombieDead.Add(onZombieDead)
    Events.EveryOneMinute.Add(onMinute)
end

ZomboidSeasons = ZomboidSeasons or {}

local function onServerStarted()
    local started = {}
    if ZomboidSeasons.Config.parts.KillCounter then
        ZomboidSeasons.KillTracker.init()
        table.insert(started, "KillCounter")
    end
    print("[ZomboidSeasons] Initialized (parts: " .. table.concat(started, ", ") .. ")")
end

Events.OnServerStarted.Add(onServerStarted)

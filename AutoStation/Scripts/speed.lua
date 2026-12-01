--[[
    AutoStation - station speed (Grounded 2, UE4SS Lua)
    Makes production stations work faster (x2, x3, x5, x10 or instant) and gives them a longer queue
    (x2 to x5), set from the KamiHub menu
    (or AutoStation\config.ini). Nothing in the game files is replaced.

      * every production station: ProductionTime (the station's own time per item)
      * recipes with their own time (RecipeData rows with bOverridesProductionTime)
      * processing stations such as drying racks and spits: GlobalItemData.ProcessingData times

    Items already in production finish at the speed they started with.
--]]

-- Loops run on the game thread. A LoopAsync thread runs this mod's Lua at the same time as the game
-- thread runs its callbacks (new objects, hooks), which can corrupt the mod's Lua state and crash the game.
local LoopAsync = function(ms, fn)
    if LoopInGameThreadWithDelay then return LoopInGameThreadWithDelay(ms, function() fn() end) end
    return _G.LoopAsync(ms, fn)
end


local TAG = "[AutoStation] "
local function log(fmt, ...) print(TAG .. string.format(fmt, ...) .. "\n") end

local INSTANT = 0.5 -- seconds per item in "instant" mode (0 would turn the station into a crafting bench)
local SCAN_SECONDS = 60 -- full re-check (new stations are also caught the moment they are created)

local MOD_DIR
do
    local ok, src = pcall(function() return debug.getinfo(1, "S").source end)
    if ok and src then MOD_DIR = src:gsub("^@", ""):match("^(.*[\\/])Scripts[\\/][^\\/]*$") end
    MOD_DIR = MOD_DIR or "ue4ss\\Mods\\AutoStation\\"
end
local CONFIG_FILE = MOD_DIR .. "config.ini"

local Config, lastText, changed = { Speed = "1", Queue = "1" }, nil, true
local function readConfig()
    local f = io.open(CONFIG_FILE, "r")
    if not f then
        f = io.open(CONFIG_FILE, "w")
        if f then f:write("; AutoStation settings - change them in the KamiHub menu or here\nSpeed = 1\nQueue = 1\n") f:close() end
        return
    end
    local text = f:read("a")
    f:close()
    if text == lastText then return end
    lastText, changed = text, true
    Config.Speed = text:match("\n?%s*Speed%s*=%s*([%w%.]+)") or "1"
    Config.Queue = text:match("\n?%s*Queue%s*=%s*([%w%.]+)") or "1"
end

local function valid(o)
    if o == nil then return false end
    local ok, v = pcall(function() return o:IsValid() end)
    return ok and v == true
end

local function addr(o)
    local ok, a = pcall(function() return o:GetAddress() end)
    return ok and tostring(a) or nil
end

-- game time -> time to use, or nil for the game's time
local function speedUp(game)
    if Config.Speed == "instant" then return math.min(game, INSTANT) end
    local m = tonumber(Config.Speed)
    if not m or m <= 1 then return nil end
    return game / m
end

-- tracked values: key -> { game, written }
local Track = {}
local function same(a, b) return math.abs(a - b) < 0.001 end
local function apply(key, cur, set, want)
    if type(cur) ~= "number" or cur <= 0 then return end
    local t = Track[key]
    if t and not same(cur, t.written) then t.game = cur
    elseif not t then t = { game = cur } end
    local target = (want or speedUp)(t.game)
    if target == nil then
        if Track[key] then
            if not same(cur, t.game) then pcall(set, t.game) end
            Track[key] = nil
        end
        return
    end
    t.written = target
    Track[key] = t
    if not same(cur, target) then pcall(set, target) end
end

---------------------------------------------------------------------------
-- Stations
---------------------------------------------------------------------------
local Reported = {}
-- atCreate: the game is creating the station right now (world loading or just built). The queue size is
-- only changed at that moment, like an old .pak did: changing it on a station that is already running
-- can crash the game.
-- Planters (garden plots, mushroom beds...): growing is not sped up. Speeding it up crashed the game
-- when mushrooms were planted or harvested.
local PLANTER_WORDS = { "plant", "garden", "grow", "farm", "seed", "sprout", "bed", "crop" }
local function isPlanter(text)
    text = (text or ""):lower()
    for _, w in ipairs(PLANTER_WORDS) do if text:find(w, 1, true) then return true end end
    return false
end

-- Only these stations get a longer queue. Planters, hatcheries and other "production" buildings keep
-- theirs: their queue is their planting/egg slots, and a planter with doubled slots crashed the game
-- when its mushrooms were harvested.
local QUEUE_STATIONS = {
    BP_Quern_C = true, BP_Smelter_C = true, BP_Kiln_C = true, BP_SpinningWheel_C = true,
    BP_CookingStation_C = true, BP_CookingStation_Underwater_C = true, BP_Refinery_C = true,
    BP_GlueFactory_C = true, BP_PaintMixer_C = true,
}

local function applyStation(b, atCreate)
    if not valid(b) then return end
    local okC, clsName = pcall(function() return b:GetClass():GetFName():ToString() end)
    if okC and isPlanter(clsName) then return end -- planters keep their growing time
    local ok, cur = pcall(function() return b.ProductionTime end)
    if not ok then return end
    local cls = "?"
    pcall(function() cls = b:GetClass():GetFName():ToString() end)
    local okQ, queue, sim = pcall(function() return b.MaxProductionItems, b.MaxSimulateousItems end)
    if not Reported[cls] and type(cur) == "number" then
        Reported[cls] = true
        log("speed: %s takes %.1f s per item, queue %s, at once %s", cls, cur,
            tostring(okQ and queue or "?"), tostring(okQ and sim or "?"))
    end
    local key = addr(b) or "?"
    apply(key .. ".ProductionTime", cur, function(v) b.ProductionTime = v end)
    if okQ and atCreate and QUEUE_STATIONS[cls] then
        apply(key .. ".MaxProductionItems", queue, function(v) b.MaxProductionItems = v end, function(game)
            local m = tonumber(Config.Queue)
            if not m or m <= 1 then return nil end
            return math.floor(game * m + 0.5)
        end)
    end
end

local function applyStations()
    for _, b in ipairs(FindAllOf("ProductionBuilding") or {}) do applyStation(b) end
end

---------------------------------------------------------------------------
-- Recipe and processing times (data tables)
---------------------------------------------------------------------------
local Data = { tables = nil, count = -1, lastSpeed = nil, names = {}, skipped = {} }


local function recipeTables()
    local all = FindAllOf("DataTable") or {}
    if Data.tables and Data.count == #all then return Data.tables, false end
    local list = {}
    for _, dt in ipairs(all) do
        local ok, name = pcall(function() return dt:GetRowStruct():GetFName():ToString() end)
        if ok and name == "RecipeData" then list[#list + 1] = dt end
    end
    local grew = not Data.tables or #list ~= #Data.tables
    Data.tables, Data.count = list, #all
    return list, grew
end

local function applyData()
    local tables, grew = recipeTables()
    if not grew and Data.lastSpeed == Config.Speed then return end
    Data.lastSpeed = Config.Speed
    local rows = 0
    for ti, dt in ipairs(tables) do
        pcall(function()
            dt:ForEachRow(function(rowName, row)
                local ok, over, cur = pcall(function() return row.bOverridesProductionTime, row.ProductionTime end)
                local tag = ""
                pcall(function() tag = row.CraftingBuildingTag.TagName:ToString() end)
                local skip = isPlanter(tag) or isPlanter(tostring(rowName))
                if ok and over and skip then
                    if grew and #Data.skipped < 40 then Data.skipped[#Data.skipped + 1] = tostring(rowName) .. "(" .. tag .. ")" end
                    -- planters keep the game's growing time (and get it back if an older version changed it)
                    apply("recipe:" .. ti .. ":" .. tostring(rowName), cur, function(v) row.ProductionTime = v end,
                        function() return nil end)
                elseif ok and over then
                    rows = rows + 1
                    if grew and #Data.names < 60 then
                        local tag = "?"
                        pcall(function() tag = row.CraftingBuildingTag.TagName:ToString() end)
                        Data.names[#Data.names + 1] = string.format("%s(%s %.0fs)", tostring(rowName), tag, cur or -1)
                    end
                    apply("recipe:" .. ti .. ":" .. tostring(rowName), cur, function(v) row.ProductionTime = v end)
                end
            end)
        end)
    end
    -- drying racks, spits and other processing types
    local gid = FindFirstOf("GlobalItemData")
    if valid(gid) then
        local ok, err = pcall(function()
            gid.ProcessingData:ForEach(function(i, elem)
                local entry = elem:get()
                local okT, cur = pcall(function() return entry.ProcessingTime end)
                if okT then apply("processing:" .. tostring(i), cur, function(v) entry.ProcessingTime = v end) end
            end)
        end)
        if not ok and grew then log("speed: processing times not changed (%s)", tostring(err)) end
    end
    if grew then
        log("speed: %d recipe table(s), %d recipes with their own time", #tables, rows)
        if #Data.names > 0 then log("speed: recipes with their own time: %s", table.concat(Data.names, " ")) end
        if #Data.skipped > 0 then log("speed: planter recipes left at game speed: %s", table.concat(Data.skipped, " ")) end
    end
end

---------------------------------------------------------------------------
-- Loop
---------------------------------------------------------------------------
pcall(function()
    NotifyOnNewObject("/Script/Maine.ProductionBuilding", function(b) pcall(applyStation, b, true) end)
end)

local lastScan, busy = -1000, false
LoopAsync(1000, function()
    if busy then return false end
    busy = true
    ExecuteInGameThread(function()
        local ok, err = pcall(function()
            readConfig()
            local now = os.time()
            if changed or now - lastScan >= SCAN_SECONDS then
                if changed then log("speed: %s", Config.Speed == "1" and "game speed" or (Config.Speed == "instant" and "instant" or ("x" .. Config.Speed))) end
                changed, lastScan = false, now
                applyStations()
                applyData()
            end
        end)
        if not ok then log("speed error: %s", tostring(err)) end
        busy = false
    end)
    return false
end)

log("station speed loaded - settings %s", CONFIG_FILE)

-- TrueMusicFixKeepYourTapes_Shared.lua
-- Helpers to take a "snapshot" of a cassette and rebuild it from that snapshot.

TMFixKeepYourTapes = TMFixKeepYourTapes or {}
TMFixKeepYourTapes.MODULE      = "TrueMusicFixKeepYourTapes"   -- module name for sendClientCommand
TMFixKeepYourTapes.VEHICLE_KEY = "TrueMusicFixKeepYourTapes"   -- key in the vehicle radio item's modData

local MAX_DEPTH = 5

--- Deep copy limited to serializable values (string/number/boolean/table).
function TMFixKeepYourTapes.copyValue(v, depth)
    depth = depth or 0
    local t = type(v)
    if t == "string" or t == "number" or t == "boolean" then
        return v
    end
    if t == "table" and depth < MAX_DEPTH then
        local out = {}
        for k, val in pairs(v) do
            local kt = type(k)
            if kt == "string" or kt == "number" then
                local c = TMFixKeepYourTapes.copyValue(val, depth + 1)
                if c ~= nil then out[k] = c end
            end
        end
        return out
    end
    return nil
end

--- Takes a snapshot of an InventoryItem (the cassette) before True Music destroys it.
function TMFixKeepYourTapes.take(item)
    if not item then return nil end
    return {
        type      = item:getType(),       -- what True Music stores in tcmusic.mediaItem
        fullType  = item:getFullType(),   -- includes the module: unambiguous recreation
        name      = item:isCustomName() and item:getName() or nil,
        condition = item:getCondition(),
        favorite  = item:isFavorite() or nil,
        modData   = TMFixKeepYourTapes.copyValue(item:getModData(), 0),
    }
end

--- Sends a log line from the client to the server console.
function TMFixKeepYourTapes.serverLog(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[#parts + 1] = tostring(select(i, ...))
    end
    local msg = table.concat(parts, " ")

    if isClient() then
        -- multiplayer client: goes over the network to the server
        sendClientCommand(getPlayer(), TMFixKeepYourTapes.MODULE, "log", { msg = msg })
    end
    -- single player or the server itself: just print locally
    print("[Keep Your Tapes] " .. msg)
end

--- Rebuilds the cassette from the snapshot. Returns nil if the item type no longer exists.
function TMFixKeepYourTapes.restore(snap)
    TMFixKeepYourTapes.serverLog("restore snap" ..tostring(snap))
    if type(snap) ~= "table" or not snap.fullType then
        TMFixKeepYourTapes.serverLog("restore: snap type invalid")
        return nil end
    if not getScriptManager():FindItem(snap.fullType) then
        TMFixKeepYourTapes.serverLog("restore: snap fullType invalid")
        return nil end

    local item = instanceItem(snap.fullType)
    if not item then
        TMFixKeepYourTapes.serverLog("restore: item invalid")
        return nil end

    if snap.name then
        item:setName(snap.name)
        item:setCustomName(true)
    end
    if snap.condition then
        item:setCondition(snap.condition)
    end
    if snap.favorite then
        item:setFavorite(true)
    end
    if type(snap.modData) == "table" then
        local md = item:getModData()
        for k, v in pairs(snap.modData) do
            md[k] = TMFixKeepYourTapes.copyValue(v, 0)
        end
    end
    TMFixKeepYourTapes.serverLog("item created successfully " ..tostring(item))

    return item
end


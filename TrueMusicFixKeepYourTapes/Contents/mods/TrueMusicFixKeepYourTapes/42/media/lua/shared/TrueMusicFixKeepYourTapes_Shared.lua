-- TrueMusicFixKeepYourTapes_Shared.lua
-- Helpers shared by client and server: cassette snapshots, media lookup and logging.

TMFixKeepYourTapes = TMFixKeepYourTapes or {}
TMFixKeepYourTapes.MODULE      = "TrueMusicFixKeepYourTapes"   -- module name for sendClientCommand
TMFixKeepYourTapes.VEHICLE_KEY = "TrueMusicFixKeepYourTapes"   -- key in the vehicle radio item's modData

local MAX_DEPTH = 5

--- Sends a log line to the server console (and prints it locally).
function TMFixKeepYourTapes.serverLog(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[#parts + 1] = tostring(select(i, ...))
    end
    local msg = table.concat(parts, " ")

    if isClient() then
        -- multiplayer client: goes over the network to the server
        -- (getPlayer() is nil while Lua files are still loading)
        local player = getPlayer()
        if player then
            sendClientCommand(player, TMFixKeepYourTapes.MODULE, "log", { msg = msg })
        end
    end
    print("[Keep Your Tapes] " .. msg)
end

--- Short description of an item for logs: "Tsarcraft.CassetteX #1234 'My tape'".
function TMFixKeepYourTapes.describe(item)
    if not item then return "nil" end
    local s = tostring(item:getFullType()) .. " #" .. tostring(item:getID())
    if item:isCustomName() then
        s = s .. " '" .. tostring(item:getName()) .. "'"
    end
    return s
end

--- Short description of a snapshot for logs.
function TMFixKeepYourTapes.describeSnap(snap)
    if type(snap) ~= "table" then return "nil" end
    local s = tostring(snap.fullType or snap.type)
    if snap.name then s = s .. " '" .. tostring(snap.name) .. "'" end
    if snap.condition then s = s .. " cond=" .. tostring(snap.condition) end
    return s
end

--- Snapshot key for a device slot (string key: avoids sparse numeric tables when serializing).
function TMFixKeepYourTapes.slotKey(slot)
    return "s" .. tostring(slot or 1)
end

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

--- Finds the script item of a medium, by full type ("Tsarcraft.CassetteX") or by
--- bare type ("CassetteX", what True Music stores). Same lookup order as True Music.
function TMFixKeepYourTapes.findMediaScript(mediaType)
    if type(mediaType) ~= "string" or mediaType == "" then return nil end
    local sm = getScriptManager()
    if string.find(mediaType, ".", 1, true) then
        return sm:FindItem(mediaType)
    end
    return sm:FindItem("Tsarcraft." .. mediaType) or sm:FindItem(mediaType)
end

--- True if the script item is a True Music cassette or vinyl.
function TMFixKeepYourTapes.isTrueMusicMedia(scriptItem)
    return scriptItem ~= nil and GlobalMusic ~= nil and GlobalMusic[scriptItem:getName()] ~= nil
end

--- Takes a snapshot of an InventoryItem (the cassette) before it is removed.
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

--- Rebuilds the cassette from the snapshot. Returns nil if the item type no longer exists.
function TMFixKeepYourTapes.restore(snap)
    if type(snap) ~= "table" or not snap.fullType then
        TMFixKeepYourTapes.serverLog("restore: invalid snapshot")
        return nil
    end
    if not getScriptManager():FindItem(snap.fullType) then
        TMFixKeepYourTapes.serverLog("restore: unknown item type " .. tostring(snap.fullType))
        return nil
    end

    local item = instanceItem(snap.fullType)
    if not item then
        TMFixKeepYourTapes.serverLog("restore: instanceItem failed for " .. tostring(snap.fullType))
        return nil
    end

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
    TMFixKeepYourTapes.serverLog("restore: created " .. TMFixKeepYourTapes.describe(item) ..
        " from snapshot " .. TMFixKeepYourTapes.describeSnap(snap))
    return item
end

--- Rebuilds a medium from a snapshot, falling back to a plain item of the given type.
function TMFixKeepYourTapes.createMedia(snap, mediaType)
    local item = snap and TMFixKeepYourTapes.restore(snap)
    if item then return item end
    TMFixKeepYourTapes.serverLog("createMedia: no usable snapshot, recreating by type " .. tostring(mediaType))
    local script = TMFixKeepYourTapes.findMediaScript(mediaType or (snap and snap.type))
    if not script then
        TMFixKeepYourTapes.serverLog("createMedia: type " .. tostring(mediaType) .. " is not a registered item")
        return nil
    end
    item = instanceItem(script:getFullName())
    TMFixKeepYourTapes.serverLog("createMedia: created " .. TMFixKeepYourTapes.describe(item))
    return item
end

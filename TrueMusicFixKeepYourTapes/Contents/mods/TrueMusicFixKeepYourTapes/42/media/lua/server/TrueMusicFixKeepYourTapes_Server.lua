-- TrueMusicFixKeepYourTapes_Server.lua
-- Server-authoritative inventory changes for True Music media (Build 42).
--
-- True Music's timed action only runs on the client (it has no complete()), and the
-- dedicated server never executes client/ Lua. So every inventory change (removing the
-- inserted cassette, handing the ejected one back) is requested here and synced to
-- clients with sendRemoveItemFromContainer / sendAddItemToContainer, like vanilla B42.

if isClient() then return end
require "TrueMusicFixKeepYourTapes_Shared"

local KYT = TMFixKeepYourTapes
local MAX_DISTANCE = 6        -- tiles; a client can only touch nearby vehicles
local MAX_LOG_LENGTH = 500    -- cap message size so a client can't flood the server log

local Commands = {}
KYT.Commands = Commands       -- single player calls these directly (see client file)

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function syncRemove(player, container, item)
    if player:getPrimaryHandItem() == item or player:getSecondaryHandItem() == item then
        player:removeFromHands(item)
        if isServer() then sendEquip(player) end
        KYT.serverLog("syncRemove: unequipped " .. KYT.describe(item))
    end
    container:Remove(item)
    sendRemoveItemFromContainer(container, item)
    KYT.serverLog("syncRemove: removed " .. KYT.describe(item) .. " from " .. player:getUsername())
end

local function syncAdd(player, container, item)
    container:AddItem(item)
    sendAddItemToContainer(container, item)
    KYT.serverLog("syncAdd: gave " .. KYT.describe(item) .. " to " .. player:getUsername())
end

local function notifyMediaLost(player)
    if isServer() then
        sendServerCommand(player, KYT.MODULE, "mediaLost", {})
    else
        player:Say(getText("IGUI_TC_media_lost"))
    end
end

local function isNearVehicle(player, vehicle)
    if player:getVehicle() == vehicle then return true end
    local dx, dy = player:getX() - vehicle:getX(), player:getY() - vehicle:getY()
    return dx * dx + dy * dy <= MAX_DISTANCE * MAX_DISTANCE
end

--- Returns vehicle, radio part, installed radio item (or nil if the request is not valid).
local function getVehicleRadio(player, args)
    local vehicle = args.vehicle and getVehicleById(args.vehicle)
    if not vehicle then
        KYT.serverLog("getVehicleRadio: vehicle " .. tostring(args.vehicle) .. " not found")
        return nil
    end
    if not isNearVehicle(player, vehicle) then
        KYT.serverLog("getVehicleRadio: " .. player:getUsername() .. " is too far from vehicle " .. tostring(args.vehicle))
        return nil
    end
    local part = vehicle:getPartById("Radio")
    if not part then
        KYT.serverLog("getVehicleRadio: vehicle " .. tostring(args.vehicle) .. " has no Radio part")
        return nil
    end
    local radio = part:getInventoryItem()
    if not radio then
        KYT.serverLog("getVehicleRadio: vehicle " .. tostring(args.vehicle) .. " has no radio installed")
    end
    return vehicle, part, radio
end

local function transmitRadio(vehicle, part)
    vehicle:transmitPartModData(part)
    vehicle:transmitPartItem(part)     -- replicates the radio item (and its modData) to clients
    vehicle:updateParts()
end

---------------------------------------------------------------------------
-- Vehicle radio: the whole insert/eject runs here, the part modData is server-owned
---------------------------------------------------------------------------
function Commands.insertVehicleMedia(player, args)
    KYT.serverLog("insertVehicleMedia: from " .. player:getUsername() ..
        ", vehicle " .. tostring(args.vehicle) .. ", item #" .. tostring(args.itemId))
    local vehicle, part, radio = getVehicleRadio(player, args)
    if not radio then return end

    local inv = player:getInventory()
    local item = args.itemId and inv:getItemById(args.itemId)
    if not item then
        KYT.serverLog("insertVehicleMedia: item " .. tostring(args.itemId) .. " not in inventory of " .. player:getUsername())
        return
    end

    -- same compatibility rule as True Music: radio type must accept this medium
    local musicPlayer = TCMusic and TCMusic.VehicleMusicPlayer[radio:getFullType()]
    if not musicPlayer or GlobalMusic[item:getType()] ~= musicPlayer then
        KYT.serverLog("insertVehicleMedia: rejected, radio " .. tostring(radio:getFullType()) ..
            " does not accept " .. KYT.describe(item))
        return
    end

    local md = part:getModData()
    md.tcmusic = md.tcmusic or {}
    if md.tcmusic.mediaItem then
        KYT.serverLog("insertVehicleMedia: rejected, radio already holds " .. tostring(md.tcmusic.mediaItem))
        return
    end

    local snap = KYT.take(item)
    syncRemove(player, inv, item)

    md.tcmusic.mediaItem  = item:getType()
    md.tcmusic.isPlaying  = false
    md.tcmusic.volume     = part:getDeviceData():getDeviceVolume()
    md.tcmusic.deviceType = "VehiclePart"
    radio:getModData()[KYT.VEHICLE_KEY] = snap

    transmitRadio(vehicle, part)
    KYT.serverLog("insertVehicleMedia: vehicle " .. tostring(args.vehicle) .. " now holds " ..
        tostring(md.tcmusic.mediaItem) .. ", snapshot " .. KYT.describeSnap(snap))
end

function Commands.ejectVehicleMedia(player, args)
    KYT.serverLog("ejectVehicleMedia: from " .. player:getUsername() .. ", vehicle " .. tostring(args.vehicle))
    local vehicle, part, radio = getVehicleRadio(player, args)
    if not part then return end

    local tc = part:getModData().tcmusic
    local mediaType = tc and tc.mediaItem
    if not mediaType then
        KYT.serverLog("ejectVehicleMedia: radio is empty, nothing to eject")
        return
    end

    local snap = radio and radio:getModData()[KYT.VEHICLE_KEY]
    if snap and snap.type ~= mediaType then
        KYT.serverLog("ejectVehicleMedia: stale snapshot (" .. tostring(snap.type) .. " vs " .. tostring(mediaType) .. "), ignored")
        snap = nil
    elseif snap then
        KYT.serverLog("ejectVehicleMedia: snapshot found " .. KYT.describeSnap(snap))
    else
        KYT.serverLog("ejectVehicleMedia: no snapshot for " .. tostring(mediaType))
    end
    local item = KYT.createMedia(snap, mediaType)

    tc.mediaItem = nil
    tc.isPlaying = false
    if radio then radio:getModData()[KYT.VEHICLE_KEY] = nil end
    transmitRadio(vehicle, part)
    KYT.serverLog("ejectVehicleMedia: vehicle " .. tostring(args.vehicle) .. " radio cleared")

    if item then
        syncAdd(player, player:getInventory(), item)
    else
        KYT.serverLog("ejectVehicleMedia: media " .. tostring(mediaType) .. " is not a registered item")
        notifyMediaLost(player)
    end
end

---------------------------------------------------------------------------
-- Boombox / walkman / world player: device state stays client-side (as in True Music),
-- only the inventory change happens here.
---------------------------------------------------------------------------
function Commands.removeItem(player, args)
    KYT.serverLog("removeItem: from " .. player:getUsername() .. ", item #" .. tostring(args.itemId))
    local inv = player:getInventory()
    local item = args.itemId and inv:getItemById(args.itemId)
    if not item then
        KYT.serverLog("removeItem: item " .. tostring(args.itemId) .. " not in inventory of " .. player:getUsername())
        return
    end
    if not KYT.isTrueMusicMedia(item:getScriptItem()) then   -- only cassettes / vinyls
        KYT.serverLog("removeItem: rejected, " .. KYT.describe(item) .. " is not a True Music medium")
        return
    end
    syncRemove(player, inv, item)
end

function Commands.giveItem(player, args)
    local snap = args.snapshot
    KYT.serverLog("giveItem: from " .. player:getUsername() .. ", snapshot " .. KYT.describeSnap(snap))
    if type(snap) ~= "table" then
        KYT.serverLog("giveItem: rejected, invalid snapshot")
        return
    end
    -- only True Music media can be created this way
    if not KYT.isTrueMusicMedia(KYT.findMediaScript(snap.fullType or snap.type)) then
        KYT.serverLog("giveItem: rejected, " .. tostring(snap.fullType or snap.type) .. " is not a True Music medium")
        return
    end

    local item = KYT.createMedia(snap, snap.type)
    if item then
        syncAdd(player, player:getInventory(), item)
    else
        notifyMediaLost(player)
    end
end

---------------------------------------------------------------------------
-- Logging from clients
---------------------------------------------------------------------------
function Commands.log(player, args)
    local msg = tostring(args.msg or "")
    if #msg > MAX_LOG_LENGTH then
        msg = msg:sub(1, MAX_LOG_LENGTH) .. "..."
    end
    local who = player and player:getUsername() or "?"
    print("[Keep Your Tapes][client:" .. who .. "] " .. msg)
end

local function onClientCommand(module, command, player, args)
    if module ~= KYT.MODULE then return end
    local fn = Commands[command]
    if fn and player then fn(player, args or {}) end
end

Events.OnClientCommand.Add(onClientCommand)
KYT.serverLog("server commands registered")

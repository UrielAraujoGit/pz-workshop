-- TrueMusicFixKeepYourTapes_Client.lua
-- Wraps True Music's AddMedia / RemoveMedia to store and restore the cassette snapshot.

require "TCMusicClientFunctions"
require "RadioCom/ISTCBoomboxAction"
require "TrueMusicFixKeepYourTapes_Shared"

if not ISTCBoomboxAction or not TCMusic then
    TMFixKeepYourTapes.serverLog("True Music is not loaded, patch will not be applied")
    return
end
TMFixKeepYourTapes.serverLog("True Music loaded successfully")
if ISTCBoomboxAction.__tmFixKeepYourTapesPatched then return end
ISTCBoomboxAction.__tmFixKeepYourTapesPatched = true

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function getTC(action)
    return action.device and action.device:getModData().tcmusic
end

local function getDeviceType(action)
    local tc = getTC(action)
    return tc and tc.deviceType
end

local function slotKey(slot)
    return "s" .. tostring(slot or 1)   -- string key: avoids sparse numeric tables when serializing
end

-- Same slot logic True Music uses in performAddMedia
local function getAddSlot(action)
    if TCMusic.isBoomboxDevice(action.device) then
        return action.mediaSlot or 1
    end
    return 1
end

-- Same slot logic True Music uses in performRemoveMedia
local function getRemoveSlot(action)
    if TCMusic.isBoomboxDevice(action.device) then
        local tc = getTC(action)
        return action.mediaSlot or (tc and tc.activeMediaSlot) or 1
    end
    return 1
end

local function readSnapshot(action, slot)
    TMFixKeepYourTapes.serverLog("readSnapshot: " .. tostring(slot))
    if getDeviceType(action) == "VehiclePart" then
        -- Vehicle: the snapshot lives on the installed radio item (it travels with the radio)
        local radio = action.device:getInventoryItem()
        return radio and radio:getModData()[TMFixKeepYourTapes.VEHICLE_KEY]
    end
    -- Boombox / walkman / world object: stored inside tcmusic, so it travels when
    -- True Music copies tcmusic while picking up or placing the device.
    local tc = getTC(action)
    return tc and tc.tmKeepYourTapes and tc.tmKeepYourTapes[slotKey(slot)]
end

--- snap = nil clears the snapshot
local function writeSnapshot(action, slot, snap)
    TMFixKeepYourTapes.serverLog("writeSnapshot: slot " .. tostring(slot) .. ", snap " .. tostring(snap))

    local deviceType = getDeviceType(action)
    if deviceType == "VehiclePart" then
        TMFixKeepYourTapes.serverLog("writeSnapshot: IS VehiclePart")
        -- The part item's modData is written by the server (see TrueMusicFixKeepYourTapes_Server.lua)
        local vehicle = action.device:getVehicle()
        if vehicle then
            TMFixKeepYourTapes.serverLog("writeSnapshot: sendClientCommand (setVehicleSnapshot) vehicle " .. tostring(vehicle:getId()) .. ", snap " .. tostring(snap))
            sendClientCommand(action.character, TMFixKeepYourTapes.MODULE, "setVehicleSnapshot",
                { vehicle = vehicle:getId(), snapshot = snap })
        end
        return
    end

    local tc = getTC(action)
    if not tc then return end
    tc.tmKeepYourTapes = tc.tmKeepYourTapes or {}
    tc.tmKeepYourTapes[slotKey(slot)] = snap
    if deviceType == "IsoObject" then
        action.device:transmitModData()
    end
end

---------------------------------------------------------------------------
-- AddMedia: take the snapshot BEFORE True Music destroys the item
---------------------------------------------------------------------------
local origAdd = ISTCBoomboxAction.performAddMedia

function ISTCBoomboxAction:performAddMedia()
    local item = self.secondaryItem
    local willInsert = item and item:getContainer() and self:isValidAddMedia()
    local snap = willInsert and TMFixKeepYourTapes.take(item) or nil
    local slot = getAddSlot(self)

    TMFixKeepYourTapes.serverLog("performAddMedia: item " ..tostring(item) .. ", willInsert " ..tostring(willInsert) .. ", slot " ..tostring(slot))

    origAdd(self)   -- True Music: stores the type in tcmusic and destroys the item

    if snap then
        writeSnapshot(self, slot, snap)
    end
end

---------------------------------------------------------------------------
-- RemoveMedia: temporarily replaces TCMusic.createMediaItem so that
-- True Music hands back the cassette rebuilt from the snapshot.
---------------------------------------------------------------------------
local origRemove = ISTCBoomboxAction.performRemoveMedia

function ISTCBoomboxAction:performRemoveMedia()
    TMFixKeepYourTapes.serverLog("performRemoveMedia")

    if not (self:isValidRemoveMedia() and self.character:getInventory()) then
        return origRemove(self)
    end

    local slot = getRemoveSlot(self)
    local snap = readSnapshot(self, slot)
    if not snap then
        TMFixKeepYourTapes.serverLog("performRemoveMedia: snap not found")
        return origRemove(self)   -- no snapshot: original behavior (recreate by type)
    end

    local origCreate = TCMusic.createMediaItem
    TCMusic.createMediaItem = function(mediaType)
        -- only use the snapshot if it matches the media actually being ejected
        if mediaType == snap.type then
            local restored = TMFixKeepYourTapes.restore(snap)
            if restored then return restored end
        end
        return origCreate(mediaType)
    end

    local ok, err = pcall(origRemove, self)
    TCMusic.createMediaItem = origCreate   -- always restore, even if an error occurred

    writeSnapshot(self, slot, nil)         -- the slot is now empty: clear the snapshot

    if not ok then error(err) end
end

TMFixKeepYourTapes.serverLog("patch from AddMedia/RemoveMedia applied")
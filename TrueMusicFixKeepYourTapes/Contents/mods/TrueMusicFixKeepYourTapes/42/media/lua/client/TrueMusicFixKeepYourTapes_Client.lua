-- TrueMusicFixKeepYourTapes_Client.lua
-- Replaces True Music's AddMedia / RemoveMedia with Build 42 multiplayer-safe versions.
--
-- True Music changes the inventory locally (DoRemoveItem / AddItem / removeItemOnServer),
-- which B42 does not sync. Here the device state is still handled like True Music does,
-- but every inventory change is done by the server (TrueMusicFixKeepYourTapes_Server.lua).

require "TCMusicClientFunctions"
require "RadioCom/ISTCBoomboxAction"
require "RadioCom/RadioWindowModules/TCRWMMedia"
require "TrueMusicFixKeepYourTapes_Shared"

local KYT = TMFixKeepYourTapes

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function getTC(action)
    return action.device and action.device:getModData().tcmusic
end

--- Multiplayer: send to the server. Single player: run the server handler directly.
local function sendCommand(player, command, args)
    if isClient() then
        KYT.serverLog("sendCommand: " .. command .. " -> server")
        sendClientCommand(player, KYT.MODULE, command, args)
    elseif KYT.Commands and KYT.Commands[command] then
        KYT.serverLog("sendCommand: " .. command .. " (single player, direct call)")
        KYT.Commands[command](player, args)
    else
        KYT.serverLog("sendCommand: " .. command .. " has no handler (server file not loaded?)")
    end
end

---------------------------------------------------------------------------
-- AddMedia
---------------------------------------------------------------------------
local function performAddMedia(self)
    local item = self.secondaryItem
    local tc = getTC(self)
    local deviceType = tc and tc.deviceType
    KYT.serverLog("performAddMedia: item " .. KYT.describe(item) .. ", device " .. tostring(deviceType) ..
        ", slot " .. tostring(self.mediaSlot))
    if not (item and self:isValidAddMedia()) then
        KYT.serverLog("performAddMedia: action not valid, skipped")
        return
    end

    -- the UI moves the medium to the main inventory first (see addMediaAux below)
    if not self.character:getInventory():containsID(item:getID()) then
        KYT.serverLog("performAddMedia: item not in main inventory, aborted")
        return
    end

    if deviceType == "VehiclePart" then
        -- the server removes the item, stores the snapshot and updates the radio
        local vehicle = self.device:getVehicle()
        if vehicle then
            sendCommand(self.character, "insertVehicleMedia", { vehicle = vehicle:getId(), itemId = item:getID() })
        end
        return
    end

    -- Boombox / walkman / world player: device state handled client-side, like True Music
    local mediaType = item:getType()
    local slot = 1
    if TCMusic.isBoomboxDevice(self.device) then
        slot = self.mediaSlot or 1
        local slots = TCMusic.getBoomboxMediaSlots(tc)
        slots[slot] = mediaType
        if not tc.mediaItem then
            TCMusic.setBoomboxMediaSlot(tc, slot)
        end
    else
        tc.mediaItem = mediaType
    end

    -- snapshot inside tcmusic, so it travels when True Music copies tcmusic
    tc.tmKeepYourTapes = tc.tmKeepYourTapes or {}
    tc.tmKeepYourTapes[KYT.slotKey(slot)] = KYT.take(item)
    KYT.serverLog("performAddMedia: stored " .. tostring(mediaType) .. " in slot " .. tostring(slot) ..
        " of " .. tostring(deviceType) .. ", snapshot " .. KYT.describeSnap(tc.tmKeepYourTapes[KYT.slotKey(slot)]))

    if deviceType == "IsoObject" then
        self.device:transmitModData()
    end

    sendCommand(self.character, "removeItem", { itemId = item:getID() })
end

---------------------------------------------------------------------------
-- RemoveMedia
---------------------------------------------------------------------------
local function performRemoveMedia(self)
    if not (self:isValidRemoveMedia() and self.character:getInventory()) then
        KYT.serverLog("performRemoveMedia: action not valid, skipped")
        return
    end

    local tc = getTC(self)
    local deviceType = tc.deviceType
    local isBoombox = TCMusic.isBoomboxDevice(self.device)
    local slot = self.mediaSlot or tc.activeMediaSlot or 1
    local resumeAutoplay = isBoombox and tc.autoplay and tc.isPlaying
    local mediaItem = isBoombox and TCMusic.getBoomboxMediaSlots(tc)[slot] or tc.mediaItem
    local removingActiveSlot = not isBoombox or slot == (tc.activeMediaSlot or 1)
    KYT.serverLog("performRemoveMedia: media " .. tostring(mediaItem) .. ", device " .. tostring(deviceType) ..
        ", slot " .. tostring(slot) .. ", boombox " .. tostring(isBoombox) .. ", activeSlot " .. tostring(removingActiveSlot))

    if deviceType == "VehiclePart" then
        local vehicle = self.device:getVehicle()
        if vehicle and vehicle:getEmitter() then
            vehicle:getEmitter():stopAll()
        end
        -- local copy for an immediate UI update; the server owns the real state
        tc.mediaItem = nil
        tc.isPlaying = false
        if vehicle then
            sendCommand(self.character, "ejectVehicleMedia", { vehicle = vehicle:getId() })
        end
        return
    end

    -- hand the medium back (created on the server from the snapshot)
    local snapKey = KYT.slotKey(isBoombox and slot or 1)
    local snap = tc.tmKeepYourTapes and tc.tmKeepYourTapes[snapKey]
    if snap and snap.type == mediaItem then
        KYT.serverLog("performRemoveMedia: snapshot found for " .. snapKey .. ": " .. KYT.describeSnap(snap))
    else
        KYT.serverLog("performRemoveMedia: no matching snapshot for " .. snapKey .. " (found " ..
            KYT.describeSnap(snap) .. "), recreating by type")
        local script = KYT.findMediaScript(mediaItem)
        snap = script and { type = mediaItem, fullType = script:getFullName() } or nil
    end
    if snap then
        sendCommand(self.character, "giveItem", { snapshot = snap })
    else
        print("[Keep Your Tapes] media \"" .. tostring(mediaItem) .. "\" is not a registered item, nothing to give back")
        self.character:Say(getText("IGUI_TC_media_lost"))
    end
    if tc.tmKeepYourTapes then
        tc.tmKeepYourTapes[snapKey] = nil
    end

    -- stop the sound and clear the slot (same logic as True Music)
    if removingActiveSlot then
        if deviceType == "InventoryItem" then
            local musicId = self.character:getModData().tcmusicid
            if musicId then
                self.character:getEmitter():stopSound(musicId)
                self.character:getModData().tcmusicid = nil
            end
        else
            local emitter = self.deviceData:getEmitter()
            if emitter then
                emitter:stopAll()
            end
        end
    end

    if isBoombox then
        local slots = TCMusic.getBoomboxMediaSlots(tc)
        slots[slot] = nil
        if removingActiveSlot then
            tc.mediaItem = nil
            local nextSlot = TCMusic.getNextBoomboxMediaSlot(tc, tc.autoplay and slot or 0)
            if nextSlot then
                TCMusic.setBoomboxMediaSlot(tc, nextSlot)
            else
                tc.activeMediaSlot = nil
                tc.mediaItem = nil
            end
            tc.isPlaying = false
            local musicId
            if deviceType == "InventoryItem" then
                musicId = isClient() and self.character:getOnlineID() or self.character:getUsername()
            else
                musicId = "#" .. self.device:getX() .. "-" .. self.device:getY() .. "-" .. self.device:getZ()
            end
            ModData.getOrCreate("trueMusicData")["now_play"][musicId] = nil
            if isClient() then ModData.transmit("trueMusicData") end
        end
    else
        tc.mediaItem = nil
        tc.isPlaying = false
    end

    if deviceType == "IsoObject" then
        self.device:transmitModData()
    end

    KYT.serverLog("performRemoveMedia: slot cleared, device now holds " .. tostring(tc.mediaItem))

    if resumeAutoplay and tc.mediaItem then
        KYT.serverLog("performRemoveMedia: autoplay resumes with " .. tostring(tc.mediaItem))
        self:performTogglePlayMedia()
    end
end

---------------------------------------------------------------------------
-- UI: move the medium to the main inventory before inserting it (like vanilla RWMMedia)
---------------------------------------------------------------------------
local function patchMediaPanel()
    if TCRWMMedia.__kytPatched then return end
    TCRWMMedia.__kytPatched = true

    local origAddMediaAux = TCRWMMedia.addMediaAux
    function TCRWMMedia:addMediaAux(item, slot)
        local container = item:getContainer()
        KYT.serverLog("addMediaAux: " .. KYT.describe(item) .. " from container " ..
            tostring(container and container:getType()) .. ", slot " .. tostring(slot))
        if item:getWorldItem() and not luautils.walkAdj(self.player, item:getWorldItem():getSquare(), true) then
            KYT.serverLog("addMediaAux: cannot walk to the world item, cancelled")
            return
        end
        ISInventoryPaneContextMenu.transferIfNeeded(self.player, item)
        return origAddMediaAux(self, item, slot)
    end
end

---------------------------------------------------------------------------
-- Install (now and again at game start, in case True Music's tables were recreated)
---------------------------------------------------------------------------
local function applyPatch()
    if not (ISTCBoomboxAction and TCMusic and TCRWMMedia) then
        KYT.serverLog("True Music is not loaded, patch not applied")
        return
    end
    KYT.serverLog("True Music loaded successfully")
    patchMediaPanel()
    if ISTCBoomboxAction.__kytPatched then return end
    ISTCBoomboxAction.__kytPatched = true
    ISTCBoomboxAction.performAddMedia = performAddMedia
    ISTCBoomboxAction.performRemoveMedia = performRemoveMedia
    KYT.serverLog("AddMedia/RemoveMedia patch applied")
end

applyPatch()
Events.OnGameStart.Add(applyPatch)

-- server -> client notifications
Events.OnServerCommand.Add(function(module, command, args)
    if module ~= KYT.MODULE then return end
    KYT.serverLog("OnServerCommand: " .. tostring(command))
    if command == "mediaLost" then
        local player = getPlayer()
        if player then player:Say(getText("IGUI_TC_media_lost")) end
    end
end)

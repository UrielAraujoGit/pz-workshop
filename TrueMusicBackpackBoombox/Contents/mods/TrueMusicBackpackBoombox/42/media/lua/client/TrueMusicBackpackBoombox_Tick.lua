-- TrueMusicBackpackBoombox_Tick.lua
-- Replaces True Music's global OnRenderTickClientCheckMusic (TCTickCheckMusic.lua).
--
-- True Music only plays a carried boombox for OTHER players when it is in the
-- secondary hand. This copy is identical to True Music's, except for the
-- "other players" branch, which also accepts the boombox attached to a
-- backpack's bedroll slot (see TBB.getBedrollMusicPlayer below).
--
-- The whole function has to be copied because its state tables are file-local.
-- When True Music updates TCTickCheckMusic.lua, re-copy it and re-apply the
-- blocks marked "TrueMusicBackpackBoombox".
--
-- True Music's startTrueMusicTick() registers the global by name on
-- OnCreatePlayer, so redefining it here (after its file has loaded) is enough.

require "TCMusicClientFunctions"
require "TCTickCheckMusic"
require "TrueMusicBackpackBoombox_Shared"

local TBB = TrueMusicBackpackBoombox
local originalTick = OnRenderTickClientCheckMusic -- True Music's version, replaced below

local localWoMusicTable = {}
local localPlayerMusicTable = {}
local localVehicleMusicTable = {}

local tickControl = 100 -- Reduces how often the script runs. Higher number - fewer runs
local tickStart = 0

function OnRenderTickClientCheckMusic ()
    tickStart = tickStart + 1
    if tickStart % tickControl == 0 then
        tickStart = 0
        -- Request music data from the server
        if isClient() then 
            ModData.request("trueMusicData") 
        end
        
        -- check whether music is playing in vehicles near us
        -- B42: getCell() can be nil during loading/teleport, and the container returned by getVehicles()
        -- is no longer guaranteed to be int-indexed (no :get(i)).
        -- So take a stable snapshot via :toArray() and guard every entry.
        local cell = getCell()
        local vehicles = cell and cell:getVehicles()
        for _, vehicle in pairs(vehicles and vehicles:toArray() or {}) do
            local vehicleRadio = vehicle and vehicle:getPartById("Radio")
            -- Look for nearby vehicles that should be playing music
            if vehicleRadio and vehicleRadio:getModData().tcmusic then
                if vehicleRadio:getModData().tcmusic.mediaItem and 
                        vehicleRadio:getModData().tcmusic.isPlaying then
                    -- if found
                    vehicle:updateParts(); -- Update the parts, which calls Vehicle.Update.Radio on the server
                    -- print("updateParts")
                    if not localVehicleMusicTable[vehicle:getSqlId()] then
                        -- if the vehicle is not in the local table, the music is not playing. Start the music and add the vehicle to the table.
                        local id = vehicle:getEmitter():playSoundImpl(vehicleRadio:getModData().tcmusic.mediaItem, IsoObject.new())
                        local vol = vehicleRadio:getDeviceData():getDeviceVolume()
                        local vol3d = true
                        if vehicle == getPlayer():getVehicle() then -- If the current player sits in the "playing" vehicle, the volume is raised for them and the 3D effect is turned off
                            vol = vol * 5
                            vol3d = false
                        elseif vehicleRadio:getModData().tcmusic.windowsOpen then
                            -- Open/broken windows affect the music volume and the zombie attraction range
                            vol = vol * 3
                        end
                        localVehicleMusicTable[vehicle:getSqlId()] = {
                            obj = vehicle,
                            localmusicid = id,
                            volume = vol,
                        }
                        vehicle:getEmitter():setVolume(localVehicleMusicTable[vehicle:getSqlId()]["localmusicid"], vol / 5)
                        vehicle:getEmitter():set3D(localVehicleMusicTable[vehicle:getSqlId()]["localmusicid"], vol3d)
                    else
                        -- if the vehicle is in the local table, the music is playing
                        if localVehicleMusicTable[vehicle:getSqlId()]["obj"]:getEmitter() and 
                                localVehicleMusicTable[vehicle:getSqlId()]["obj"]:getEmitter():isPlaying(localVehicleMusicTable[vehicle:getSqlId()]["localmusicid"]) then
                            -- if the music is playing, keep controlling the volume and whether the 3D effect is on/off
                            local vol = vehicleRadio:getDeviceData():getDeviceVolume()
                            if vehicle == getPlayer():getVehicle() then
                                vol = vol * 5
                                vehicle:getEmitter():set3D(localVehicleMusicTable[vehicle:getSqlId()]["localmusicid"], false)
                            else
                                if vehicleRadio:getModData().tcmusic.windowsOpen then
                                    vol = vol * 3
                                end
                                vehicle:getEmitter():set3D(localVehicleMusicTable[vehicle:getSqlId()]["localmusicid"], true)
                            end
                            if localVehicleMusicTable[vehicle:getSqlId()]["volume"] ~= vol then
                                vehicle:getEmitter():setVolume(localVehicleMusicTable[vehicle:getSqlId()]["localmusicid"], vol / 5)
                                localVehicleMusicTable[vehicle:getSqlId()]["volume"] = vol
                            end
                        else
                        -- if the music stopped playing, notify the server and clear the local table
                            sendClientCommand(getPlayer(), 'truemusic', 'setMediaItemToVehiclePart', { vehicle = localVehicleMusicTable[vehicle:getSqlId()]["obj"]:getId(), mediaItem = localVehicleMusicTable[vehicle:getSqlId()]["obj"]:getPartById("Radio"):getModData().tcmusic.mediaItem, isPlaying = false })
                            localVehicleMusicTable[vehicle:getSqlId()] = nil
                        end
                    end
                else
                    if localVehicleMusicTable[vehicle:getSqlId()] then -- the vehicle should not be playing music, but it is in the local table
                        if localVehicleMusicTable[vehicle:getSqlId()]["obj"] and localVehicleMusicTable[vehicle:getSqlId()]["obj"]:getEmitter() then
                            localVehicleMusicTable[vehicle:getSqlId()]["obj"]:getEmitter():stopSound(localVehicleMusicTable[vehicle:getSqlId()]["localmusicid"])
                        end
                        localVehicleMusicTable[vehicle:getSqlId()] = nil
                    end
                end
            end
        end
        
        -- while there are vehicles in the local table, keep monitoring them
        for musicId, musicVehicleData in pairs(localVehicleMusicTable) do
            if not musicVehicleData["obj"] then
                localVehicleMusicTable[musicId] = nil
                -- continue
            else
                if musicVehicleData["obj"]:getPartById("Radio") and 
                        musicVehicleData["obj"]:getPartById("Radio"):getModData().tcmusic and 
                        musicVehicleData["obj"]:getPartById("Radio"):getModData().tcmusic.mediaItem then
                    
                    -- if the vehicle stopped playing music, notify the server
                    if musicVehicleData["obj"]:getEmitter() and not musicVehicleData["obj"]:getEmitter():isPlaying(musicVehicleData["localmusicid"]) then
                        -- print("VEHICLE STOP MUSIC")
                        -- The command below caused a bug: the music stopped for everyone when one of the players moved away
                        -- sendClientCommand(getPlayer(), 'truemusic', 'setMediaItemToVehiclePart', { vehicle = musicVehicleData["obj"]:getId(), mediaItem = musicVehicleData["obj"]:getPartById("Radio"):getModData().tcmusic.mediaItem, isPlaying = false })
                        localVehicleMusicTable[musicId] = nil
                    end
                    
                else
                    musicVehicleData["obj"]:getEmitter():stopSound(musicVehicleData["localmusicid"])
                    localVehicleMusicTable[musicId] = nil
                end
            end
        end

        local musicServerTable = ModData.getOrCreate("trueMusicData")
        if musicServerTable and musicServerTable["now_play"] then
            for musicId, musicServerData in pairs(musicServerTable["now_play"]) do
                -- print("IN MODDATA:" .. musicId)
                local strCoord = string.match(musicId, '%d*[-]%d*[-]%d*')

                -- Vehicle music is handled in the code above
                if musicId == "Vehicle" then

                -- Music from the world
                elseif strCoord then 
                    local musicData = localWoMusicTable[musicId] -- musicId = coordinates of the spot where the music player stands

                    -- if the player device is not in the local table, the music is not playing. Find the device, start the music and add it to the table.
                    if not (musicData and musicData["obj"]) then 
                        local i = string.find(strCoord, "-")
                        local x = tonumber(string.sub(strCoord, 1, i-1))
                        strCoord = string.sub(strCoord, i+1)
                        i = string.find(strCoord, "-")
                        local y = tonumber(string.sub(strCoord, 1, i-1))
                        local z = tonumber(string.sub(strCoord, i+1))
                        local playerObj = getPlayer()
                        
                        -- if the player is near the spot where the music is playing
                        if playerObj and (playerObj:getX() >= x - 60 and playerObj:getX() <= x + 60 and
                                playerObj:getY() >= y - 60 and playerObj:getY() <= y + 60) then 

                            local musicSquare = getSquare(x,y,z)
                            if musicSquare then
                                musicPlayerFound = false
                                for i=1,musicSquare:getObjects():size() do
                                    object2 = musicSquare:getObjects():get(i-1)
                                    if instanceof( object2, "IsoWaveSignal") then
                                        local sprite = object2:getSprite()
                                        if sprite ~= nil then
                                            local name_sprite = sprite:getName()
                                            if TCMusic.WorldMusicPlayer[name_sprite] then
                                                musicPlayerFound = true
                                                getSoundManager():StopMusic()
                                                localWoMusicTable[musicId] = {
                                                    obj = object2, 
                                                    volume = object2:getDeviceData():getDeviceVolume()
                                                }
                                                musicData = localWoMusicTable[musicId]
                                                
                                                 -- If the music is already playing, do not start it again (music for players with headphones is started elsewhere)
                                                if musicData["obj"]:getModData().tcmusic.mediaItem and musicData["obj"]:getDeviceData():getEmitter() and musicData["obj"]:getDeviceData():getEmitter():isPlaying(musicData["obj"]:getModData().tcmusic.mediaItem) then

                                                else
                                                    if musicData["obj"]:getDeviceData():getEmitter() then
                                                        musicData["obj"]:getDeviceData():getEmitter():stopAll()
                                                    end
                                                    local playerDistance = playerObj and math.sqrt((playerObj:getX() - x) ^ 2 + (playerObj:getY() - y) ^ 2) or 0
                                                    local attenuation = math.max(0.01, 1 - playerDistance / 50)
                                                    musicData["obj"]:getDeviceData():playSound(musicData["obj"]:getModData().tcmusic.mediaItem, musicData["volume"] * 0.4 * attenuation, false)
                                                end
                                                break
                                            end
                                        end
                                    end
                                end
                                -- handle the case where the boombox was destroyed
                                if not musicPlayerFound then
                                    -- print("musicPlayerFound not FOUND")
                                    ModData.getOrCreate("trueMusicData")["now_play"][musicId] = nil
                                    if isClient() then ModData.transmit("trueMusicData") end
                                end
                            end
                        end
                    end

                    -- if the player device is in the local table
                    if musicData and musicData["obj"] then 
                        if musicData["obj"]:getModData().tcmusic.isPlaying then
                            if musicData["obj"]:getDeviceData() and musicData["obj"]:getDeviceData():getEmitter() then

                                local mediaItem = musicData["obj"]:getModData().tcmusic.mediaItem
                                if not mediaItem then
                                    musicData["obj"]:getDeviceData():getEmitter():stopAll()
                                    musicData["obj"]:getModData().tcmusic.isPlaying = false
                                    musicData["obj"]:transmitModData()
                                    ModData.getOrCreate("trueMusicData")["now_play"][musicId] = nil
                                    localWoMusicTable[musicId] = nil
                                    if isClient() then ModData.transmit("trueMusicData") end

                                elseif not musicData["obj"]:getDeviceData():getEmitter():isPlaying(mediaItem) then
                                    local playerObj = getPlayer()
                                    local dx = playerObj and (playerObj:getX() - musicData["obj"]:getX())
                                    local dy = playerObj and (playerObj:getY() - musicData["obj"]:getY())
                                    if not playerObj or dx * dx + dy * dy > 2500 then
                                        -- A client's local emitter may stop outside the music range.
                                        -- Keep device state so playback can resume when the player returns.
                                        localWoMusicTable[musicId] = nil
                                    elseif ModData.getOrCreate("trueMusicData")["now_play"][musicId] and
                                            ModData.getOrCreate("trueMusicData")["now_play"][musicId].musicName ~= mediaItem then
                                        musicData["obj"]:getDeviceData():getEmitter():stopAll()
                                        musicData["obj"]:getDeviceData():playSound(mediaItem, musicData["obj"]:getDeviceData():getDeviceVolume() * 0.4, false)
                                        localWoMusicTable[musicId] = nil
                                    elseif TCMusic.isBoomboxDevice(musicData["obj"]) and musicData["obj"]:getModData().tcmusic.autoplay then
                                        local tcmusic = musicData["obj"]:getModData().tcmusic
                                        local nextSlot = TCMusic.getNextBoomboxMediaSlot(tcmusic, tcmusic.activeMediaSlot)
                                        if nextSlot then
                                            TCMusic.setBoomboxMediaSlot(tcmusic, nextSlot)
                                            musicData["obj"]:transmitModData()
                                            musicData["obj"]:getDeviceData():getEmitter():stopAll()
                                            musicData["obj"]:getDeviceData():playSound(tcmusic.mediaItem, musicData["obj"]:getDeviceData():getDeviceVolume() * 0.4, false)
                                            local nowPlaying = ModData.getOrCreate("trueMusicData")["now_play"][musicId]
                                            if nowPlaying then
                                                nowPlaying.musicName = tcmusic.mediaItem
                                                nowPlaying.timestamp = "update"
                                            end
                                            localWoMusicTable[musicId] = nil
                                            if isClient() then ModData.transmit("trueMusicData") end
                                        else
                                            musicData["obj"]:getDeviceData():getEmitter():stopAll()
                                            musicData["obj"]:getModData().tcmusic.isPlaying = false
                                            musicData["obj"]:transmitModData()
                                            ModData.getOrCreate("trueMusicData")["now_play"][musicId] = nil
                                            localWoMusicTable[musicId] = nil
                                            if isClient() then ModData.transmit("trueMusicData") end
                                        end
                                    else
                                        musicData["obj"]:getDeviceData():getEmitter():stopAll()
                                        musicData["obj"]:getModData().tcmusic.isPlaying = false
                                        musicData["obj"]:transmitModData()
                                        ModData.getOrCreate("trueMusicData")["now_play"][musicId] = nil
                                        localWoMusicTable[musicId] = nil
                                        if isClient() then ModData.transmit("trueMusicData") end
                                    end

                                -- if the music is playing, control the volume settings
                                else
                                    local playerObj = getPlayer()
                                    local dx = playerObj and (playerObj:getX() - musicData["obj"]:getX()) or 0
                                    local dy = playerObj and (playerObj:getY() - musicData["obj"]:getY()) or 0
                                    local attenuation = math.max(0.01, 1 - math.sqrt(dx * dx + dy * dy) / 50)
                                    local deviceVolume = musicData["obj"]:getDeviceData():getDeviceVolume()
                                    if musicData["volume"] ~= deviceVolume or musicData["attenuation"] ~= attenuation then
                                        musicData["obj"]:getDeviceData():getEmitter():setVolumeAll(musicData["obj"]:getDeviceData():getDeviceVolume() * 0.4 * attenuation)
                                        musicData["volume"] = deviceVolume
                                        musicData["attenuation"] = attenuation
                                    end
                                end
                            else
                                -- print("ERR")
                                localWoMusicTable[musicId] = nil
                            end
                        else
                            if musicData["obj"]:getDeviceData() and musicData["obj"]:getDeviceData():getEmitter() then
                                musicData["obj"]:getDeviceData():getEmitter():stopAll()
                            end
                            ModData.getOrCreate("trueMusicData")["now_play"][musicId] = nil
                            localWoMusicTable[musicId] = nil
                            if isClient() then ModData.transmit("trueMusicData") end
                        end
                    end

                -- Music "from pockets"
                else 
                    local player = nil
                    if isClient() then
                        player = getPlayerByOnlineID(musicId)
                    else
                        for playerNum = 0, getNumActivePlayers() - 1 do
                            local tempPlayerObj = getSpecificPlayer(playerNum)
                            if tempPlayerObj:getUsername() == musicId then player = tempPlayerObj end
                        end
                    end
                    if player and not player:isDead() then
                        local x = player:getX()
                        local y = player:getY()
                        local z = player:getZ()
                        local playerObj = getPlayer()
                        if playerObj then 
                            -- handle the local player who has the music playing in their hands
                            if playerObj == player then 
                                local musicData = localPlayerMusicTable[musicId]
                                local musicplayer = playerObj:getInventory():getItemById(musicServerData["itemid"])

                                -- if the player dropped the boombox, notify the server
                                if not musicplayer then
                                    playerObj:getEmitter():stopSound(playerObj:getModData().tcmusicid)
                                    ModData.getOrCreate("trueMusicData")["now_play"][musicId] = nil
                                    if isClient() then ModData.transmit("trueMusicData") end
                                -- if the music stopped playing, notify the server
                                elseif not musicplayer:getModData().tcmusic.mediaItem or
                                        not playerObj:getEmitter():isPlaying(playerObj:getModData().tcmusicid) or
                                        not musicplayer:getDeviceData() or
                                        not musicplayer:getDeviceData():getIsTurnedOn()then
                                    local tcmusic = musicplayer:getModData().tcmusic
                                    local nextSlot = TCMusic.isBoomboxDevice(musicplayer) and tcmusic.autoplay and
                                        TCMusic.getNextBoomboxMediaSlot(tcmusic, tcmusic.activeMediaSlot) or nil
                                    if nextSlot and musicplayer:getDeviceData() and musicplayer:getDeviceData():getIsTurnedOn() then
                                        TCMusic.setBoomboxMediaSlot(tcmusic, nextSlot)
                                        local id = playerObj:getEmitter():playSoundImpl(tcmusic.mediaItem, nil)
                                        playerObj:getModData().tcmusicid = id
                                        playerObj:getEmitter():setVolume(id, musicplayer:getDeviceData():getDeviceVolume() * 0.4)
                                        tcmusic.isPlaying = true
                                        musicServerData.musicName = tcmusic.mediaItem
                                        musicServerData.timestamp = "update"
                                        ModData.getOrCreate("trueMusicData")["now_play"][musicId] = musicServerData
                                        if isClient() then ModData.transmit("trueMusicData") end
                                    else
                                        playerObj:getEmitter():stopSound(playerObj:getModData().tcmusicid)
                                        if musicplayer:getModData().tcmusic then
                                            musicplayer:getModData().tcmusic.isPlaying = false
                                        end
                                        ModData.getOrCreate("trueMusicData")["now_play"][musicId] = nil
                                        if isClient() then ModData.transmit("trueMusicData") end
                                    end
                                end
                            
                            -- Check the other players, if they are within the current player's radius
                            elseif ((playerObj:getX() >= x - 60 and playerObj:getX() <= x + 60 and
                                    playerObj:getY() >= y - 60 and playerObj:getY() <= y + 60)) then
                                local musicData = localPlayerMusicTable[musicId]
                                local musicPlayer = player:getSecondaryHandItem()
                                -- TrueMusicBackpackBoombox: also accept the boombox on the bedroll slot.
                                -- Its remote device data may be stale while attached, so only the item id
                                -- is checked; the owner's client clears now_play when it stops or runs dry.
                                local onBedroll = false
                                if not (musicPlayer and musicPlayer:getID() == musicServerData["itemid"]) then
                                    local attached = TBB.getBedrollMusicPlayer(player, musicServerData["itemid"])
                                    if attached then
                                        musicPlayer = attached
                                        onBedroll = true
                                    end
                                end
                                -- /TrueMusicBackpackBoombox
                                if musicData and musicData["musicName"] ~= musicServerData["musicName"] then
                                    player:getEmitter():stopSound(musicData["localmusicid"])
                                    localPlayerMusicTable[musicId] = nil
                                    musicData = nil
                                end
                                -- if the player with the music is not in the local table
                                if not musicData then

                                    -- check that the device is still in the player's hands, start the music, add it to the local table
                                    if -- (player:getPrimaryHandItem() and (player:getPrimaryHandItem():getID() == musicServerData["itemid"])) or 
                                            (musicPlayer and (musicPlayer:getID() == musicServerData["itemid"])) and
                                            (onBedroll or -- TrueMusicBackpackBoombox
                                                (musicPlayer:getDeviceData() and (musicPlayer:getDeviceData():getPower() > 0))) then
                                        
                                        local id = player:getEmitter():playSoundImpl(musicServerData["musicName"], nil)
                                        -- print("MUSIC ID:")
                                        -- print(id)
                                        local koef = 0.4 -- factor for whether headphones are used
                                        if musicServerData["headphone"] then
                                            koef = 0.02
                                        end
                                        local distance = math.sqrt((playerObj:getX() - x) ^ 2 + (playerObj:getY() - y) ^ 2)
                                        local attenuation = math.max(0.01, 1 - distance / 50)
                                        localPlayerMusicTable[musicId] = {
                                            localmusicid = id,
                                            volume = musicServerData["volume"] * koef * attenuation,
                                            musicName = musicServerData["musicName"],
                                        }
                                        player:getEmitter():setVolume(localPlayerMusicTable[musicId]["localmusicid"], localPlayerMusicTable[musicId]["volume"])
                                    end
                                else

                                    -- if the player is in the local table and the music is still playing, control the volume
                                    if player:getEmitter():isPlaying(musicData["localmusicid"]) then
                                        if -- (player:getPrimaryHandItem() and (player:getPrimaryHandItem():getID() == musicServerData["itemid"])) or 
                                            (musicPlayer and (musicPlayer:getID() == musicServerData["itemid"]) and
                                                (onBedroll or -- TrueMusicBackpackBoombox
                                                    (musicPlayer:getDeviceData() and
                                                    musicPlayer:getDeviceData():getIsTurnedOn() and
                                                    (musicPlayer:getDeviceData():getPower() > 0)))) then
                                            local koef = 0.4  -- factor for whether headphones are used
                                            if musicServerData["headphone"] then
                                                koef = 0.02
                                            end
                                            local distance = math.sqrt((playerObj:getX() - x) ^ 2 + (playerObj:getY() - y) ^ 2)
                                            local attenuation = math.max(0.01, 1 - distance / 50)
                                            local volume = musicServerData["volume"] * koef * attenuation
                                            if musicData["volume"] ~= volume then
                                                player:getEmitter():setVolume(musicData["localmusicid"], volume)
                                                musicData["volume"] = volume
                                            end

                                        -- if the device is no longer in the player's hands, stop the music
                                        else
                                            player:getEmitter():stopSound(musicData["localmusicid"])
                                            localPlayerMusicTable[musicId] = nil
                                        end

                                    -- if the music ended, notify the server
                                    else
                                        localPlayerMusicTable[musicId] = nil
                                    end
                                end
                            end
                        end

                    -- if the player with the music left the game or died
                    else
                        if player and localPlayerMusicTable[musicId] then
                            player:getEmitter():stopSound(localPlayerMusicTable[musicId]["localmusicid"])
                        end
                        ModData.getOrCreate("trueMusicData")["now_play"][musicId] = nil
                        if isClient() then ModData.transmit("trueMusicData") end
                        localPlayerMusicTable[musicId] = nil
                    end
                end
            end
        end
        
        -- clear "phantoms" the server does not know about from the local tables
        for musicId, musicClientData in pairs(localWoMusicTable) do
            if not ModData.getOrCreate("trueMusicData")["now_play"][musicId] then
                -- print("Must be clear localWoMusicTable")
                if musicClientData["obj"] then
                    if musicClientData["obj"]:getDeviceData() and musicClientData["obj"]:getDeviceData():getEmitter() then
                        musicClientData["obj"]:getDeviceData():getEmitter():stopAll()
                    end
                    if musicClientData["obj"]:getModData() and musicClientData["obj"]:getModData().tcmusic then
                        musicClientData["obj"]:getModData().tcmusic.isPlaying = false
                        if string.match(musicId, '%d*[-]%d*[-]%d*') then
                            musicClientData["obj"]:transmitModData()
                        end
                    end
                end
                localWoMusicTable[musicId] = nil
            end
        end
        
        for musicId, musicClientData in pairs(localPlayerMusicTable) do
            if not ModData.getOrCreate("trueMusicData")["now_play"][musicId] then
                -- print("Must be clear localPlayerMusicTable")
                local player = nil
                if isClient() then
                    player = getPlayerByOnlineID(musicId)
                else
                    player = getPlayer()
                end
                if player then
                    player:getEmitter():stopSound(musicClientData["localmusicid"])
                    -- print("player stopSound")
                    -- print(musicClientData["localmusicid"])
                end
                localPlayerMusicTable[musicId] = nil
            end
        end
    end
end

-- TrueMusicBackpackBoombox: True Music's startTrueMusicTick (already registered on
-- OnCreatePlayer) looks the global up when it runs, so it now registers this version.
-- If the original is already registered (Lua reload in debug), make sure it does not run too.
if originalTick and originalTick ~= OnRenderTickClientCheckMusic then
    Events.OnTick.Remove(originalTick)
    if getPlayer() then -- player already created: OnCreatePlayer will not register ours
        Events.OnTick.Remove(OnRenderTickClientCheckMusic)
        Events.OnTick.Add(OnRenderTickClientCheckMusic)
    end
end

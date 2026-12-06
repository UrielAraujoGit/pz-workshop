-- TrueMusicFixKeepYourTapes_Server.lua
-- Stores the cassette snapshot in the vehicle radio item's modData (server side).

if isClient() then return end
require "TrueMusicFixKeepYourTapes_Shared"

local MAX_DISTANCE = 6   -- tiles; prevents a client from modifying radios of distant vehicles

local Commands = {}

function Commands.setVehicleSnapshot(player, args)
    local vehicle = args.vehicle and getVehicleById(args.vehicle)
    if not vehicle then return end

    if player and player:getVehicle() ~= vehicle then
        local dx, dy = player:getX() - vehicle:getX(), player:getY() - vehicle:getY()
        if dx * dx + dy * dy > MAX_DISTANCE * MAX_DISTANCE then return end
    end

    local part  = vehicle:getPartById("Radio")
    local radio = part and part:getInventoryItem()
    if not radio then return end

    local snap = args.snapshot
    if snap ~= nil and type(snap) ~= "table" then return end

    radio:getModData()[TMFixKeepYourTapes.VEHICLE_KEY] = snap and TMFixKeepYourTapes.copyValue(snap, 0) or nil

    if isServer() and vehicle.transmitPartItem then
        vehicle:transmitPartItem(part)   -- replicates the part item (and its modData) to clients
    end
end

local function onClientCommand(module, command, player, args)
    if module ~= TMFixKeepYourTapes.MODULE then return end
    local fn = Commands[command]
    if fn then fn(player, args or {}) end
end

Events.OnClientCommand.Add(onClientCommand)

local MAX_LOG_LENGTH = 500   -- cap message size so a client can't flood the server log

function Commands.log(player, args)
    local msg = tostring(args.msg or "")
    if #msg > MAX_LOG_LENGTH then
        msg = msg:sub(1, MAX_LOG_LENGTH) .. "..."
    end
    local who = player and player:getUsername() or "?"
    print("[Keep Your Tapes][client:" .. who .. "] " .. msg)
end
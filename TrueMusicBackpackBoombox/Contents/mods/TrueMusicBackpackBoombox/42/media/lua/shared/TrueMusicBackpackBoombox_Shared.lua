-- TrueMusicBackpackBoombox_Shared.lua
-- Lets True Music's boombox (Tsarcraft.TCBoombox) be attached to a backpack's bedroll slot.
--
-- Vanilla bedroll slots (ISHotbarAttachDefinition.lua: BedrollBottom, BedrollBottomBig,
-- BedrollBottomALICE) accept items with AttachmentType = Bedroll. Every vanilla bag with
-- AttachmentsProvided = BedrollBottom* therefore accepts the boombox, with no hotbar changes.
--
-- The item script is patched with DoParam instead of being redeclared, so True Music's own
-- values (and future updates to them) are kept.

TrueMusicBackpackBoombox = TrueMusicBackpackBoombox or {}
local TBB = TrueMusicBackpackBoombox

TBB.ITEM = "Tsarcraft.TCBoombox"
-- model with bedroll_bottom* placement blocks: scripts/TrueMusicBackpackBoombox_models.txt
TBB.STATIC_MODEL = "TrueMusicBackpackBoombox.TCBoombox_Attached"
-- inventory and hotbar icon: the game prefixes "Item_", so this loads
-- media/textures/Item_TCBoomboxBackpack_icon.png
TBB.ICON = "TCBoomboxBackpack_icon"

-- AttachedLocations.lua (group "Human") names used by the three bedroll slots
TBB.BEDROLL_LOCATIONS = { "Bedroll Bottom", "Bedroll Bottom Big", "Bedroll Bottom ALICE" }

--- The item with this id when it is attached to one of the bedroll locations, else nil.
function TBB.getBedrollMusicPlayer(character, itemId)
    if not (character and itemId) then return nil end
    for _, location in ipairs(TBB.BEDROLL_LOCATIONS) do
        local item = character:getAttachedItem(location)
        if item and item:getID() == itemId then
            return item
        end
    end
    return nil
end

function TBB.patchItemScript()
    local script = ScriptManager.instance:getItem(TBB.ITEM)
    if not script then
        print("[TrueMusicBackpackBoombox] " .. TBB.ITEM .. " not found, is True Music enabled?")
        return
    end
    script:DoParam("AttachmentType = Bedroll")
    script:DoParam("StaticModel = " .. TBB.STATIC_MODEL)
    script:DoParam("Icon = " .. TBB.ICON)
end

-- Scripts can be (re)loaded after Lua; patch again once the world's scripts are in place.
-- DoParam just sets the value, so running it more than once is harmless.
TBB.patchItemScript()
Events.OnGameBoot.Add(TBB.patchItemScript)
Events.OnInitGlobalModData.Add(TBB.patchItemScript)

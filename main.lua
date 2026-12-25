local MOD_NAME = "Uncapped Pickups"
local DEEP_POCKETS = CollectibleType.COLLECTIBLE_DEEP_POCKETS
local MAX_COUNT = 999999999
local SAVE_INTERVAL_FRAMES = 5

local mod = RegisterMod(MOD_NAME, 1)

local state = { coins = 0, bombs = 0, keys = 0 }
mod.state = state

local shadow = { coins = 0, bombs = 0, keys = 0 }
local pending = { card = nil, swap = false }

local ready = false
local dirty = false
local lastSavedFrame = -SAVE_INTERVAL_FRAMES
local shopItemSeen = false
local shopMaxPrice = 0
local displayShopMode = false
local displayShopCap = 20
local displayWideHud = false

local digitSprite = Sprite()
digitSprite:Load("gfx/ui/hudpickupnumbers.anm2", true)

local function clampCount(value)
    value = math.floor(value)
    if value < 0 then
        return 0
    end
    if value > MAX_COUNT then
        return MAX_COUNT
    end
    return value
end

local function countString(value)
    return tostring(math.floor(value))
end

local function prefixNative(kind, value, wideHud)
    local s = countString(value)
    if #s <= 2 then
        return value
    end
    if kind == "coins" then
        local prefixLength = wideHud and 2 or 1
        return tonumber(string.sub(s, 1, prefixLength))
    end
    return tonumber(string.sub(s, 1, 1))
end

local function desiredNative(kind, value, shopMode, wideHud, shopCap)
    if kind == "coins" and shopMode then
        return math.min(value, shopCap)
    end
    return prefixNative(kind, value, wideHud)
end

local function overlaySpec(kind, value, shopMode, wideHud, shopCap)
    local s = countString(value)
    if kind == "coins" and shopMode then
        if value > shopCap then
            return "+" .. (value - shopCap), 3
        end
        return nil
    end
    if kind == "coins" then
        if #s <= 2 then
            return nil
        end
        local prefixLength = wideHud and 2 or 1
        return string.sub(s, prefixLength + 1), prefixLength + 1
    end
    if #s <= 2 then
        return nil
    end
    return string.sub(s, 2), 2
end

local function serialize()
    return countString(state.coins) .. "#" .. countString(state.bombs) .. "#" .. countString(state.keys)
end

local function loadSaved()
    local data = Isaac.LoadModData(mod)
    if type(data) ~= "string" then
        return false
    end
    local coins, bombs, keys = string.match(data, "^(%d+)#(%d+)#(%d+)$")
    if not coins then
        return false
    end
    state.coins = clampCount(tonumber(coins))
    state.bombs = clampCount(tonumber(bombs))
    state.keys = clampCount(tonumber(keys))
    return true
end

local function saveNow()
    if not ready then
        return
    end
    Isaac.SaveModData(mod, serialize())
    dirty = false
    lastSavedFrame = Game():GetFrameCount()
end

local function maybeSave()
    if not dirty then
        return
    end
    local frame = Game():GetFrameCount()
    if frame < lastSavedFrame or frame - lastSavedFrame >= SAVE_INTERVAL_FRAMES then
        saveNow()
    end
end

local function resetFromPlayer(player)
    state.coins = clampCount(player:GetNumCoins())
    state.bombs = clampCount(player:GetNumBombs())
    state.keys = clampCount(player:GetNumKeys())
end

local function initialize(player)
    local game = Game()
    local newRun = game:GetFrameCount() < 3 and game:GetVictoryLap() < 1
    if newRun or not loadSaved() then
        resetFromPlayer(player)
    end
    shadow.coins = player:GetNumCoins()
    shadow.bombs = player:GetNumBombs()
    shadow.keys = player:GetNumKeys()
    pending.card = nil
    pending.swap = false
    ready = true
    dirty = true
end

local function hasExitTrapdoor(room)
    if not room or not room:IsClear() then
        return false
    end
    if room:GetType() == RoomType.ROOM_GREED_EXIT then
        return false
    end
    for index = 1, room:GetGridSize() do
        local gridEntity = room:GetGridEntity(index)
        if gridEntity and gridEntity.Desc and gridEntity.Desc.Type == GridEntityType.GRID_TRAPDOOR then
            return true
        end
    end
    return false
end

local function absorbNativeChange(kind, current)
    local before = shadow[kind]
    if current ~= before then
        state[kind] = clampCount(state[kind] + (current - before))
        dirty = true
    end
    shadow[kind] = current
end

local function applyNative(player, kind, target)
    if kind == "coins" then
        local current = player:GetNumCoins()
        if current ~= target then
            player:AddCoins(target - current)
        end
    elseif kind == "bombs" then
        local current = player:GetNumBombs()
        if current ~= target then
            player:AddBombs(target - current)
        end
    else
        local current = player:GetNumKeys()
        if current ~= target then
            player:AddKeys(target - current)
        end
    end
    shadow[kind] = target
end

function mod:PostPlayerInit(player)
    if player.ControllerIndex and player.ControllerIndex ~= 0 then
        return
    end
    initialize(player)
end

function mod:PostUpdate()
    local player = Isaac.GetPlayer(0)
    if not player then
        return
    end
    if not ready then
        initialize(player)
    end

    local game = Game()
    local room = game:GetRoom()
    local shopMode = shopItemSeen
    if room then
        local roomType = room:GetType()
        if roomType == RoomType.ROOM_SHOP or roomType == RoomType.ROOM_BLACK_MARKET then
            shopMode = true
        end
    end
    local atExit = false
    if not shopMode and not game:IsGreedMode() then
        local stage = game:GetLevel():GetStage()
        if stage > 0 and stage < 8 then
            atExit = hasExitTrapdoor(room)
        end
    end
    displayShopMode = (shopMode or atExit) and state.coins > 99
    displayShopCap = 20
    if shopMode then
        displayShopCap = math.max(20, math.min(99, shopMaxPrice))
    end
    displayWideHud = player:HasCollectible(DEEP_POCKETS)

    local counts = { coins = player:GetNumCoins(), bombs = player:GetNumBombs(), keys = player:GetNumKeys() }
    if pending.card then
        local kind = pending.card
        pending.card = nil
        for _, other in ipairs({ "coins", "bombs", "keys" }) do
            if other ~= kind then
                absorbNativeChange(other, counts[other])
            end
        end
        state[kind] = clampCount(state[kind] * 2)
        shadow[kind] = counts[kind]
        dirty = true
    elseif pending.swap then
        pending.swap = false
        absorbNativeChange("coins", counts.coins)
        state.bombs, state.keys = state.keys, state.bombs
        shadow.bombs, shadow.keys = counts.bombs, counts.keys
        dirty = true
    else
        absorbNativeChange("coins", counts.coins)
        absorbNativeChange("bombs", counts.bombs)
        absorbNativeChange("keys", counts.keys)
    end

    applyNative(player, "coins", desiredNative("coins", state.coins, displayShopMode, displayWideHud, displayShopCap))
    applyNative(player, "bombs", desiredNative("bombs", state.bombs, false, false, 99))
    applyNative(player, "keys", desiredNative("keys", state.keys, false, false, 99))

    maybeSave()
end


local function pickupValue(pickup, kind)
    if kind == "coins" then
        return pickup:GetCoinValue()
    end
    if kind == "bombs" then
        if pickup.SubType == BombSubType.BOMB_NORMAL then
            return 1
        elseif pickup.SubType == BombSubType.BOMB_DOUBLEPACK then
            return 2
        end
        return 0
    end
    if pickup.SubType == KeySubType.KEY_NORMAL then
        return 1
    elseif pickup.SubType == KeySubType.KEY_DOUBLEPACK then
        return 2
    end
    return 0
end

function mod:PrePickupCollision(pickup, collider)
    if not ready or not pickup or not collider or collider.Type ~= EntityType.ENTITY_PLAYER then
        return nil
    end
    local kind
    if pickup.Variant == PickupVariant.PICKUP_COIN then
        kind = "coins"
    elseif pickup.Variant == PickupVariant.PICKUP_BOMB then
        kind = "bombs"
    elseif pickup.Variant == PickupVariant.PICKUP_KEY then
        kind = "keys"
    else
        return nil
    end
    if state[kind] < 99 then
        return nil
    end
    local player = Isaac.GetPlayer(0)
    if not player then
        return nil
    end
    local nativeCount
    if kind == "coins" then
        if player:HasCollectible(DEEP_POCKETS) then
            return nil
        end
        nativeCount = player:GetNumCoins()
    elseif kind == "bombs" then
        nativeCount = player:GetNumBombs()
    else
        nativeCount = player:GetNumKeys()
    end
    if nativeCount ~= 99 then
        return nil
    end
    local value = pickupValue(pickup, kind)
    if value <= 0 or value > nativeCount then
        return nil
    end
    if kind == "coins" then
        player:AddCoins(-value)
    elseif kind == "bombs" then
        player:AddBombs(-value)
    else
        player:AddKeys(-value)
    end
    shadow[kind] = nativeCount
    state[kind] = clampCount(state[kind] + value)
    dirty = true
    return nil
end

function mod:OnNewRoom()
    shopItemSeen = false
    shopMaxPrice = 0
end

function mod:OnPickupUpdate(pickup)
    if pickup:IsShopItem() and pickup.Price >= 0 then
        shopItemSeen = true
        if pickup.Price > shopMaxPrice then
            shopMaxPrice = pickup.Price
        end
    end
end

function mod:OnUseCard(cardId)
    if not ready then
        return
    end
    local kind
    if cardId == Card.CARD_CLUBS_2 then
        kind = "bombs"
    elseif cardId == Card.CARD_DIAMONDS_2 then
        kind = "coins"
    elseif cardId == Card.CARD_SPADES_2 then
        kind = "keys"
    end
    if kind and state[kind] > 4 and not pending.card then
        pending.card = kind
    end
end

function mod:OnUsePill(pillEffect)
    if not ready or pillEffect ~= PillEffect.PILLEFFECT_BOMBS_ARE_KEYS then
        return
    end
    pending.swap = true
end

function mod:PreGameExit(shouldSave)
    if shouldSave ~= false then
        saveNow()
    end
end

local function drawDigits(text, startSlot, baseX, y)
    local x = baseX + (startSlot - 2) * 6
    for index = 1, #text do
        local character = string.sub(text, index, index)
        digitSprite:Play(character, true)
        digitSprite:SetOverlayRenderPriority(true)
        digitSprite:Render(Vector(x, y), Vector(0, 0), Vector(0, 0))
        x = x + 6
    end
end

local function drawOverlay(kind, value, y, baseX, wideHud)
    local text, startSlot = overlaySpec(kind, value, kind == "coins" and displayShopMode or false, wideHud, displayShopCap)
    if text then
        drawDigits(text, startSlot, baseX, y)
    end
end

function mod:PostRender()
    if not ready then
        return
    end
    local game = Game()
    if game:IsPaused() or game:GetSeeds():HasSeedEffect(SeedEffect.SEED_NO_HUD) then
        return
    end
    local hudOffset = math.floor(0.02 + Options.HUDOffset * 10)
    local baseX = 31 + hudOffset * 2
    local baseY = (REPENTANCE_PLUS and 43 or 41) + hudOffset * 1.2
    drawOverlay("coins", state.coins, baseY, baseX, displayWideHud)
    drawOverlay("bombs", state.bombs, baseY + 12, baseX, false)
    drawOverlay("keys", state.keys, baseY + 24, baseX, false)
end

mod:AddCallback(ModCallbacks.MC_POST_PLAYER_INIT, mod.PostPlayerInit)
mod:AddCallback(ModCallbacks.MC_POST_UPDATE, mod.PostUpdate)
mod:AddCallback(ModCallbacks.MC_POST_RENDER, mod.PostRender)
mod:AddCallback(ModCallbacks.MC_POST_NEW_ROOM, mod.OnNewRoom)
mod:AddCallback(ModCallbacks.MC_POST_PICKUP_UPDATE, mod.OnPickupUpdate)
mod:AddCallback(ModCallbacks.MC_USE_CARD, mod.OnUseCard)
mod:AddCallback(ModCallbacks.MC_USE_PILL, mod.OnUsePill)
mod:AddCallback(ModCallbacks.MC_PRE_GAME_EXIT, mod.PreGameExit)
mod:AddCallback(ModCallbacks.MC_PRE_PICKUP_COLLISION, mod.PrePickupCollision)

return mod

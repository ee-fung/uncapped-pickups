local pass, fail = 0, 0
local function ok(condition, name, detail)
    if condition then
        pass = pass + 1
    else
        fail = fail + 1
        print("FAIL: " .. name .. (detail and (" (" .. tostring(detail) .. ")") or ""))
    end
end

local function newHarness(savedData, frame)
    local h = { savedData = savedData or "", frame = frame or 0, callbacks = {}, renderLog = {} }

    local player = { Type = 1, coins = 0, bombs = 0, keys = 0, deepPockets = false, ControllerIndex = 0 }
    local function clamp(v, lo, hi)
        return math.max(lo, math.min(hi, v))
    end
    function player:GetNumCoins() return self.coins end
    function player:GetNumBombs() return self.bombs end
    function player:GetNumKeys() return self.keys end
    function player:AddCoins(n)
        local cap = self.deepPockets and 999 or 99
        self.coins = clamp(self.coins + n, 0, cap)
    end
    function player:AddBombs(n) self.bombs = clamp(self.bombs + n, 0, 99) end
    function player:AddKeys(n) self.keys = clamp(self.keys + n, 0, 99) end
    function player:HasCollectible(id)
        if id == 416 then return self.deepPockets end
        return false
    end

    local room = { grid = {} }
    function room:GetType() return h.roomType or 1 end
    function room:GetGridSize() return #self.grid end
    function room:GetGridEntity(i) return self.grid[i] end
    function room:IsClear() return true end

    local game = {
        room = room,
        seeds = { HasSeedEffect = function(_, effect) return h.noHud and effect == 10 end },
        level = { GetStage = function() return h.stage or 1 end },
    }
    function game:GetFrameCount() return h.frame end
    function game:GetVictoryLap() return 0 end
    function game:GetRoom() return self.room end
    function game:GetSeeds() return self.seeds end
    function game:IsGreedMode() return h.greed or false end
    function game:GetLevel() return self.level end
    function game:IsPaused() return h.paused or false end

    local spriteMethods = {}
    function spriteMethods:Load() end
    function spriteMethods:Play(anim) self.anim = anim end
    function spriteMethods:SetOverlayRenderPriority() end
    function spriteMethods:Render(pos)
        table.insert(h.renderLog, { frame = self.anim, x = pos.X, y = pos.Y })
    end

    _G.ModCallbacks = {
        MC_POST_UPDATE = 1, MC_POST_RENDER = 2, MC_USE_CARD = 5,
        MC_POST_PLAYER_INIT = 9, MC_USE_PILL = 10, MC_PRE_GAME_EXIT = 17,
        MC_POST_NEW_ROOM = 19, MC_POST_PICKUP_UPDATE = 35,
        MC_PRE_PICKUP_COLLISION = 38,
    }
    _G.CollectibleType = { COLLECTIBLE_DEEP_POCKETS = 416, COLLECTIBLE_GREEDS_GULLET = 501 }
    _G.RoomType = { ROOM_SHOP = 2, ROOM_BLACK_MARKET = 22, ROOM_GREED_EXIT = 23 }
    _G.GridEntityType = { GRID_TRAPDOOR = 17 }
    _G.SeedEffect = { SEED_NO_HUD = 10 }
    _G.Card = { CARD_CLUBS_2 = 23, CARD_DIAMONDS_2 = 24, CARD_SPADES_2 = 25 }
    _G.PillEffect = { PILLEFFECT_BOMBS_ARE_KEYS = 3 }
    _G.EntityType = { ENTITY_PLAYER = 1 }
    _G.PickupVariant = { PICKUP_COIN = 20, PICKUP_KEY = 30, PICKUP_BOMB = 40 }
    _G.BombSubType = { BOMB_NORMAL = 1, BOMB_DOUBLEPACK = 2 }
    _G.KeySubType = { KEY_NORMAL = 1, KEY_DOUBLEPACK = 3 }
    _G.REPENTANCE = true
    _G.REPENTANCE_PLUS = true
    _G.Options = { HUDOffset = 0 }
    _G.Vector = function(x, y) return { X = x, Y = y } end
    _G.Sprite = function()
        return setmetatable({}, { __index = spriteMethods })
    end
    _G.Isaac = {
        GetPlayer = function(i) if i == 0 then return player end end,
        LoadModData = function() return h.savedData end,
        SaveModData = function(_, data) h.savedData = data end,
    }
    _G.Game = function() return game end
    _G.RegisterMod = function()
        local mod = {}
        function mod:AddCallback(id, fn) h.callbacks[id] = fn end
        return mod
    end

    local mod = dofile("main.lua")
    h.mod, h.player, h.room, h.game = mod, player, room, game
    function h:invoke(id, ...)
        local fn = self.callbacks[id]
        assert(fn, "missing callback " .. tostring(id))
        return fn(self.mod, ...)
    end
    function h:init()
        self:invoke(_G.ModCallbacks.MC_POST_PLAYER_INIT, self.player)
    end
    function h:tick()
        self.frame = self.frame + 1
        self:invoke(_G.ModCallbacks.MC_POST_UPDATE)
    end
    function h:render()
        self.renderLog = {}
        self:invoke(_G.ModCallbacks.MC_POST_RENDER)
        return self.renderLog
    end
    function h:pickup(kind, value, subtype)
        local variant = _G.PickupVariant.PICKUP_COIN
        if kind == "bombs" then
            variant = _G.PickupVariant.PICKUP_BOMB
        elseif kind == "keys" then
            variant = _G.PickupVariant.PICKUP_KEY
        end
        local pickup = {
            Variant = variant,
            SubType = subtype or 1,
            GetCoinValue = function() return value or 1 end,
        }
        local collide = self.callbacks[_G.ModCallbacks.MC_PRE_PICKUP_COLLISION]
        if collide then
            collide(self.mod, pickup, self.player)
        end
        local amount = value or 1
        if kind == "coins" then
            self.player:AddCoins(amount)
        elseif kind == "bombs" then
            self.player:AddBombs(amount)
        else
            self.player:AddKeys(amount)
        end
        self:tick()
    end
    function h:addPickups(coins, bombs, keys)
        for _ = 1, coins do self:pickup("coins", 1) end
        for _ = 1, bombs do self:pickup("bombs", 1) end
        for _ = 1, keys do self:pickup("keys", 1) end
    end
    return h
end

-- Values below 100 keep native behavior and are tracked by frame delta.
do
    local h = newHarness()
    h.player.coins, h.player.bombs, h.player.keys = 5, 2, 1
    h.frame = 10
    h:init()
    h:tick()
    ok(h.mod.state.coins == 5 and h.mod.state.bombs == 2 and h.mod.state.keys == 1, "new run reads native counts")
    ok(h.player.coins == 5 and h.player.bombs == 2 and h.player.keys == 1, "small counts stay native")

    h:pickup("coins", 5)
    ok(h.mod.state.coins == 10, "pickup crossing 9 is counted", h.mod.state.coins)
    ok(h.player.coins == 10, "counts under 100 stay fully native")
    ok(#h:render() == 0, "no overlay needed under 100")
end

-- Crossing 99 through pickup collision preserves all values.
do
    local h = newHarness()
    h.frame = 10
    h:init()
    for _ = 1, 99 do h:pickup("coins", 1) end
    ok(h.mod.state.coins == 99 and h.player.coins == 99, "reaches native 99 cap")
    h:pickup("coins", 10)
    ok(h.mod.state.coins == 109, "dime at 99 is not clamped", h.mod.state.coins)
    ok(h.player.coins == 1, "109 coins uses one-digit HUD prefix", h.player.coins)
    local frames = {}
    for _, item in ipairs(h:render()) do
        if item.y < 55 then frames[#frames + 1] = item.frame end
    end
    ok(table.concat(frames) == "09", "HUD overlay draws 09 after native 1", table.concat(frames))
    h:pickup("coins", 1)
    ok(h.mod.state.coins == 110, "pickup after prefix is counted", h.mod.state.coins)
end

-- Bombs and keys cross 99 through the same collision path.
do
    local h = newHarness()
    h.frame = 10
    h:init()
    for _ = 1, 99 do h:pickup("bombs", 1) end
    h:pickup("bombs", 2, _G.BombSubType.BOMB_DOUBLEPACK)
    ok(h.mod.state.bombs == 101 and h.player.bombs == 1, "double bomb pack at 99 crosses cap", h.mod.state.bombs)
    for _ = 1, 99 do h:pickup("keys", 1) end
    h:pickup("keys", 2, _G.KeySubType.KEY_DOUBLEPACK)
    ok(h.mod.state.keys == 101 and h.player.keys == 1, "double key pack at 99 crosses cap", h.mod.state.keys)
end

-- Deep Pockets only changes HUD layout, not a 999 cap.
do
    local h = newHarness()
    h.player.deepPockets = true
    h.frame = 10
    h:init()
    for _ = 1, 1005 do h:pickup("coins", 1) end
    ok(h.mod.state.coins == 1005, "Deep Pockets does not cap coins at 999", h.mod.state.coins)
    ok(h.player.coins == 10, "Deep Pockets wide HUD uses two-digit prefix", h.player.coins)
    local frames = {}
    for _, item in ipairs(h:render()) do
        if item.y < 55 then frames[#frames + 1] = item.frame end
    end
    ok(table.concat(frames) == "05", "wide HUD overlay starts after two digits", table.concat(frames))
end

-- Shop mode exposes enough native coins for purchases.
do
    local h = newHarness()
    h.frame = 10
    h:init()
    h:addPickups(150, 0, 0)
    ok(h.player.coins == 1, "seeded 150 coins uses prefix")
    h.roomType = 2
    h:tick()
    ok(h.player.coins == 20, "shop keeps native coins at default 20", h.player.coins)
    local frames = {}
    for _, item in ipairs(h:render()) do
        if item.y < 55 then frames[#frames + 1] = item.frame end
    end
    ok(table.concat(frames) == "+130", "shop overlay shows remaining coins", table.concat(frames))
    h.player:AddCoins(-15)
    h:tick()
    ok(h.mod.state.coins == 135, "shop spending subtracts from true total", h.mod.state.coins)
    ok(h.player.coins == 20, "shop refills native coins after spending", h.player.coins)
    local expensive = { IsShopItem = function() return true end, Price = 99 }
    h:invoke(_G.ModCallbacks.MC_POST_PICKUP_UPDATE, expensive)
    h:tick()
    ok(h.player.coins == 99, "expensive shop item raises shop cap to 99", h.player.coins)
    h.roomType = 1
    h:invoke(_G.ModCallbacks.MC_POST_NEW_ROOM)
    h:tick()
    ok(h.player.coins == 1, "leaving shop restores HUD prefix", h.player.coins)
end

-- 2 of Diamonds and 2 of Clubs: callback can run before or after native doubling.
do
    local h = newHarness()
    h.frame = 10
    h:init()
    h:addPickups(60, 0, 0)
    h.player:AddCoins(h.player:GetNumCoins()) -- vanilla doubles native 60 -> 99
    h:invoke(_G.ModCallbacks.MC_USE_CARD, 24)
    h:tick()
    ok(h.mod.state.coins == 120, "2 of Diamonds doubles true coins once", h.mod.state.coins)
    ok(h.player.coins == 1, "2 of Diamonds restores prefix display", h.player.coins)
end

do
    local h = newHarness()
    h.frame = 10
    h:init()
    h:addPickups(0, 50, 0)
    h:invoke(_G.ModCallbacks.MC_USE_CARD, 23)
    h.player:AddBombs(h.player:GetNumBombs()) -- vanilla doubles native 50 -> 99
    h:tick()
    ok(h.mod.state.bombs == 100, "2 of Clubs doubles true bombs once", h.mod.state.bombs)
    ok(h.player.bombs == 1, "2 of Clubs restores prefix display", h.player.bombs)
end

-- Bombs are Keys pill swaps true counts and absorbs native swap.
do
    local h = newHarness()
    h.frame = 10
    h:init()
    h:addPickups(0, 30, 40)
    h.player.bombs, h.player.keys = h.player.keys, h.player.bombs
    h:invoke(_G.ModCallbacks.MC_USE_PILL, 3)
    h:tick()
    ok(h.mod.state.bombs == 40 and h.mod.state.keys == 30, "Bombs are Keys swaps true totals")
    ok(h.player.bombs == 40 and h.player.keys == 30, "Bombs are Keys keeps native display in sync")
end

-- Save and continue restores totals beyond native display.
do
    local h = newHarness()
    h.frame = 10
    h:init()
    h.mod.state.coins, h.mod.state.bombs, h.mod.state.keys = 1234, 567, 120
    h:invoke(_G.ModCallbacks.MC_PRE_GAME_EXIT, true)
    ok(h.savedData == "1234#567#120", "saves true counts with # separators", h.savedData)

    local h2 = newHarness(h.savedData, 50)
    h2.player.coins, h2.player.bombs, h2.player.keys = 1, 5, 8
    h2.frame = 50
    h2:init()
    ok(h2.mod.state.coins == 1234 and h2.mod.state.bombs == 567 and h2.mod.state.keys == 120, "continue loads saved totals")
    h2:tick()
    ok(h2.player.coins == 1 and h2.player.bombs == 5 and h2.player.keys == 1, "continue displays saved totals")
end

-- Exit trapdoor exposes enough native coins for arcade spawn.
do
    local h = newHarness()
    h.frame = 10
    h:init()
    h:addPickups(124, 0, 0)
    ok(h.player.coins == 1, "seeded 124 coins uses prefix")
    h.room.grid = { { Desc = { Type = 17 } } }
    h:tick()
    ok(h.player.coins == 20, "exit trapdoor exposes native coins", h.player.coins)
    local frames = {}
    for _, item in ipairs(h:render()) do
        if item.y < 55 then frames[#frames + 1] = item.frame end
    end
    ok(table.concat(frames) == "+104", "exit trapdoor overlay shows remainder", table.concat(frames))
end

-- No HUD seed hides the overlay.
do
    local h = newHarness()
    h.frame = 10
    h:init()
    h:addPickups(123, 0, 0)
    h.noHud = true
    ok(#h:render() == 0, "SEED_NO_HUD suppresses overlay")
end


-- Callback order independence for cards and the bombs/keys pill.
do
    local h = newHarness(); h.frame = 10; h:init(); h:addPickups(60, 0, 0)
    h:invoke(_G.ModCallbacks.MC_USE_CARD, 24)
    h.player:AddCoins(h.player:GetNumCoins())
    h:tick()
    ok(h.mod.state.coins == 120, "2 of Diamonds doubles once when callback runs first", h.mod.state.coins)
end
do
    local h = newHarness(); h.frame = 10; h:init(); h:addPickups(60, 0, 0)
    h.player:AddCoins(h.player:GetNumCoins())
    h:invoke(_G.ModCallbacks.MC_USE_CARD, 24)
    h:tick()
    ok(h.mod.state.coins == 120, "2 of Diamonds doubles once when native runs first", h.mod.state.coins)
end
do
    local h = newHarness(); h.frame = 10; h:init(); h:addPickups(0, 30, 40)
    h:invoke(_G.ModCallbacks.MC_USE_PILL, 3)
    h.player.bombs, h.player.keys = h.player.keys, h.player.bombs
    h:tick()
    ok(h.mod.state.bombs == 40 and h.mod.state.keys == 30, "Bombs are Keys swaps once when callback runs first")
end
do
    local h = newHarness(); h.frame = 10; h:init(); h:addPickups(0, 30, 40)
    h.player.bombs, h.player.keys = h.player.keys, h.player.bombs
    h:invoke(_G.ModCallbacks.MC_USE_PILL, 3)
    h:tick()
    ok(h.mod.state.bombs == 40 and h.mod.state.keys == 30, "Bombs are Keys swaps once when native runs first")
end
do
    local h = newHarness(); h.frame = 10; h:init(); h:addPickups(150, 0, 0); h:tick()
    h.paused = true
    ok(#h:render() == 0, "pause menu suppresses HUD overlay")
end


-- Pre-empted pickup that never lands cancels out on the next tick.
do
    local h = newHarness(); h.frame = 10; h:init()
    for _ = 1, 99 do h:pickup("coins", 1) end
    local collide = h.callbacks[_G.ModCallbacks.MC_PRE_PICKUP_COLLISION]
    collide(h.mod, { Variant = 20, SubType = 1, GetCoinValue = function() return 10 end }, h.player)
    h:tick()
    ok(h.mod.state.coins == 99 and h.player.coins == 99, "blocked pickup leaves counts unchanged")
end


-- A card in one pickup kind does not hide native changes in another kind.
do
    local h = newHarness(); h.frame = 10; h:init(); h:addPickups(60, 0, 0)
    h:invoke(_G.ModCallbacks.MC_USE_CARD, 24)
    h.player:AddCoins(h.player:GetNumCoins())
    h.player:AddKeys(3)
    h:tick()
    ok(h.mod.state.coins == 120 and h.mod.state.keys == 3, "card frame still absorbs other pickups")
end

print(string.format("# summary pass=%d fail=%d", pass, fail))
os.exit(fail == 0 and 0 or 1)

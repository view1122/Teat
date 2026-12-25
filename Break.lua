
-- BREAK MAP | EGG WARP + AUTO STEAL + AUTO DIG
-- FULL SCRIPT | COLLAPSIBLE UI | WALK SPEED MAX 500
-- LocalScript / StarterPlayer / StarterPlayerScripts

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

------------------------------------------------------------
-- SETTINGS
------------------------------------------------------------

local selectedZone = "Zone13"

local EGG_TAG = "BreakableEgg"
local CHARACTER_TAG = "CharacterPickup"

local eggEnabled = false
local stealEnabled = false
local running = true
local savedBase = nil
local minimumIncome = 0

local hpMode = "highest"
local eggDelay = 1.5
local stealDelay = 2

local lastEggTarget = nil
local lastEggHP = nil
local lastEggTime = 0
local eggCooldown = {}

local EGG_STUCK_TIME = 4
local EGG_COOLDOWN_TIME = 5

-- WALK SPEED
local autoDigEnabled = false
local savedWalkSpeed = 18
local defaultWalkSpeed = 18
local speedEnabled = false

-- AUTO DIG MODULES
local PickaxeClient
local NearestEggFinder
local EggData

local EggRewards
local PickaxeToolName = "Pickaxe"

pcall(function()
    EggRewards = require(ReplicatedStorage.Game.Eggs.EggRewards)
end)

pcall(function()
    local data = require(ReplicatedStorage.Game.Combat.PickaxeData)
    PickaxeToolName = data.ToolName or "Pickaxe"
end)

------------------------------------------------------------
-- HELPERS
------------------------------------------------------------

local function getCharacter()
    return player.Character or player.CharacterAdded:Wait()
end

local function getRoot()
    return getCharacter():FindFirstChild("HumanoidRootPart")
end

local function getPart(obj)
    if obj:IsA("BasePart") then
        return obj
    end

    if obj:IsA("Model") then
        for _, name in ipairs({"Hitbox", "Main", "Body", "Core", "Egg"}) do
            local p = obj:FindFirstChild(name, true)
            if p and p:IsA("BasePart") then
                return p
            end
        end

        return obj.PrimaryPart or obj:FindFirstChildWhichIsA("BasePart", true)
    end

    return nil
end

local function teleportTo(position)
    local root = getRoot()
    if not root then return false end

    root.CFrame = CFrame.new(position)
    return true
end

local function readValue(model, names)
    for _, name in ipairs(names) do
        local value = model:GetAttribute(name)
        if value ~= nil then
            return value
        end
    end

    for _, obj in ipairs(model:GetDescendants()) do
        for _, name in ipairs(names) do
            if obj.Name == name and obj:IsA("ValueBase") then
                return obj.Value
            end
        end
    end

    return nil
end

local function parseNumber(value)
    if typeof(value) == "number" then
        return value
    end

    if typeof(value) ~= "string" then
        return 0
    end

    local s = value:lower():gsub(",", ""):gsub("%s+", "")
    local n = tonumber(s:match("[%d%.]+"))

    if not n then return 0 end

    if s:find("t") then
        return n * 1e12
    elseif s:find("b") then
        return n * 1e9
    elseif s:find("m") then
        return n * 1e6
    elseif s:find("k") then
        return n * 1e3
    end

    return n
end

------------------------------------------------------------
-- CHARACTER INCOME
------------------------------------------------------------

local function getIncome(model)
    local direct = readValue(model, {
        "CashPerSecond",
        "IncomePerSecond",
        "MoneyPerSecond",
        "PlacedCashPerSecond",
        "CashPerSec",
        "Income",
    })

    if direct ~= nil then
        return parseNumber(direct), "Attribute"
    end

    if EggRewards and type(EggRewards.PlacedCashPerSecond) == "function" then
        local characterName = readValue(model, {
            "CharacterName",
            "CharacterId",
            "Name",
        }) or model.Name

        local sizeMult = readValue(model, {
            "SizeMult", "SizeMultiplier", "Scale"
        })

        local mutation = readValue(model, {
            "Mutation", "MutationName"
        })

        local weightKg = readValue(model, {
            "WeightKg", "Weight", "EggWeight"
        })

        local variant = readValue(model, {
            "Variant", "VariantName"
        })

        local legacy = readValue(model, {
            "Legacy", "IsLegacy"
        })

        sizeMult = tonumber(sizeMult) or 1
        weightKg = tonumber(weightKg) or 0
        mutation = mutation or "None"
        variant = variant or "Normal"
        legacy = legacy == true

        local ok, result = pcall(function()
            return EggRewards.PlacedCashPerSecond(
                tostring(characterName),
                sizeMult,
                mutation,
                weightKg,
                variant,
                legacy
            )
        end)

        if ok and typeof(result) == "number" then
            return result, "EggRewards"
        end
    end

    local part = getPart(model)

    if part then
        local value = part:GetAttribute("CashPerSecond")
            or part:GetAttribute("IncomePerSecond")

        if value ~= nil then
            return parseNumber(value), "Part"
        end
    end

    return 0, "ไม่พบข้อมูลรายได้"
end

local function isAvailable(model)
    local reserved = model:GetAttribute("ReservedUserId")

    if reserved == nil then return true end
    if reserved == 0 or reserved == "" then return true end

    return tonumber(reserved) == player.UserId
end

local function findBestCharacter()
    local bestModel, bestIncome, bestSource = nil, -1, ""

    for _, model in ipairs(CollectionService:GetTagged(CHARACTER_TAG)) do
        if model.Parent and isAvailable(model) then
            local income, source = getIncome(model)

            if income >= minimumIncome and income > bestIncome then
                bestModel = model
                bestIncome = income
                bestSource = source
            end
        end
    end

    return bestModel, bestIncome, bestSource
end

------------------------------------------------------------
-- PICKAXE
------------------------------------------------------------

local function equipPickaxe()
    local character = getCharacter()
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    local backpack = player:FindFirstChildOfClass("Backpack")

    if not humanoid or not backpack then
        return false
    end

    local equipped = character:FindFirstChild(PickaxeToolName)

    if equipped and equipped:IsA("Tool") then
        return true
    end

    local tool = backpack:FindFirstChild(PickaxeToolName)

    if not tool then
        for _, item in ipairs(backpack:GetChildren()) do
            if item:IsA("Tool") and item.Name:lower():find("pickaxe") then
                tool = item
                break
            end
        end
    end

    if not tool or not tool:IsA("Tool") then
        return false
    end

    humanoid:EquipTool(tool)
    task.wait(0.25)

    return character:FindFirstChild(tool.Name) ~= nil
end

------------------------------------------------------------
-- ZONE
------------------------------------------------------------

local function normalizeZone(value)
    return tostring(value):lower():gsub("^zone", "")
end

local function belongsToZone(egg)
    local zone = egg:GetAttribute("ZoneId")
        or egg:GetAttribute("Zone")
        or egg:GetAttribute("ZoneID")

    if zone ~= nil then
        return normalizeZone(zone) == normalizeZone(selectedZone)
    end

    local current = egg.Parent

    while current and current ~= workspace do
        local z = current:GetAttribute("ZoneId")
            or current:GetAttribute("Zone")
            or current:GetAttribute("ZoneID")

        if z ~= nil then
            return normalizeZone(z) == normalizeZone(selectedZone)
        end

        if current.Name == selectedZone
            or current.Name == selectedZone:gsub("^Zone", "") then
            return true
        end

        current = current.Parent
    end

    return false
end

------------------------------------------------------------
-- EGG HP
------------------------------------------------------------

local function getCurrentHP(egg, part)
    local hp = readValue(egg, {
        "HP", "Hp", "Health",
        "CurrentHP", "CurrentHp",
        "CurrentHealth", "HitPoints", "HitPoint",
    })

    if hp ~= nil then
        return parseNumber(hp)
    end

    if part then
        hp = readValue(part, {
            "HP", "Hp", "Health",
            "CurrentHP", "CurrentHp",
            "CurrentHealth", "HitPoints",
        })

        if hp ~= nil then
            return parseNumber(hp)
        end
    end

    local hum = egg:FindFirstChildWhichIsA("Humanoid", true)

    if hum then
        return hum.Health
    end

    hp = readValue(egg, {"MaxHP", "MaxHealth"})

    if hp ~= nil then
        return parseNumber(hp)
    end

    return 0
end

local function isEggValid(egg)
    if not egg or not egg.Parent then return false end
    if egg:GetAttribute("Broken") then return false end
    if egg:GetAttribute("Hatching") then return false end
    if egg:GetAttribute("Despawning") then return false end

    local hum = egg:FindFirstChildWhichIsA("Humanoid", true)

    if hum and hum.Health <= 0 then
        return false
    end

    return true
end

local function isEggCooldown(egg)
    local t = eggCooldown[egg]

    if not t then return false end

    if os.clock() >= t then
        eggCooldown[egg] = nil
        return false
    end

    return true
end

local function isBetterEgg(c, best)
    if hpMode == "highest" then
        if c.hp > best.hp then return true end
        if c.hp < best.hp then return false end
    else
        if c.hp < best.hp then return true end
        if c.hp > best.hp then return false end
    end

    return c.dist < best.dist
end

local function findHighestHPEgg()
    if lastEggTarget
        and isEggValid(lastEggTarget)
        and not isEggCooldown(lastEggTarget) then

        local part = getPart(lastEggTarget)

        if part then
            local hp = getCurrentHP(lastEggTarget, part)
            local elapsed = os.clock() - lastEggTime

            if lastEggHP and lastEggHP > 0
                and elapsed > EGG_STUCK_TIME
                and hp >= lastEggHP then

                eggCooldown[lastEggTarget] =
                    os.clock() + EGG_COOLDOWN_TIME

                lastEggTarget = nil

            elseif hp > 0 or lastEggHP == 0 then
                return lastEggTarget, part, hp
            end
        else
            lastEggTarget = nil
        end
    end

    local root = getRoot()
    local playerPos = root and root.Position or Vector3.zero

    local candidates = {}
    local anyWithHP = false

    for _, egg in ipairs(CollectionService:GetTagged(EGG_TAG)) do
        if isEggValid(egg)
            and not isEggCooldown(egg)
            and belongsToZone(egg) then

            local part = getPart(egg)

            if part then
                local hp = getCurrentHP(egg, part)

                if hp > 0 then
                    anyWithHP = true
                end

                table.insert(candidates, {
                    egg = egg,
                    part = part,
                    hp = hp,
                    dist = (part.Position - playerPos).Magnitude,
                })
            end
        end
    end

    local best = nil

    for _, c in ipairs(candidates) do
        if anyWithHP and c.hp <= 0 then
        elseif not best or isBetterEgg(c, best) then
            best = c
        end
    end

    if best then
        return best.egg, best.part, best.hp
    end

    return nil, nil, -1
end

------------------------------------------------------------
-- PICKUP PROMPT
------------------------------------------------------------

local function findPickupPrompt(model)
    local prompt = model:FindFirstChild("PickupPrompt", true)

    if prompt and prompt:IsA("ProximityPrompt") then
        return prompt
    end

    for _, obj in ipairs(model:GetDescendants()) do
        if obj:IsA("ProximityPrompt") then
            return obj
        end
    end

    return nil
end

------------------------------------------------------------
-- GUI
------------------------------------------------------------

local old = playerGui:FindFirstChild("EggStealUI")

if old then
    old:Destroy()
end

local gui = Instance.new("ScreenGui")
gui.Name = "EggStealUI"
gui.ResetOnSpawn = false
gui.DisplayOrder = 999999
gui.Parent = playerGui

local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(270, 430)
main.Position = UDim2.new(0.5, -135, 0.5, -215)
main.BackgroundColor3 = Color3.fromRGB(25, 27, 36)
main.BorderSizePixel = 0
main.Active = true
main.Parent = gui

Instance.new("UICorner", main).CornerRadius = UDim.new(0, 12)

local stroke = Instance.new("UIStroke")
stroke.Color = Color3.fromRGB(80, 130, 255)
stroke.Thickness = 1.5
stroke.Parent = main

local function label(text, y, h)
    local l = Instance.new("TextLabel")

    l.Size = UDim2.new(1, -20, 0, h or 28)
    l.Position = UDim2.fromOffset(10, y)
    l.BackgroundTransparency = 1
    l.Text = text
    l.TextColor3 = Color3.new(1, 1, 1)
    l.TextSize = 12
    l.Font = Enum.Font.GothamBold
    l.Parent = main

    return l
end

local title = label("EGG WARP + AUTO STEAL", 5, 32)

local function button(text, y)
    local b = Instance.new("TextButton")

    b.Size = UDim2.new(1, -20, 0, 37)
    b.Position = UDim2.fromOffset(10, y)
    b.BackgroundColor3 = Color3.fromRGB(65, 105, 180)
    b.Text = text
    b.TextColor3 = Color3.new(1, 1, 1)
    b.TextSize = 13
    b.Font = Enum.Font.GothamBold
    b.Parent = main

    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 8)

    return b
end

local eggButton = button("วาปหาไข่: ปิด", 42)
local stealButton = button("ขโมยตัวละคร: ปิด", 85)
local baseButton = button("บันทึกตำแหน่งฐาน", 128)

local HP_COLOR_HIGH = Color3.fromRGB(65, 105, 180)
local HP_COLOR_LOW = Color3.fromRGB(40, 140, 150)

local hpModeButton = button("โหมด HP: มากสุดก่อน ⬆", 171)
hpModeButton.BackgroundColor3 = HP_COLOR_HIGH

------------------------------------------------------------
-- ZONE SELECTOR
------------------------------------------------------------

local zoneBox = Instance.new("TextBox")
zoneBox.Size = UDim2.new(1, -57, 0, 32)
zoneBox.Position = UDim2.fromOffset(10, 214)
zoneBox.BackgroundColor3 = Color3.fromRGB(45, 48, 60)
zoneBox.TextColor3 = Color3.new(1, 1, 1)
zoneBox.PlaceholderText = "เลือกด่าน เช่น Zone13"
zoneBox.Text = selectedZone
zoneBox.TextSize = 13
zoneBox.Font = Enum.Font.Gotham
zoneBox.ClearTextOnFocus = false
zoneBox.Parent = main

Instance.new("UICorner", zoneBox).CornerRadius = UDim.new(0, 8)

local zoneBtn = Instance.new("TextButton")
zoneBtn.Size = UDim2.fromOffset(32, 32)
zoneBtn.Position = UDim2.new(1, -42, 0, 214)
zoneBtn.BackgroundColor3 = Color3.fromRGB(90, 130, 220)
zoneBtn.Text = "≡"
zoneBtn.TextColor3 = Color3.new(1, 1, 1)
zoneBtn.TextSize = 18
zoneBtn.Font = Enum.Font.GothamBold
zoneBtn.Parent = main

Instance.new("UICorner", zoneBtn).CornerRadius = UDim.new(0, 8)

local zoneList = Instance.new("ScrollingFrame")
zoneList.Size = UDim2.new(1, -20, 0, 130)
zoneList.Position = UDim2.fromOffset(10, 214)
zoneList.BackgroundColor3 = Color3.fromRGB(32, 35, 45)
zoneList.BorderSizePixel = 0
zoneList.Visible = false
zoneList.ZIndex = 20
zoneList.ScrollBarThickness = 6
zoneList.CanvasSize = UDim2.new(0, 0, 0, 0)
zoneList.AutomaticCanvasSize = Enum.AutomaticSize.Y
zoneList.Parent = main

Instance.new("UICorner", zoneList).CornerRadius = UDim.new(0, 8)

local zoneStroke = Instance.new("UIStroke")
zoneStroke.Color = Color3.fromRGB(80, 130, 255)
zoneStroke.Thickness = 1.5
zoneStroke.Parent = zoneList

local zoneLayout = Instance.new("UIListLayout")
zoneLayout.Padding = UDim.new(0, 3)
zoneLayout.SortOrder = Enum.SortOrder.LayoutOrder
zoneLayout.Parent = zoneList

local status = label("สถานะ: พร้อมใช้งาน", 292, 34)
status.TextWrapped = true
status.TextColor3 = Color3.fromRGB(190, 205, 225)

------------------------------------------------------------
-- AVAILABLE ZONES
------------------------------------------------------------

local function getAvailableZones()
    local counts = {}

    for _, egg in ipairs(CollectionService:GetTagged(EGG_TAG)) do
        if egg.Parent then
            local zone = egg:GetAttribute("ZoneId")
                or egg:GetAttribute("Zone")
                or egg:GetAttribute("ZoneID")

            if zone == nil then
                local current = egg.Parent

                while current and current ~= workspace do
                    local z = current:GetAttribute("ZoneId")
                        or current:GetAttribute("Zone")
                        or current:GetAttribute("ZoneID")

                    if z ~= nil then
                        zone = z
                        break
                    end

                    current = current.Parent
                end
            end

            if zone ~= nil then
                local key = "Zone" .. normalizeZone(zone)
                counts[key] = (counts[key] or 0) + 1
            end
        end
    end

    local zones = {}

    for key in pairs(counts) do
        table.insert(zones, key)
    end

    table.sort(zones, function(a, b)
        return (tonumber(a:match("%d+")) or 0)
            < (tonumber(b:match("%d+")) or 0)
    end)

    return zones, counts
end

local function closeZoneList()
    zoneList.Visible = false
end

local function populateZoneList()
    for _, child in ipairs(zoneList:GetChildren()) do
        if child:IsA("TextButton") then
            child:Destroy()
        end
    end

    local header = Instance.new("TextButton")
    header.Size = UDim2.new(1, 0, 0, 26)
    header.BackgroundColor3 = Color3.fromRGB(60, 90, 150)
    header.Text = "↻ สแกนด่านใหม่"
    header.TextColor3 = Color3.new(1, 1, 1)
    header.TextSize = 12
    header.Font = Enum.Font.GothamBold
    header.LayoutOrder = -1
    header.Parent = zoneList

    Instance.new("UICorner", header).CornerRadius = UDim.new(0, 6)

    header.Activated:Connect(function()
        populateZoneList()
    end)

    local zones, counts = getAvailableZones()

    if #zones == 0 then
        local empty = Instance.new("TextButton")
        empty.Size = UDim2.new(1, 0, 0, 30)
        empty.BackgroundColor3 = Color3.fromRGB(45, 48, 60)
        empty.Text = "ไม่พบไข่ในด่านใด (พิมพ์เองได้)"
        empty.TextColor3 = Color3.fromRGB(180, 180, 180)
        empty.TextSize = 12
        empty.Font = Enum.Font.Gotham
        empty.Parent = zoneList
        return
    end

    for i, zone in ipairs(zones) do
        local btn = Instance.new("TextButton")
        btn.Size = UDim2.new(1, 0, 0, 28)

        btn.BackgroundColor3 = (zone == selectedZone)
            and Color3.fromRGB(45, 155, 90)
            or Color3.fromRGB(50, 55, 70)

        btn.Text = string.format("%s  (%d ไข่)", zone, counts[zone])
        btn.TextColor3 = Color3.new(1, 1, 1)
        btn.TextSize = 12
        btn.Font = Enum.Font.GothamBold
        btn.LayoutOrder = i
        btn.Parent = zoneList

        Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)

        btn.Activated:Connect(function()
            selectedZone = zone
            zoneBox.Text = zone
            closeZoneList()

            lastEggTarget = nil
            lastEggHP = nil

            status.Text = "เลือกด่าน: " .. zone
        end)
    end
end

zoneBtn.Activated:Connect(function()
    if zoneList.Visible then
        closeZoneList()
    else
        populateZoneList()
        zoneList.Visible = true
    end
end)

zoneBox.Focused:Connect(closeZoneList)

zoneBox.FocusLost:Connect(function()
    local zone = zoneBox.Text:gsub("%s+", "")

    if zone == "" then
        zoneBox.Text = selectedZone
        return
    end

    selectedZone = zone
    zoneBox.Text = selectedZone

    lastEggTarget = nil
    lastEggHP = nil

    status.Text = "เลือกด่าน: " .. selectedZone
end)

------------------------------------------------------------
-- MINIMUM INCOME
------------------------------------------------------------

local incomeBox = Instance.new("TextBox")
incomeBox.Size = UDim2.new(1, -20, 0, 32)
incomeBox.Position = UDim2.fromOffset(10, 253)
incomeBox.BackgroundColor3 = Color3.fromRGB(45, 48, 60)
incomeBox.TextColor3 = Color3.new(1, 1, 1)
incomeBox.PlaceholderText = "รายได้ขั้นต่ำ เช่น 250b"
incomeBox.Text = "0"
incomeBox.TextSize = 13
incomeBox.Font = Enum.Font.Gotham
incomeBox.ClearTextOnFocus = false
incomeBox.Parent = main

Instance.new("UICorner", incomeBox).CornerRadius = UDim.new(0, 8)

incomeBox.FocusLost:Connect(function()
    minimumIncome = parseNumber(incomeBox.Text)
    status.Text = "ตั้งรายได้ขั้นต่ำ: " .. tostring(minimumIncome)
end)

------------------------------------------------------------
-- WALK SPEED UI (MAX 500)
------------------------------------------------------------

local speedBox = Instance.new("TextBox")
speedBox.Size = UDim2.fromOffset(105, 30)
speedBox.Position = UDim2.fromOffset(10, 337)
speedBox.BackgroundColor3 = Color3.fromRGB(45, 48, 60)
speedBox.TextColor3 = Color3.new(1, 1, 1)
speedBox.PlaceholderText = "WalkSpeed 1-500"
speedBox.Text = "18"
speedBox.TextSize = 13
speedBox.Font = Enum.Font.Gotham
speedBox.ClearTextOnFocus = false
speedBox.Parent = main

Instance.new("UICorner", speedBox).CornerRadius = UDim.new(0, 8)

local speedApply = Instance.new("TextButton")
speedApply.Size = UDim2.fromOffset(65, 30)
speedApply.Position = UDim2.fromOffset(122, 337)
speedApply.BackgroundColor3 = Color3.fromRGB(65, 105, 180)
speedApply.Text = "เปิด"
speedApply.TextColor3 = Color3.new(1, 1, 1)
speedApply.TextSize = 12
speedApply.Font = Enum.Font.GothamBold
speedApply.Parent = main

Instance.new("UICorner", speedApply).CornerRadius = UDim.new(0, 8)

local speedReset = Instance.new("TextButton")
speedReset.Size = UDim2.fromOffset(65, 30)
speedReset.Position = UDim2.fromOffset(195, 337)
speedReset.BackgroundColor3 = Color3.fromRGB(75, 85, 110)
speedReset.Text = "รีเซ็ต"
speedReset.TextColor3 = Color3.new(1, 1, 1)
speedReset.TextSize = 12
speedReset.Font = Enum.Font.GothamBold
speedReset.Parent = main

Instance.new("UICorner", speedReset).CornerRadius = UDim.new(0, 8)

local function updateSpeedButton()
    if speedEnabled then
        speedApply.Text = "ปิด"
        speedApply.BackgroundColor3 = Color3.fromRGB(45, 155, 90)
    else
        speedApply.Text = "เปิด"
        speedApply.BackgroundColor3 = Color3.fromRGB(65, 105, 180)
    end
end

local function applyWalkSpeed(value)
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")

    if not humanoid then
        status.Text = "ไม่พบ Humanoid"
        return
    end

    value = math.clamp(value, 1, 500)
    savedWalkSpeed = value

    if speedEnabled then
        humanoid.WalkSpeed = savedWalkSpeed
    else
        humanoid.WalkSpeed = defaultWalkSpeed
    end

    speedBox.Text = tostring(value)
    status.Text = "บันทึก WalkSpeed: " .. value
end

speedApply.Activated:Connect(function()
    if speedEnabled then
        speedEnabled = false

        local character = player.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")

        if humanoid then
            humanoid.WalkSpeed = defaultWalkSpeed
        end

        status.Text = "ปิด WalkSpeed แล้ว"

    else
        local value = tonumber(speedBox.Text)

        if not value then
            status.Text = "กรุณาใส่ตัวเลขความเร็ว"
            return
        end

        if value < 1 or value > 500 then
            status.Text = "WalkSpeed ต้องอยู่ระหว่าง 1-500"
            return
        end

        savedWalkSpeed = value
        speedEnabled = true

        local character = player.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")

        if humanoid then
            humanoid.WalkSpeed = savedWalkSpeed
        end

        status.Text = "เปิด WalkSpeed: " .. savedWalkSpeed
    end

    updateSpeedButton()
end)

speedReset.Activated:Connect(function()
    speedEnabled = false
    savedWalkSpeed = defaultWalkSpeed
    speedBox.Text = tostring(defaultWalkSpeed)

    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")

    if humanoid then
        humanoid.WalkSpeed = defaultWalkSpeed
    end

    updateSpeedButton()
    status.Text = "รีเซ็ต WalkSpeed เป็น 18"
end)

------------------------------------------------------------
-- AUTO DIG
------------------------------------------------------------

local autoDigButton = button("AUTO DIG: ปิด", 376)

local function loadAutoDigModules()
    local ok, err = pcall(function()
        local playerScripts = player:WaitForChild("PlayerScripts")

        local pickaxeModule = playerScripts
            :WaitForChild("App")
            :WaitForChild("Systems")
            :WaitForChild("Combat")
            :WaitForChild("PickaxeClient")

        local eggFolder = ReplicatedStorage
            :WaitForChild("Game")
            :WaitForChild("Eggs")

        PickaxeClient = require(pickaxeModule)

        NearestEggFinder = require(
            eggFolder:WaitForChild("NearestEggFinder")
        )

        EggData = require(
            eggFolder:WaitForChild("EggData")
        )
    end)

    if not ok then
        warn("[AUTO DIG]", err)
        status.Text = "โหลดระบบขุดไม่สำเร็จ"
        return false
    end

    return true
end

local function getAutoDigTarget()
    if not NearestEggFinder or not EggData then
        return nil
    end

    local root = getRoot()
    if not root then return nil end

    local hitRange = tonumber(EggData.HitRange) or 20

    local bestEgg = nil
    local bestDistance = math.huge

    for _, egg in ipairs(CollectionService:GetTagged(EGG_TAG)) do
        if egg.Parent and isEggValid(egg) and belongsToZone(egg) then
            local part = getPart(egg)

            if part then
                local distance = math.huge

                pcall(function()
                    distance = NearestEggFinder.SurfaceDistance(
                        part,
                        root.Position
                    )
                end)

                if distance <= hitRange and distance < bestDistance then
                    bestDistance = distance
                    bestEgg = egg
                end
            end
        end
    end

    return bestEgg
end

local function stopAutoDig()
    autoDigEnabled = false

    if PickaxeClient then
        pcall(function()
            PickaxeClient.SetAutoTargeting(nil)
        end)
    end

    autoDigButton.Text = "AUTO DIG: ปิด"
    autoDigButton.BackgroundColor3 = Color3.fromRGB(65, 105, 180)
end

local function startAutoDig()
    if not loadAutoDigModules() then
        return
    end

    if not equipPickaxe() then
        status.Text = "ไม่พบ Pickaxe"
        return
    end

    local ok, err = pcall(function()
        PickaxeClient.SetAutoTargeting(function()
            return getAutoDigTarget()
        end)
    end)

    if not ok then
        warn("[AUTO DIG]", err)
        status.Text = "เปิดระบบขุดไม่สำเร็จ"
        return
    end

    autoDigEnabled = true

    autoDigButton.Text = "AUTO DIG: เปิด"
    autoDigButton.BackgroundColor3 = Color3.fromRGB(45, 155, 90)

    status.Text = "AUTO DIG กำลังทำงาน"

    task.spawn(function()
        while autoDigEnabled and running and gui.Parent do
            if equipPickaxe() then
                local target = getAutoDigTarget()

                if target then
                    pcall(function()
                        PickaxeClient.Swing()
                    end)
                end
            end

            task.wait(0.05)
        end
    end)
end

autoDigButton.Activated:Connect(function()
    if autoDigEnabled then
        stopAutoDig()
        status.Text = "ปิด AUTO DIG แล้ว"
    else
        startAutoDig()
    end
end)

------------------------------------------------------------
-- CLOSE BUTTON
------------------------------------------------------------

local close = Instance.new("TextButton")
close.Size = UDim2.fromOffset(25, 25)
close.Position = UDim2.new(1, -30, 0, 7)
close.BackgroundColor3 = Color3.fromRGB(180, 65, 70)
close.Text = "X"
close.TextColor3 = Color3.new(1, 1, 1)
close.TextSize = 14
close.Font = Enum.Font.GothamBold
close.Parent = main

Instance.new("UICorner", close).CornerRadius = UDim.new(0, 6)

------------------------------------------------------------
-- COLLAPSIBLE UI
------------------------------------------------------------

local collapsed = false
local normalSize = main.Size
local hiddenObjects = {}

local minimize = Instance.new("TextButton")
minimize.Size = UDim2.fromOffset(25, 25)
minimize.Position = UDim2.new(1, -60, 0, 7)
minimize.BackgroundColor3 = Color3.fromRGB(65, 105, 180)
minimize.Text = "−"
minimize.TextColor3 = Color3.new(1, 1, 1)
minimize.TextSize = 20
minimize.Font = Enum.Font.GothamBold
minimize.Parent = main

Instance.new("UICorner", minimize).CornerRadius = UDim.new(0, 6)

minimize.Activated:Connect(function()
    collapsed = not collapsed

    if collapsed then
        hiddenObjects = {}

        normalSize = main.Size

        for _, obj in ipairs(main:GetChildren()) do
            if obj:IsA("GuiObject")
                and obj ~= title
                and obj ~= close
                and obj ~= minimize then

                hiddenObjects[obj] = obj.Visible
                obj.Visible = false
            end
        end

        main.Size = UDim2.fromOffset(270, 42)
        minimize.Text = "+"

    else
        main.Size = normalSize

        for obj, wasVisible in pairs(hiddenObjects) do
            if obj and obj.Parent == main then
                obj.Visible = wasVisible
            end
        end

        hiddenObjects = {}
        minimize.Text = "−"
    end
end)

------------------------------------------------------------
-- DRAG UI
------------------------------------------------------------

local dragging = false
local dragStart = nil
local startPosition = nil

title.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then

        dragging = true
        dragStart = input.Position
        startPosition = main.Position
    end
end)

UserInputService.InputChanged:Connect(function(input)
    if dragging and (
        input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch
    ) then

        local delta = input.Position - dragStart

        main.Position = UDim2.new(
            startPosition.X.Scale,
            startPosition.X.Offset + delta.X,
            startPosition.Y.Scale,
            startPosition.Y.Offset + delta.Y
        )
    end
end)

UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then

        dragging = false
    end
end)

------------------------------------------------------------
-- EGG BUTTON
------------------------------------------------------------

eggButton.Activated:Connect(function()
    eggEnabled = not eggEnabled

    eggButton.Text = eggEnabled
        and "วาปหาไข่: เปิด"
        or "วาปหาไข่: ปิด"

    eggButton.BackgroundColor3 = eggEnabled
        and Color3.fromRGB(45, 155, 90)
        or Color3.fromRGB(65, 105, 180)
end)

------------------------------------------------------------
-- STEAL BUTTON
------------------------------------------------------------

stealButton.Activated:Connect(function()
    stealEnabled = not stealEnabled

    stealButton.Text = stealEnabled
        and "ขโมยตัวละคร: เปิด"
        or "ขโมยตัวละคร: ปิด"

    stealButton.BackgroundColor3 = stealEnabled
        and Color3.fromRGB(45, 155, 90)
        or Color3.fromRGB(65, 105, 180)
end)

------------------------------------------------------------
-- SAVE BASE
------------------------------------------------------------

baseButton.Activated:Connect(function()
    local root = getRoot()

    if root then
        savedBase = root.CFrame
        status.Text = "บันทึกตำแหน่งฐานแล้ว"
    end
end)

------------------------------------------------------------
-- HP MODE
------------------------------------------------------------

hpModeButton.Activated:Connect(function()
    if hpMode == "highest" then
        hpMode = "lowest"
        hpModeButton.Text = "โหมด HP: น้อยสุดก่อน ⬇"
        hpModeButton.BackgroundColor3 = HP_COLOR_LOW
    else
        hpMode = "highest"
        hpModeButton.Text = "โหมด HP: มากสุดก่อน ⬆"
        hpModeButton.BackgroundColor3 = HP_COLOR_HIGH
    end

    lastEggTarget = nil
    lastEggHP = nil

    status.Text = "เปลี่ยนโหมด: "
        .. (hpMode == "highest" and "HP มากสุดก่อน" or "HP น้อยสุดก่อน")
end)

------------------------------------------------------------
-- CLOSE UI
------------------------------------------------------------

close.Activated:Connect(function()
    stopAutoDig()

    running = false
    eggEnabled = false
    stealEnabled = false
    speedEnabled = false

    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")

    if humanoid then
        humanoid.WalkSpeed = defaultWalkSpeed
    end

    gui:Destroy()
end)

------------------------------------------------------------
-- RESPAWN WALK SPEED
------------------------------------------------------------

player.CharacterAdded:Connect(function(character)
    task.wait(0.5)

    if not running then return end

    local humanoid = character:WaitForChild("Humanoid", 10)

    if humanoid then
        if speedEnabled then
            humanoid.WalkSpeed = savedWalkSpeed
        else
            humanoid.WalkSpeed = defaultWalkSpeed
        end
    end
end)

------------------------------------------------------------
-- EGG LOOP
------------------------------------------------------------

task.spawn(function()
    while running and gui.Parent do
        if eggEnabled then
            local egg, part, hp = findHighestHPEgg()

            if egg and part then
                if equipPickaxe() then
                    if egg ~= lastEggTarget then
                        lastEggTarget = egg
                        lastEggHP = hp
                        lastEggTime = os.clock()
                    else
                        lastEggHP = hp
                    end

                    teleportTo(
                        part.Position + Vector3.new(
                            0,
                            part.Size.Y / 2 + 6,
                            0
                        )
                    )

                    local modeLabel = hpMode == "highest" and "⬆" or "⬇"

                    status.Text = string.format(
                        "%s ไข่ HP %.0f | %s (ติด %ds)",
                        modeLabel,
                        hp,
                        selectedZone,
                        math.floor(os.clock() - lastEggTime)
                    )
                else
                    status.Text = "ไม่พบ Pickaxe ใน Backpack"
                end
            else
                lastEggTarget = nil
                lastEggHP = nil

                status.Text = "ไม่พบไข่ในด่าน " .. selectedZone
            end

            task.wait(eggDelay)
        else
            lastEggTarget = nil
            lastEggHP = nil

            task.wait(0.25)
        end
    end
end)

------------------------------------------------------------
-- STEAL LOOP
------------------------------------------------------------

task.spawn(function()
    while running and gui.Parent do
        if stealEnabled then
            local model, income, source = findBestCharacter()

            if model then
                local part = getPart(model)
                local prompt = findPickupPrompt(model)

                if part then
                    teleportTo(part.Position + Vector3.new(0, 3, 0))

                    status.Text = "พบ " .. model.Name
                        .. " รายได้ " .. tostring(income)
                        .. " (" .. source .. ")"

                    task.wait(0.5)

                    if prompt and prompt.Enabled then
                        prompt:InputHoldBegin()
                        task.wait(math.max(prompt.HoldDuration, 0.2))
                        prompt:InputHoldEnd()

                        task.wait(0.5)

                        if savedBase then
                            teleportTo(savedBase.Position)
                            status.Text = "กลับฐานแล้ว"
                        end
                    else
                        status.Text = "ไม่พบ PickupPrompt ที่ใช้งานได้"
                    end
                else
                    status.Text = "ตัวละครไม่มี BasePart"
                end
            else
                status.Text = "ไม่พบตัวละครที่ถึงรายได้ขั้นต่ำ"
            end

            task.wait(stealDelay)
        else
            task.wait(0.25)
        end
    end
end)

print("EggStealUI loaded successfully")

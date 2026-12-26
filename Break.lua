
-- BREAK MAP | FULL SCRIPT
-- EGG WARP + AUTO STEAL + DIAMOND + JOLLY
-- AUTO DIG ALL ZONES + WALK SPEED
-- DELTA AUTO SAVE / AUTO LOAD
-- LocalScript / Executor

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

--------------------------------------------------
-- SETTINGS
--------------------------------------------------

local FILE = "BreakMap_Settings.json"

local running = true
local selectedZone = "Zone13"

local EGG_TAG = "BreakableEgg"
local CHARACTER_TAG = "CharacterPickup"

local eggEnabled = false
local stealEnabled = false
local diamondEnabled = false
local jollyEnabled = false
local autoDigEnabled = false
local speedEnabled = false

local minimumIncome = 0
local savedBase = nil

local hpMode = "highest"
local eggDelay = 1.5
local stealDelay = 1

local defaultWalkSpeed = 18
local savedWalkSpeed = 18

local lastEggTarget = nil
local lastEggHP = nil
local lastEggTime = 0
local eggCooldown = {}

local EGG_STUCK_TIME = 4
local EGG_COOLDOWN_TIME = 5

local PickaxeClient
local NearestEggFinder
local EggData
local EggRewards
local PickaxeToolName = "Pickaxe"

--------------------------------------------------
-- LOAD MODULES
--------------------------------------------------

pcall(function()
    EggRewards = require(
        ReplicatedStorage.Game.Eggs.EggRewards
    )
end)

pcall(function()
    local data = require(
        ReplicatedStorage.Game.Combat.PickaxeData
    )
    PickaxeToolName = data.ToolName or "Pickaxe"
end)

--------------------------------------------------
-- HELPERS
--------------------------------------------------

local function getCharacter()
    return player.Character
end

local function getRoot()
    local char = getCharacter()
    return char and char:FindFirstChild("HumanoidRootPart")
end

local function getPart(obj)
    if not obj then return nil end

    if obj:IsA("BasePart") then
        return obj
    end

    if obj:IsA("Model") then
        for _, name in ipairs({
            "Hitbox", "Main", "Body", "Core", "Egg"
        }) do
            local p = obj:FindFirstChild(name, true)
            if p and p:IsA("BasePart") then
                return p
            end
        end

        return obj.PrimaryPart
            or obj:FindFirstChildWhichIsA("BasePart", true)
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
            if obj.Name:lower() == name:lower()
                and obj:IsA("ValueBase") then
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

    local s = value:lower():gsub(",", "")
        :gsub("%s+", "")

    local n = tonumber(s:match("[%d%.]+"))
    if not n then return 0 end

    if s:find("qa") then
        return n * 1e15
    elseif s:find("qi") then
        return n * 1e18
    elseif s:find("t") then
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

--------------------------------------------------
-- AUTO SAVE / AUTO LOAD
--------------------------------------------------

local function saveSettings()
    if type(writefile) ~= "function" then
        return false
    end

    local basePosition = nil

    if savedBase then
        local p = savedBase.Position
        basePosition = {p.X, p.Y, p.Z}
    end

    local data = {
        selectedZone = selectedZone,
        hpMode = hpMode,
        minimumIncome = minimumIncome,

        savedWalkSpeed = savedWalkSpeed,

        eggEnabled = eggEnabled,
        stealEnabled = stealEnabled,
        diamondEnabled = diamondEnabled,
        jollyEnabled = jollyEnabled,
        autoDigEnabled = autoDigEnabled,
        speedEnabled = speedEnabled,

        basePosition = basePosition
    }

    local success, err = pcall(function()
        writefile(FILE, HttpService:JSONEncode(data))
    end)

    if not success then
        warn("[SAVE]", err)
        return false
    end

    return true
end

local function loadSettings()
    if type(readfile) ~= "function"
        or type(isfile) ~= "function" then
        warn("[SAVE] Delta ไม่มีระบบอ่านไฟล์")
        return false
    end

    if not isfile(FILE) then
        return false
    end

    local success, data = pcall(function()
        return HttpService:JSONDecode(readfile(FILE))
    end)

    if not success or type(data) ~= "table" then
        warn("[LOAD] อ่านไฟล์ตั้งค่าไม่ได้")
        return false
    end

    selectedZone = tostring(
        data.selectedZone or selectedZone
    )

    hpMode = data.hpMode == "lowest"
        and "lowest" or "highest"

    minimumIncome = tonumber(data.minimumIncome) or 0

    savedWalkSpeed = math.clamp(
        tonumber(data.savedWalkSpeed) or 18,
        1,
        500
    )

    eggEnabled = data.eggEnabled == true
    stealEnabled = data.stealEnabled == true
    diamondEnabled = data.diamondEnabled == true
    jollyEnabled = data.jollyEnabled == true
    autoDigEnabled = data.autoDigEnabled == true
    speedEnabled = data.speedEnabled == true

    if type(data.basePosition) == "table"
        and #data.basePosition >= 3 then

        savedBase = CFrame.new(
            tonumber(data.basePosition[1]) or 0,
            tonumber(data.basePosition[2]) or 0,
            tonumber(data.basePosition[3]) or 0
        )
    end

    print("[LOAD] โหลดค่าล่าสุดสำเร็จ")
    return true
end

local loadedSettings = loadSettings()

--------------------------------------------------
-- CHARACTER DETECTION
--------------------------------------------------

local function getCharacterText(model)
    local texts = {model.Name}

    for name, value in pairs(model:GetAttributes()) do
        table.insert(texts, tostring(name))
        table.insert(texts, tostring(value))
    end

    for _, obj in ipairs(model:GetDescendants()) do
        if obj:IsA("ValueBase") then
            table.insert(texts, obj.Name)
            table.insert(texts, tostring(obj.Value))
        elseif obj:IsA("TextLabel")
            or obj:IsA("TextButton")
            or obj:IsA("TextBox") then
            table.insert(texts, obj.Text)
        end
    end

    return table.concat(texts, " "):lower()
end

local function isDiamond(model)
    return getCharacterText(model):find(
        "diamond", 1, true
    ) ~= nil
end

local JOLLY_NAMES = {
    ["asce"] = true,
    ["sasoke"] = true,
    ["colosal titan"] = true,
    ["colossal titan"] = true,
}

local function isJolly(model)
    local text = getCharacterText(model)

    if text:find("jolly", 1, true) then
        return true
    end

    if JOLLY_NAMES[model.Name:lower()] then
        return true
    end

    local rarity = readValue(model, {
        "Rarity", "Tier", "CharacterRarity",
        "Rank", "Mutation", "Variant"
    })

    return rarity ~= nil
        and tostring(rarity):lower() == "jolly"
end

--------------------------------------------------
-- INCOME
--------------------------------------------------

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

    if EggRewards
        and type(EggRewards.PlacedCashPerSecond) == "function" then

        local characterName = readValue(model, {
            "CharacterName", "CharacterId"
        }) or model.Name

        local sizeMult = tonumber(readValue(model, {
            "SizeMult", "SizeMultiplier", "Scale"
        })) or 1

        local mutation = readValue(model, {
            "Mutation", "MutationName"
        }) or "None"

        local weightKg = tonumber(readValue(model, {
            "WeightKg", "Weight", "EggWeight"
        })) or 0

        local variant = readValue(model, {
            "Variant", "VariantName"
        }) or "Normal"

        local legacy = readValue(model, {
            "Legacy", "IsLegacy"
        }) == true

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

    return 0, "ไม่พบข้อมูลรายได้"
end

local function isAvailable(model)
    local reserved = model:GetAttribute("ReservedUserId")

    if reserved == nil or reserved == 0
        or reserved == "" then
        return true
    end

    return tonumber(reserved) == player.UserId
end

local function findCharacter(mode)
    local bestModel = nil
    local bestIncome = -1
    local bestSource = ""

    for _, model in ipairs(
        CollectionService:GetTagged(CHARACTER_TAG)
    ) do
        if model.Parent and isAvailable(model) then
            local match = false

            if mode == "diamond" then
                match = isDiamond(model)
            elseif mode == "jolly" then
                match = isJolly(model)
            elseif mode == "normal" then
                match = not isDiamond(model)
                    and not isJolly(model)
            end

            if match then
                local income, source = getIncome(model)

                local allowed = false

                if mode == "diamond" or mode == "jolly" then
                    allowed = true
                elseif mode == "normal" then
                    allowed = income >= minimumIncome
                end

                if allowed and income > bestIncome then
                    bestModel = model
                    bestIncome = income
                    bestSource = source
                end
            end
        end
    end

    return bestModel, bestIncome, bestSource
end

--------------------------------------------------
-- PICKAXE
--------------------------------------------------

local function equipPickaxe()
    local char = getCharacter()
    local humanoid = char and char:FindFirstChildOfClass("Humanoid")
    local backpack = player:FindFirstChildOfClass("Backpack")

    if not humanoid or not backpack then
        return false
    end

    local equipped = char:FindFirstChild(PickaxeToolName)

    if equipped and equipped:IsA("Tool") then
        return true
    end

    local tool = backpack:FindFirstChild(PickaxeToolName)

    if not tool then
        for _, item in ipairs(backpack:GetChildren()) do
            if item:IsA("Tool")
                and item.Name:lower():find("pickaxe") then
                tool = item
                break
            end
        end
    end

    if not tool then return false end

    humanoid:EquipTool(tool)
    task.wait(0.2)

    return char:FindFirstChild(tool.Name) ~= nil
end

--------------------------------------------------
-- ZONE FILTER
--------------------------------------------------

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

        if current.Name:lower() == selectedZone:lower()
            or current.Name:lower()
                == selectedZone:gsub("^Zone", ""):lower() then
            return true
        end

        current = current.Parent
    end

    return false
end

--------------------------------------------------
-- EGG HP
--------------------------------------------------

local function getCurrentHP(egg, part)
    local hp = readValue(egg, {
        "HP", "Hp", "Health", "CurrentHP",
        "CurrentHp", "CurrentHealth", "HitPoints"
    })

    if hp ~= nil then
        return parseNumber(hp)
    end

    if part then
        hp = readValue(part, {
            "HP", "Hp", "Health",
            "CurrentHP", "CurrentHealth"
        })

        if hp ~= nil then
            return parseNumber(hp)
        end
    end

    local hum = egg:FindFirstChildWhichIsA("Humanoid", true)

    if hum then
        return hum.Health
    end

    return 0
end

local function isEggValid(egg)
    if not egg or not egg.Parent then return false end

    if egg:GetAttribute("Broken")
        or egg:GetAttribute("Hatching")
        or egg:GetAttribute("Despawning") then
        return false
    end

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

--------------------------------------------------
-- FIND EGG
--------------------------------------------------

local function findEgg()
    if lastEggTarget
        and isEggValid(lastEggTarget)
        and not isEggCooldown(lastEggTarget)
        and belongsToZone(lastEggTarget) then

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
            else
                return lastEggTarget, part, hp
            end
        else
            lastEggTarget = nil
        end
    end

    local root = getRoot()
    local playerPos = root and root.Position or Vector3.zero

    local best = nil
    local anyWithHP = false
    local candidates = {}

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
                    dist = (part.Position - playerPos).Magnitude
                })
            end
        end
    end

    for _, c in ipairs(candidates) do
        if not (anyWithHP and c.hp <= 0) then
            if not best then
                best = c
            elseif hpMode == "highest" and c.hp > best.hp then
                best = c
            elseif hpMode == "lowest" and c.hp < best.hp then
                best = c
            elseif c.hp == best.hp and c.dist < best.dist then
                best = c
            end
        end
    end

    if best then
        return best.egg, best.part, best.hp
    end

    return nil, nil, -1
end

--------------------------------------------------
-- PICKUP PROMPT
--------------------------------------------------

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

--------------------------------------------------
-- GUI
--------------------------------------------------

local old = playerGui:FindFirstChild("EggStealUI")
if old then old:Destroy() end

local gui = Instance.new("ScreenGui")
gui.Name = "EggStealUI"
gui.ResetOnSpawn = false
gui.DisplayOrder = 999999
gui.Parent = playerGui

local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(270, 505)
main.Position = UDim2.new(0.5, -135, 0.5, -252)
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

local function button(text, y, color)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, -20, 0, 35)
    b.Position = UDim2.fromOffset(10, y)
    b.BackgroundColor3 = color or Color3.fromRGB(65, 105, 180)
    b.Text = text
    b.TextColor3 = Color3.new(1, 1, 1)
    b.TextSize = 12
    b.Font = Enum.Font.GothamBold
    b.Parent = main
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 8)
    return b
end

local title = label("EGG WARP + AUTO STEAL", 5, 32)

local close = Instance.new("TextButton")
close.Size = UDim2.fromOffset(25, 25)
close.Position = UDim2.new(1, -30, 0, 7)
close.BackgroundColor3 = Color3.fromRGB(180, 65, 70)
close.Text = "X"
close.TextColor3 = Color3.new(1, 1, 1)
close.Font = Enum.Font.GothamBold
close.Parent = main
Instance.new("UICorner", close).CornerRadius = UDim.new(0, 6)

local minimize = Instance.new("TextButton")
minimize.Size = UDim2.fromOffset(25, 25)
minimize.Position = UDim2.new(1, -60, 0, 7)
minimize.BackgroundColor3 = Color3.fromRGB(65, 105, 180)
minimize.Text = "−"
minimize.TextColor3 = Color3.new(1, 1, 1)
minimize.TextSize = 18
minimize.Font = Enum.Font.GothamBold
minimize.Parent = main
Instance.new("UICorner", minimize).CornerRadius = UDim.new(0, 6)

local eggButton = button("วาปหาไข่: ปิด", 42)
local stealButton = button("AUTO STEAL: ปิด", 82)
local diamondButton = button("AUTO DIAMOND: ปิด", 122)
local jollyButton = button("AUTO JOLLY: ปิด", 162)
local baseButton = button("บันทึกตำแหน่งฐาน", 202)
local hpModeButton = button("โหมด HP: มากสุดก่อน ⬆", 242)

local zoneBox = Instance.new("TextBox")
zoneBox.Size = UDim2.new(1, -20, 0, 30)
zoneBox.Position = UDim2.fromOffset(10, 282)
zoneBox.BackgroundColor3 = Color3.fromRGB(45, 48, 60)
zoneBox.TextColor3 = Color3.new(1, 1, 1)
zoneBox.PlaceholderText = "เลือกด่าน เช่น Zone13"
zoneBox.Text = selectedZone
zoneBox.TextSize = 12
zoneBox.Font = Enum.Font.Gotham
zoneBox.ClearTextOnFocus = false
zoneBox.Parent = main
Instance.new("UICorner", zoneBox).CornerRadius = UDim.new(0, 8)

local incomeBox = Instance.new("TextBox")
incomeBox.Size = UDim2.new(1, -20, 0, 30)
incomeBox.Position = UDim2.fromOffset(10, 318)
incomeBox.BackgroundColor3 = Color3.fromRGB(45, 48, 60)
incomeBox.TextColor3 = Color3.new(1, 1, 1)
incomeBox.PlaceholderText = "รายได้ขั้นต่ำ เช่น 250b"
incomeBox.Text = tostring(minimumIncome)
incomeBox.TextSize = 12
incomeBox.Font = Enum.Font.Gotham
incomeBox.ClearTextOnFocus = false
incomeBox.Parent = main
Instance.new("UICorner", incomeBox).CornerRadius = UDim.new(0, 8)

local speedBox = Instance.new("TextBox")
speedBox.Size = UDim2.fromOffset(105, 30)
speedBox.Position = UDim2.fromOffset(10, 354)
speedBox.BackgroundColor3 = Color3.fromRGB(45, 48, 60)
speedBox.TextColor3 = Color3.new(1, 1, 1)
speedBox.PlaceholderText = "WalkSpeed 1-500"
speedBox.Text = tostring(savedWalkSpeed)
speedBox.TextSize = 12
speedBox.Font = Enum.Font.Gotham
speedBox.ClearTextOnFocus = false
speedBox.Parent = main
Instance.new("UICorner", speedBox).CornerRadius = UDim.new(0, 8)

local speedApply = Instance.new("TextButton")
speedApply.Size = UDim2.fromOffset(65, 30)
speedApply.Position = UDim2.fromOffset(122, 354)
speedApply.BackgroundColor3 = Color3.fromRGB(65, 105, 180)
speedApply.Text = speedEnabled and "ปิด" or "เปิด"
speedApply.TextColor3 = Color3.new(1, 1, 1)
speedApply.Font = Enum.Font.GothamBold
speedApply.Parent = main
Instance.new("UICorner", speedApply).CornerRadius = UDim.new(0, 8)

local speedReset = Instance.new("TextButton")
speedReset.Size = UDim2.fromOffset(65, 30)
speedReset.Position = UDim2.fromOffset(195, 354)
speedReset.BackgroundColor3 = Color3.fromRGB(75, 85, 110)
speedReset.Text = "รีเซ็ต"
speedReset.TextColor3 = Color3.new(1, 1, 1)
speedReset.Font = Enum.Font.GothamBold
speedReset.Parent = main
Instance.new("UICorner", speedReset).CornerRadius = UDim.new(0, 8)

local autoDigButton = button("AUTO DIG ทุกด่าน: ปิด", 392)

local status = label("สถานะ: พร้อมใช้งาน", 435, 55)
status.TextWrapped = true
status.TextColor3 = Color3.fromRGB(190, 205, 225)

--------------------------------------------------
-- BUTTON STATE
--------------------------------------------------

local BLUE = Color3.fromRGB(65, 105, 180)
local GREEN = Color3.fromRGB(45, 155, 90)

local function updateToggle(btn, name, enabled)
    btn.Text = name .. (enabled and ": เปิด" or ": ปิด")
    btn.BackgroundColor3 = enabled and GREEN or BLUE
end

updateToggle(eggButton, "วาปหาไข่", eggEnabled)
updateToggle(stealButton, "AUTO STEAL", stealEnabled)
updateToggle(diamondButton, "AUTO DIAMOND", diamondEnabled)
updateToggle(jollyButton, "AUTO JOLLY", jollyEnabled)
updateToggle(autoDigButton, "AUTO DIG ทุกด่าน", autoDigEnabled)

if hpMode == "lowest" then
    hpModeButton.Text = "โหมด HP: น้อยสุดก่อน ⬇"
    hpModeButton.BackgroundColor3 = Color3.fromRGB(40, 140, 150)
end

--------------------------------------------------
-- SAVE ON CHANGES
--------------------------------------------------

local function saveNow()
    saveSettings()
end

eggButton.Activated:Connect(function()
    eggEnabled = not eggEnabled
    updateToggle(eggButton, "วาปหาไข่", eggEnabled)
    saveNow()
end)

stealButton.Activated:Connect(function()
    stealEnabled = not stealEnabled
    updateToggle(stealButton, "AUTO STEAL", stealEnabled)
    saveNow()
end)

diamondButton.Activated:Connect(function()
    diamondEnabled = not diamondEnabled
    updateToggle(diamondButton, "AUTO DIAMOND", diamondEnabled)
    saveNow()
end)

jollyButton.Activated:Connect(function()
    jollyEnabled = not jollyEnabled
    updateToggle(jollyButton, "AUTO JOLLY", jollyEnabled)
    saveNow()
end)

baseButton.Activated:Connect(function()
    local root = getRoot()
    if root then
        savedBase = root.CFrame
        status.Text = "บันทึกตำแหน่งฐานแล้ว"
        saveNow()
    end
end)

hpModeButton.Activated:Connect(function()
    if hpMode == "highest" then
        hpMode = "lowest"
        hpModeButton.Text = "โหมด HP: น้อยสุดก่อน ⬇"
        hpModeButton.BackgroundColor3 = Color3.fromRGB(40, 140, 150)
    else
        hpMode = "highest"
        hpModeButton.Text = "โหมด HP: มากสุดก่อน ⬆"
        hpModeButton.BackgroundColor3 = BLUE
    end

    lastEggTarget = nil
    lastEggHP = nil
    saveNow()
end)

zoneBox.FocusLost:Connect(function()
    local value = zoneBox.Text:gsub("%s+", "")

    if value ~= "" then
        selectedZone = value
        status.Text = "เลือกด่าน: " .. selectedZone
        lastEggTarget = nil
        saveNow()
    else
        zoneBox.Text = selectedZone
    end
end)

incomeBox.FocusLost:Connect(function()
    minimumIncome = parseNumber(incomeBox.Text)
    status.Text = "ตั้งรายได้ขั้นต่ำแล้ว"
    saveNow()
end)

--------------------------------------------------
-- WALK SPEED
--------------------------------------------------

local function applySpeed(value)
    local char = getCharacter()
    local hum = char and char:FindFirstChildOfClass("Humanoid")

    if not hum then
        status.Text = "ไม่พบ Humanoid"
        return
    end

    savedWalkSpeed = math.clamp(value, 1, 500)

    if speedEnabled then
        hum.WalkSpeed = savedWalkSpeed
    end

    speedBox.Text = tostring(savedWalkSpeed)
end

speedApply.Activated:Connect(function()
    if speedEnabled then
        speedEnabled = false

        local char = getCharacter()
        local hum = char and char:FindFirstChildOfClass("Humanoid")

        if hum then
            hum.WalkSpeed = defaultWalkSpeed
        end

        speedApply.Text = "เปิด"
        status.Text = "ปิด WalkSpeed แล้ว"
    else
        local value = tonumber(speedBox.Text)

        if not value or value < 1 or value > 500 then
            status.Text = "กรุณาใส่ความเร็ว 1-500"
            return
        end

        speedEnabled = true
        applySpeed(value)

        speedApply.Text = "ปิด"
        status.Text = "เปิด WalkSpeed: " .. value
    end

    saveNow()
end)

speedReset.Activated:Connect(function()
    speedEnabled = false
    savedWalkSpeed = defaultWalkSpeed
    speedBox.Text = "18"

    local char = getCharacter()
    local hum = char and char:FindFirstChildOfClass("Humanoid")

    if hum then
        hum.WalkSpeed = defaultWalkSpeed
    end

    speedApply.Text = "เปิด"
    status.Text = "รีเซ็ต WalkSpeed เป็น 18"

    saveNow()
end)

--------------------------------------------------
-- AUTO DIG MODULES
--------------------------------------------------

local function loadAutoDigModules()
    local ok, err = pcall(function()
        local scripts = player:WaitForChild("PlayerScripts")

        local module = scripts
            :WaitForChild("App")
            :WaitForChild("Systems")
            :WaitForChild("Combat")
            :WaitForChild("PickaxeClient")

        local eggs = ReplicatedStorage
            :WaitForChild("Game")
            :WaitForChild("Eggs")

        PickaxeClient = require(module)

        NearestEggFinder = require(
            eggs:WaitForChild("NearestEggFinder")
        )

        EggData = require(eggs:WaitForChild("EggData"))
    end)

    if not ok then
        warn("[AUTO DIG]", err)
        status.Text = "โหลดระบบขุดไม่สำเร็จ"
        return false
    end

    return true
end

--------------------------------------------------
-- AUTO DIG TARGET: ALL ZONES
--------------------------------------------------

local function getAutoDigTarget()
    if not NearestEggFinder or not EggData then
        return nil
    end

    local root = getRoot()
    if not root then return nil end

    local range = tonumber(EggData.HitRange) or 20
    local bestEgg = nil
    local bestDistance = math.huge

    for _, egg in ipairs(CollectionService:GetTagged(EGG_TAG)) do
        if egg.Parent
            and isEggValid(egg)
            and not isEggCooldown(egg) then

            local part = getPart(egg)

            if part then
                local ok, distance = pcall(function()
                    return NearestEggFinder.SurfaceDistance(
                        part,
                        root.Position
                    )
                end)

                if ok and typeof(distance) == "number"
                    and distance >= 0
                    and distance <= range
                    and distance < bestDistance then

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

    updateToggle(autoDigButton, "AUTO DIG ทุกด่าน", false)
    saveNow()
end

local function startAutoDig()
    if not loadAutoDigModules() then
        autoDigEnabled = false
        updateToggle(autoDigButton, "AUTO DIG ทุกด่าน", false)
        saveNow()
        return
    end

    if not equipPickaxe() then
        status.Text = "ไม่พบ Pickaxe"
        autoDigEnabled = false
        updateToggle(autoDigButton, "AUTO DIG ทุกด่าน", false)
        saveNow()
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
        autoDigEnabled = false
        updateToggle(autoDigButton, "AUTO DIG ทุกด่าน", false)
        saveNow()
        return
    end

    autoDigEnabled = true
    updateToggle(autoDigButton, "AUTO DIG ทุกด่าน", true)
    status.Text = "AUTO DIG กำลังค้นหาไข่ทุกด่าน"
    saveNow()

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

--------------------------------------------------
-- COLLAPSIBLE UI
--------------------------------------------------

local collapsed = false
local normalSize = main.Size
local hiddenObjects = {}

minimize.Activated:Connect(function()
    collapsed = not collapsed

    if collapsed then
        hiddenObjects = {}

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

--------------------------------------------------
-- DRAG UI
--------------------------------------------------

local dragging = false
local dragStart
local startPosition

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

--------------------------------------------------
-- CLOSE
--------------------------------------------------

close.Activated:Connect(function()
    saveNow()

    running = false

    eggEnabled = false
    stealEnabled = false
    diamondEnabled = false
    jollyEnabled = false
    speedEnabled = false

    stopAutoDig()

    local char = getCharacter()
    local hum = char and char:FindFirstChildOfClass("Humanoid")

    if hum then
        hum.WalkSpeed = defaultWalkSpeed
    end

    gui:Destroy()
end)

--------------------------------------------------
-- RESPAWN
--------------------------------------------------

player.CharacterAdded:Connect(function(char)
    task.wait(0.5)

    if not running then return end

    local hum = char:WaitForChild("Humanoid", 10)

    if hum then
        hum.WalkSpeed = speedEnabled
            and savedWalkSpeed
            or defaultWalkSpeed
    end
end)

--------------------------------------------------
-- EGG WARP LOOP
--------------------------------------------------

task.spawn(function()
    while running and gui.Parent do
        if eggEnabled then
            local egg, part, hp = findEgg()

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

                    status.Text = string.format(
                        "ไข่ HP %.0f | %s | ติด %ds",
                        hp,
                        selectedZone,
                        math.floor(os.clock() - lastEggTime)
                    )
                else
                    status.Text = "ไม่พบ Pickaxe"
                end
            else
                lastEggTarget = nil
                lastEggHP = nil
                status.Text = "ไม่พบไข่ใน " .. selectedZone
            end

            task.wait(eggDelay)
        else
            lastEggTarget = nil
            lastEggHP = nil
            task.wait(0.25)
        end
    end
end)

--------------------------------------------------
-- STEAL HELPER
--------------------------------------------------

local function stealOne(mode)
    local model, income = findCharacter(mode)

    if not model then
        return false
    end

    local part = getPart(model)
    if not part then
        return false
    end

    local prompt = findPickupPrompt(model)

    if not prompt or not prompt.Enabled then
        return false
    end

    teleportTo(part.Position + Vector3.new(0, 3, 0))

    status.Text = string.format(
        "%s | %s | %.2f/s",
        mode:upper(),
        model.Name,
        income
    )

    task.wait(0.3)

    if not model.Parent or not prompt.Parent then
        return false
    end

    pcall(function()
        prompt:InputHoldBegin()
    end)

    task.wait(math.max(prompt.HoldDuration, 0.2))

    pcall(function()
        prompt:InputHoldEnd()
    end)

    task.wait(0.3)

    if savedBase then
        teleportTo(savedBase.Position)
        status.Text = "กลับตำแหน่งฐานแล้ว"
    end

    return true
end

--------------------------------------------------
-- STEAL LOOP
--------------------------------------------------

task.spawn(function()
    while running and gui.Parent do
        local didWork = false

        if diamondEnabled then
            if stealOne("diamond") then
                didWork = true
                task.wait(stealDelay)
            end
        end

        if jollyEnabled and running and gui.Parent then
            if stealOne("jolly") then
                didWork = true
                task.wait(stealDelay)
            end
        end

        if stealEnabled and running and gui.Parent then
            if stealOne("normal") then
                didWork = true
                task.wait(stealDelay)
            end
        end

        if not didWork then
            task.wait(0.5)
        end
    end
end)

--------------------------------------------------
-- RESTORE LAST SETTINGS
--------------------------------------------------

task.spawn(function()
    task.wait(2)

    if not running or not gui.Parent then
        return
    end

    if speedEnabled then
        applySpeed(savedWalkSpeed)
        speedApply.Text = "ปิด"
    end

    if autoDigEnabled then
        autoDigEnabled = false
        startAutoDig()
    end

    saveNow()

    status.Text = loadedSettings
        and "โหลดการตั้งค่าครั้งล่าสุดแล้ว"
        or "พร้อมใช้งาน - ตั้งค่าใหม่ได้เลย"
end)

--------------------------------------------------
-- PERIODIC SAVE
--------------------------------------------------

task.spawn(function()
    while running and gui.Parent do
        saveSettings()
        task.wait(2)
    end
end)

print("BREAK MAP | AUTO SAVE + AUTO LOAD LOADED")

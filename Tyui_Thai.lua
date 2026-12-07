local _0xS1 = game:GetService("Players")
local _0xS2 = game:GetService("Workspace")
local _0xS3 = game:GetService("ReplicatedStorage")
local _0xS4 = game:GetService("CoreGui")
local _0xS5 = game:GetService("UserInputService")

local _0xLP = _0xS1.LocalPlayer
local _0xPG = _0xLP and (_0xLP:FindFirstChildOfClass("PlayerGui") or _0xLP:WaitForChild("PlayerGui", 5))
local _0xGP = (pcall(function() return _0xS4:GetChildren() end) and _0xS4) or _0xPG

if _G.TBB_ToolController and _G.TBB_ToolController.Destroy then
	pcall(function()
		_G.TBB_ToolController.Destroy()
	end)
end

local _0xWK = { __mode = "k" }

local _0xST = {
	alive = true,
	hpEnabled = true,
	enemyDefEnabled = true,
	minimized = false,
	connections = {},
	trackedHp = setmetatable({}, _0xWK),
	trackedProjectiles = setmetatable({}, _0xWK),
	friendlyAttacks = {},
	enemyAttacks = {},
}

local _0xC1 = 0.010
local _0xC2 = 0.05
local _0xC3 = 60
local _0xC4 = 0.010
local _0xC5 = 80
local _0xC6 = 1.00
local _0xC7 = 38
local _0xC8 = 24

-- ใส่ชื่อเฉพาะของกระสุน/กาน้ำชาที่ต้องการไว้ตรงนี้ (อย่าใส่ชื่อทั่วไป เช่น Pellet)
local _0xT1 = {
	-- Teapot = true,
	-- Tea = true,
}

local _0xT2 = {
	OptimizedBlock = true,
}

local _0xT3 = {
	Stats = true,
	Values = true,
	Attributes = true,
	Data = true,
	Info = true,
}

local _0xN1 = _0xS2:FindFirstChild("NPCFolders") or _0xS2:WaitForChild("NPCFolders", 10)
local _0xN2 = _0xN1 and (_0xN1:FindFirstChild("FriendlyFolder") or _0xN1:WaitForChild("FriendlyFolder", 10))
local _0xN3 = _0xN1 and (_0xN1:FindFirstChild("EnemyFolder") or _0xN1:WaitForChild("EnemyFolder", 10))
local _0xN4 = _0xS2:FindFirstChild("Projectile")

local _0xV1 = _0xS3:FindFirstChild("Visuals")
local _0xV2 = _0xV1 and _0xV1:FindFirstChild("HPBars")
local _0xV3 = _0xV2 and _0xV2:FindFirstChild("Friendly")
local _0xV4 = _0xV2 and _0xV2:FindFirstChild("Enemy")
local _0xV5 = _0xV2 and _0xV2:FindFirstChild("Boss")

local _0xCTL

local function _0xF01(conn)
	if conn then
		table.insert(_0xST.connections, conn)
	end
	return conn
end

local function _0xF02(val)
	return typeof(val) == "number" and val == val and math.abs(val) ~= math.huge
end

local function _0xF03(container)
	if not container then return nil, nil end

	local hpAttr = container:GetAttribute("Health")
	if not _0xF02(hpAttr) then hpAttr = container:GetAttribute("HP") end
	if not _0xF02(hpAttr) then hpAttr = container:GetAttribute("CurrentHealth") end

	local maxHpAttr = container:GetAttribute("MaxHealth")
	if not _0xF02(maxHpAttr) then maxHpAttr = container:GetAttribute("MaxHP") end

	if _0xF02(hpAttr) and _0xF02(maxHpAttr) and maxHpAttr > 0 then
		return hpAttr, maxHpAttr
	end

	local hpVal = container:FindFirstChild("Health")
		or container:FindFirstChild("HP")
		or container:FindFirstChild("CurrentHealth")
	local maxHpVal = container:FindFirstChild("MaxHealth")
		or container:FindFirstChild("MaxHP")

	if hpVal and maxHpVal and hpVal:IsA("ValueBase") and maxHpVal:IsA("ValueBase") then
		if _0xF02(hpVal.Value) and _0xF02(maxHpVal.Value) and maxHpVal.Value > 0 then
			return hpVal.Value, maxHpVal.Value
		end
	end

	return nil, nil
end

local function _0xF04(model)
	if not model or not model.Parent then return nil, nil end

	local hum = model:FindFirstChildOfClass("Humanoid")
	if hum and _0xF02(hum.MaxHealth) and hum.MaxHealth > 0 and _0xF02(hum.Health) then
		return hum.Health, hum.MaxHealth
	end

	local hp, maxHp = _0xF03(model)
	if hp and maxHp then
		return hp, maxHp
	end

	for _, child in ipairs(model:GetChildren()) do
		if _0xT3[child.Name] or child:IsA("Folder") or child:IsA("Configuration") then
			hp, maxHp = _0xF03(child)
			if hp and maxHp then
				return hp, maxHp
			end
		end
	end

	return nil, nil
end

local function _0xF05(model)
	if not model or not model.Parent then return nil end
	local root = model:FindFirstChild("Head")
		or model:FindFirstChild("HumanoidRootPart")
		or model:FindFirstChild("Torso")
		or model:FindFirstChild("UpperTorso")
		or model.PrimaryPart
	if root and root:IsA("BasePart") then
		return root
	end
	return model:FindFirstChildWhichIsA("BasePart", true)
end

local function _0xF06(list, pos)
	if not pos then return end
	local now = os.clock()
	table.insert(list, { time = now, pos = pos })
	while #list > 0 and (now - list[1].time) > _0xC6 do
		table.remove(list, 1)
	end
end

local function _0xF07(unit, isFriendly)
	if not _0xST.alive or not unit or not unit:IsA("Model") then return end
	local root = _0xF05(unit)
	if not root then return end
	_0xF06(isFriendly and _0xST.friendlyAttacks or _0xST.enemyAttacks, root.Position)
end

local function _0xF08(unit, isFriendly)
	if not unit or not unit:IsA("Model") then return end

	local hum = unit:FindFirstChildOfClass("Humanoid")
	if hum then
		_0xF01(hum.AnimationPlayed:Connect(function()
			_0xF07(unit, isFriendly)
		end))
	end

	for _, desc in ipairs(unit:GetDescendants()) do
		if desc:IsA("Sound") then
			_0xF01(desc.Played:Connect(function()
				_0xF07(unit, isFriendly)
			end))
		end
	end

	_0xF01(unit.DescendantAdded:Connect(function(desc)
		if desc:IsA("Humanoid") then
			_0xF01(desc.AnimationPlayed:Connect(function()
				_0xF07(unit, isFriendly)
			end))
		elseif desc:IsA("Sound") then
			_0xF01(desc.Played:Connect(function()
				_0xF07(unit, isFriendly)
			end))
		end
	end))
end

local function _0xF09(model, defaultTemplate)
	local nameLower = model.Name:lower()
	if _0xV5 and (nameLower:find("boss") or model:GetAttribute("IsBoss")) then
		return _0xV5
	end
	return defaultTemplate
end

local function _0xF10(gui)
	local guiObjects = {}
	local barFrames = {}
	local hpLabels = {}

	for _, desc in ipairs(gui:GetDescendants()) do
		if desc:IsA("GuiObject") then
			table.insert(guiObjects, desc)

			if desc:IsA("Frame") or desc:IsA("ImageLabel") then
				local n = desc.Name:lower()
				if (n:find("bar") or n:find("fill") or n:find("hp") or n:find("health"))
					and desc.Size.X.Scale > 0
					and desc.Size.X.Offset == 0
				then
					table.insert(barFrames, {
						obj = desc,
						yScale = desc.Size.Y.Scale,
						yOffset = desc.Size.Y.Offset,
					})
				end
			end

			if desc:IsA("TextLabel") then
				local t = desc.Text
				if t:find("/") or t:lower():find("hp") or tonumber(t) then
					table.insert(hpLabels, desc)
				end
			end
		end
	end

	return guiObjects, barFrames, hpLabels
end

local function _0xF11(gui, guiObjects, barFrames, hpLabels, hp, maxHp)
	if gui:IsA("BillboardGui") then
		gui.Enabled = true
		gui.AlwaysOnTop = true
	end

	for _, obj in ipairs(guiObjects) do
		if obj and obj.Parent then
			obj.Visible = true
		end
	end

	if hp and maxHp and maxHp > 0 then
		local ratio = math.clamp(hp / maxHp, 0, 1)

		for _, item in ipairs(barFrames) do
			if item.obj and item.obj.Parent then
				item.obj.Size = UDim2.new(ratio, 0, item.yScale, item.yOffset)
			end
		end

		if #hpLabels > 0 then
			local formatted = string.format("%d / %d", math.ceil(hp), math.ceil(maxHp))
			for _, lbl in ipairs(hpLabels) do
				if lbl and lbl.Parent then
					lbl.Text = formatted
				end
			end
		end
	end
end

local function _0xF12()
	for _, folder in ipairs({ _0xN2, _0xN3 }) do
		if folder then
			for _, unit in ipairs(folder:GetChildren()) do
				for _, child in ipairs(unit:GetChildren()) do
					if child.Name == "CustomHPBar" then
						child:Destroy()
					end
				end
			end
		end
	end
end

local function _0xF13(model, defaultTemplate, root)
	local template = _0xF09(model, defaultTemplate)
	if not template or not template:IsA("BillboardGui") or not root or not root.Parent then
		return nil
	end

	for _, child in ipairs(model:GetChildren()) do
		if child.Name == "CustomHPBar" then
			child:Destroy()
		end
	end

	local bar = template:Clone()
	bar.Name = "CustomHPBar"
	bar.Adornee = root
	bar.Enabled = true
	bar.AlwaysOnTop = true
	bar.Parent = model
	return bar
end

local function _0xF14(model, defaultTemplate)
	if not _0xST.alive or not _0xST.hpEnabled then return end
	if not model or not model:IsA("Model") or _0xST.trackedHp[model] then return end
	_0xST.trackedHp[model] = true

	task.spawn(function()
		local hp, maxHp, root
		for _ = 1, _0xC3 do
			if not _0xST.alive or not _0xST.hpEnabled or not model.Parent then
				_0xST.trackedHp[model] = nil
				return
			end
			if not hp or not maxHp then
				hp, maxHp = _0xF04(model)
			end
			if not root or not root.Parent then
				root = _0xF05(model)
			end
			if hp and maxHp and root then
				break
			end
			task.wait(_0xC2)
		end

		if not root or not root.Parent then
			root = _0xF05(model)
		end

		if not _0xST.alive or not _0xST.hpEnabled or not model.Parent or not root then
			_0xST.trackedHp[model] = nil
			return
		end

		local bar = _0xF13(model, defaultTemplate, root)
		if not bar then
			_0xST.trackedHp[model] = nil
			return
		end

		local guiObjects, barFrames, hpLabels = _0xF10(bar)
		if hp and maxHp then
			_0xF11(bar, guiObjects, barFrames, hpLabels, hp, maxHp)
		end

		while _0xST.alive and _0xST.hpEnabled and model.Parent do
			task.wait(_0xC1)
			if not _0xST.alive or not _0xST.hpEnabled or not model.Parent then break end

			local curRoot = _0xF05(model)
			if curRoot and curRoot.Parent then
				root = curRoot
			end

			if not bar or not bar.Parent or bar.Parent ~= model then
				bar = _0xF13(model, defaultTemplate, root)
				if not bar then break end
				guiObjects, barFrames, hpLabels = _0xF10(bar)
			elseif bar:IsA("BillboardGui") and bar.Adornee ~= root and root and root.Parent then
				bar.Adornee = root
			end

			local curHp, curMaxHp = _0xF04(model)
			if curHp and curHp <= 0 then
				if bar and bar.Parent then
					bar:Destroy()
				end
				break
			end

			_0xF11(bar, guiObjects, barFrames, hpLabels, curHp or hp, curMaxHp or maxHp)
		end

		if bar and bar.Parent then
			bar:Destroy()
		end
		_0xST.trackedHp[model] = nil
	end)
end

local function _0xF15(obj)
	if not obj or not obj.Parent then return nil end
	if obj:IsA("BasePart") then
		return obj.Position
	end
	return nil
end

local function _0xF16(list, pos, now)
	local best = math.huge
	for _, ev in ipairs(list) do
		if (now - ev.time) <= _0xC6 then
			local d = (ev.pos - pos).Magnitude
			if d < best then
				best = d
			end
		end
	end
	return best
end

local function _0xF17(folder, pos)
	if not folder or not pos then return math.huge end
	local best = math.huge
	for _, unit in ipairs(folder:GetChildren()) do
		if unit:IsA("Model") then
			local hum = unit:FindFirstChildOfClass("Humanoid")
			if not hum or hum.Health > 0 then
				local root = _0xF05(unit)
				if root then
					local d = (root.Position - pos).Magnitude
					if d < best then
						best = d
					end
				end
			end
		end
	end
	return best
end

local function _0xF18(obj)
	if not obj then return false end
	if _0xT1[obj.Name] then
		return true
	end
	local parent = obj.Parent
	while parent and parent ~= _0xN4 and parent ~= _0xS2 do
		if _0xT1[parent.Name] then
			return true
		end
		parent = parent.Parent
	end
	return false
end

local function _0xF19(obj, spawnPos)
	if _0xF18(obj) then
		return "friendly"
	end
	if _0xN2 and obj:IsDescendantOf(_0xN2) then
		return "friendly"
	end
	if _0xN3 and obj:IsDescendantOf(_0xN3) then
		return "enemy"
	end
	if not spawnPos then
		return "friendly"
	end

	local now = os.clock()
	local fAtk = _0xF16(_0xST.friendlyAttacks, spawnPos, now)
	local eAtk = _0xF16(_0xST.enemyAttacks, spawnPos, now)

	if fAtk <= _0xC7 and fAtk <= (eAtk + 4) then
		return "friendly"
	end
	if eAtk <= _0xC7 and eAtk < fAtk then
		return "enemy"
	end

	local fUnit = _0xF17(_0xN2, spawnPos)
	local eUnit = _0xF17(_0xN3, spawnPos)

	if fUnit <= _0xC8 and fUnit <= (eUnit + 4) then
		return "friendly"
	end
	if eUnit < fUnit then
		return "enemy"
	end
	return "friendly"
end

local function _0xF20(obj)
	local anc = obj.Parent
	while anc and anc ~= _0xS2 do
		if anc:IsA("Model") and anc:FindFirstChildOfClass("Humanoid") then
			return true
		end
		anc = anc.Parent
	end
	return false
end

local function _0xF21(obj)
	if not obj or not obj.Parent then return false end
	if not obj:IsA("BasePart") then return false end
	if _0xT2[obj.Name] then return false end
	if _0xN1 and obj:IsDescendantOf(_0xN1) then return false end
	if _0xF20(obj) then return false end
	if _0xN4 then
		return obj:IsDescendantOf(_0xN4)
	end
	return false
end

local function _0xF22(obj)
	if not _0xST.alive or not _0xST.enemyDefEnabled or not obj or not obj.Parent then return end
	if _0xST.trackedProjectiles[obj] == "friendly" then return end
	if not obj:IsA("BasePart") or _0xF20(obj) then return end

	pcall(function()
		local pos = obj.Position
		obj.Position = Vector3.new(pos.X, pos.Y - _0xC5, pos.Z)
	end)
end

local function _0xF23(obj)
	if not _0xF21(obj) or _0xST.trackedProjectiles[obj] then return end
	_0xST.trackedProjectiles[obj] = "pending"

	local spawnPos = _0xF15(obj)

	task.defer(function()
		if not _0xST.alive or not obj.Parent then
			_0xST.trackedProjectiles[obj] = nil
			return
		end

		local pos = spawnPos or _0xF15(obj)
		local origin = _0xF19(obj, pos)
		_0xST.trackedProjectiles[obj] = origin

		if origin == "friendly" then
			return
		end

		while _0xST.alive and obj.Parent and _0xST.trackedProjectiles[obj] ~= "friendly" do
			if _0xST.enemyDefEnabled then
				_0xF22(obj)
			end
			task.wait(_0xC4)
		end
		_0xST.trackedProjectiles[obj] = nil
	end)
end

local function _0xF24(folder)
	if not folder then return end
	for _, desc in ipairs(folder:GetDescendants()) do
		_0xF23(desc)
	end
	_0xF01(folder.DescendantAdded:Connect(function(desc)
		if _0xF21(desc) then
			_0xF23(desc)
		end
	end))
end

local function _0xF25(folder, isFriendly, template)
	if not folder then return end
	for _, child in ipairs(folder:GetChildren()) do
		_0xF14(child, template)
		_0xF08(child, isFriendly)
	end
	_0xF01(folder.ChildAdded:Connect(function(child)
		_0xF14(child, template)
		_0xF08(child, isFriendly)
	end))
end

local function _0xF26(npcFolder)
	if not npcFolder then return end
	_0xN2 = npcFolder:FindFirstChild("FriendlyFolder") or _0xN2
	_0xN3 = npcFolder:FindFirstChild("EnemyFolder") or _0xN3
	_0xF25(_0xN2, true, _0xV3)
	_0xF25(_0xN3, false, _0xV4)
	_0xF01(npcFolder.ChildAdded:Connect(function(child)
		if child.Name == "FriendlyFolder" then
			_0xN2 = child
			_0xF25(child, true, _0xV3)
		elseif child.Name == "EnemyFolder" then
			_0xN3 = child
			_0xF25(child, false, _0xV4)
		end
	end))
end

if _0xN4 then
	_0xF24(_0xN4)
end

_0xF26(_0xN1)

_0xF01(_0xS2.ChildAdded:Connect(function(child)
	if child.Name == "Projectile" then
		_0xN4 = child
		_0xF24(child)
	elseif child.Name == "NPCFolders" then
		_0xN1 = child
		_0xF26(child)
	end
end))

local _0xG1 = Instance.new("ScreenGui")
_0xG1.Name = "TBB_ControlMenu"
_0xG1.ResetOnSpawn = false
_0xG1.DisplayOrder = 9999
_0xG1.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
_0xG1.Parent = _0xGP or _0xPG

if not _0xG1.Parent and _0xPG then
	_0xG1.Parent = _0xPG
end

local _0xG2 = Instance.new("Frame")
_0xG2.Name = "MainFrame"
_0xG2.Size = UDim2.new(0, 224, 0, 148)
_0xG2.Position = UDim2.new(0, 20, 0, 120)
_0xG2.BackgroundColor3 = Color3.fromRGB(24, 26, 32)
_0xG2.BorderSizePixel = 0
_0xG2.ZIndex = 10
_0xG2.Visible = true
_0xG2.Active = true
_0xG2.Parent = _0xG1

local _0xG3 = Instance.new("UICorner")
_0xG3.CornerRadius = UDim.new(0, 8)
_0xG3.Parent = _0xG2

local _0xG4 = Instance.new("Frame")
_0xG4.Size = UDim2.new(1, 0, 0, 28)
_0xG4.BackgroundColor3 = Color3.fromRGB(34, 38, 46)
_0xG4.BorderSizePixel = 0
_0xG4.ZIndex = 11
_0xG4.Parent = _0xG2

local _0xG5 = Instance.new("UICorner")
_0xG5.CornerRadius = UDim.new(0, 8)
_0xG5.Parent = _0xG4

local _0xG6 = Instance.new("TextLabel")
_0xG6.Size = UDim2.new(1, -34, 1, 0)
_0xG6.Position = UDim2.new(0, 10, 0, 0)
_0xG6.BackgroundTransparency = 1
_0xG6.Text = "เมนู TBB"
_0xG6.TextColor3 = Color3.fromRGB(235, 240, 248)
_0xG6.TextXAlignment = Enum.TextXAlignment.Left
_0xG6.Font = Enum.Font.GothamBold
_0xG6.TextSize = 13
_0xG6.ZIndex = 12
_0xG6.Parent = _0xG4

local _0xG7 = Instance.new("TextButton")
_0xG7.Size = UDim2.new(0, 24, 0, 24)
_0xG7.Position = UDim2.new(1, -26, 0, 2)
_0xG7.BackgroundColor3 = Color3.fromRGB(50, 55, 66)
_0xG7.Text = "—"
_0xG7.TextColor3 = Color3.fromRGB(255, 255, 255)
_0xG7.Font = Enum.Font.GothamBold
_0xG7.TextSize = 12
_0xG7.ZIndex = 12
_0xG7.Parent = _0xG4

local _0xG8 = Instance.new("UICorner")
_0xG8.CornerRadius = UDim.new(0, 6)
_0xG8.Parent = _0xG7

local _0xG9 = Instance.new("Frame")
_0xG9.Size = UDim2.new(1, -16, 1, -36)
_0xG9.Position = UDim2.new(0, 8, 0, 32)
_0xG9.BackgroundTransparency = 1
_0xG9.ZIndex = 11
_0xG9.Visible = true
_0xG9.Parent = _0xG2

local _0xG10 = Instance.new("UIListLayout")
_0xG10.Padding = UDim.new(0, 6)
_0xG10.FillDirection = Enum.FillDirection.Vertical
_0xG10.SortOrder = Enum.SortOrder.LayoutOrder
_0xG10.Parent = _0xG9

local function _0xF27(text, bgColor, order)
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, 0, 0, 30)
	btn.LayoutOrder = order
	btn.BackgroundColor3 = bgColor
	btn.BorderSizePixel = 0
	btn.Text = text
	btn.TextColor3 = Color3.fromRGB(255, 255, 255)
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 12
	btn.ZIndex = 15
	btn.Visible = true
	btn.Parent = _0xG9

	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 6)
	c.Parent = btn
	return btn
end

local _0xB1 = _0xF27("แสดงแถบเลือด (HP ESP) (0.010 วินาที): เปิด", Color3.fromRGB(46, 125, 50), 1)
local _0xB2 = _0xF27("ป้องกันการโจมตีจากศัตรู: เปิด", Color3.fromRGB(46, 125, 50), 2)
local _0xB3 = _0xF27("ปิดสคริปต์", Color3.fromRGB(165, 42, 42), 3)

local _0xDA = false
local _0xDI
local _0xDS
local _0xSP

_0xF01(_0xG4.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
		_0xDA = true
		_0xDS = input.Position
		_0xSP = _0xG2.Position
		_0xDI = input
	end
end))

_0xF01(_0xG4.InputChanged:Connect(function(input)
	if _0xDA and (input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseMovement) then
		_0xDI = input
	end
end))

_0xF01(_0xS5.InputEnded:Connect(function(input)
	if input == _0xDI then
		_0xDA = false
		_0xDI = nil
	end
end))

_0xF01(_0xS5.InputChanged:Connect(function(input)
	if _0xDA and input == _0xDI and _0xDS and _0xSP then
		local delta = input.Position - _0xDS
		_0xG2.Position = UDim2.new(
			_0xSP.X.Scale,
			_0xSP.X.Offset + delta.X,
			_0xSP.Y.Scale,
			_0xSP.Y.Offset + delta.Y
		)
	end
end))

local function _0xF28()
	if not _0xST.alive then return end
	if _0xG1 then
		_0xG1.Enabled = true
		if not _0xG1.Parent and (_0xGP or _0xPG) then
			_0xG1.Parent = _0xGP or _0xPG
		end
	end
	if _0xG2 then
		_0xG2.Visible = true
		_0xG2.Position = UDim2.new(0, 20, 0, 120)
		_0xG2.Size = _0xST.minimized and UDim2.new(0, 224, 0, 28) or UDim2.new(0, 224, 0, 148)
	end
	if _0xG9 then
		_0xG9.Visible = not _0xST.minimized
	end
end

local function _0xF29()
	if _0xST.hpEnabled then
		_0xB1.Text = "แสดงแถบเลือด (HP ESP) (0.010 วินาที): เปิด"
		_0xB1.BackgroundColor3 = Color3.fromRGB(46, 125, 50)
		if _0xN2 then
			for _, child in ipairs(_0xN2:GetChildren()) do
				_0xF14(child, _0xV3)
			end
		end
		if _0xN3 then
			for _, child in ipairs(_0xN3:GetChildren()) do
				_0xF14(child, _0xV4)
			end
		end
	else
		_0xB1.Text = "แสดงแถบเลือด (HP ESP) (0.010 วินาที): ปิด"
		_0xB1.BackgroundColor3 = Color3.fromRGB(90, 95, 105)
		_0xF12()
	end
end

local function _0xF30()
	if _0xST.enemyDefEnabled then
		_0xB2.Text = "ป้องกันการโจมตีจากศัตรู: เปิด"
		_0xB2.BackgroundColor3 = Color3.fromRGB(46, 125, 50)
	else
		_0xB2.Text = "ป้องกันการโจมตีจากศัตรู: ปิด"
		_0xB2.BackgroundColor3 = Color3.fromRGB(90, 95, 105)
	end
end

_0xF01(_0xB1.MouseButton1Click:Connect(function()
	_0xST.hpEnabled = not _0xST.hpEnabled
	_0xF29()
end))

_0xF01(_0xB2.MouseButton1Click:Connect(function()
	_0xST.enemyDefEnabled = not _0xST.enemyDefEnabled
	_0xF30()
end))

_0xF01(_0xG7.MouseButton1Click:Connect(function()
	_0xST.minimized = not _0xST.minimized
	_0xG9.Visible = not _0xST.minimized
	_0xG7.Text = _0xST.minimized and "+" or "—"
	_0xG2.Size = _0xST.minimized and UDim2.new(0, 224, 0, 28) or UDim2.new(0, 224, 0, 148)
end))

_0xF01(_0xS5.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then return end
	if input.KeyCode == Enum.KeyCode.RightShift then
		_0xF28()
	end
end))

local function _0xF31()
	if not _0xST.alive then return end
	_0xST.alive = false
	_0xST.hpEnabled = false
	_0xST.enemyDefEnabled = false

	for _, conn in ipairs(_0xST.connections) do
		pcall(function() conn:Disconnect() end)
	end
	table.clear(_0xST.connections)

	_0xF12()

	if _0xG1 and _0xG1.Parent then
		_0xG1:Destroy()
	end

	if _G.TBB_ToolController == _0xCTL then
		_G.TBB_ToolController = nil
	end
end

_0xCTL = {
	Destroy = _0xF31,
}
_G.TBB_ToolController = _0xCTL

_0xF01(_0xB3.MouseButton1Click:Connect(_0xF31))